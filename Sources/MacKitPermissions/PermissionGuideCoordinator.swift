import AppKit
import AVFoundation
import Foundation
import Observation
import Speech

/// Coordinates multi-permission onboarding progression, status polling, and completion callbacks.
@MainActor
@Observable
public final class PermissionGuideCoordinator {
    /// Ordered, deduplicated permissions managed by this session.
    public let permissions: [MacPermission]

    /// Latest known status for each permission.
    public private(set) var statuses: [MacPermission: MacPermissionStatus] = [:]

    /// Index of the currently displayed permission in `permissions`.
    public private(set) var currentIndex: Int = 0

    /// `true` once every requested permission has become `.granted`.
    public private(set) var isFinished: Bool = false

    /// The system is waiting for the person's first microphone authorization decision.
    public private(set) var isAwaitingSystemPrompt = false

    /// App metadata shown in the drag card and instruction text.
    public let appName: String
    public let appBundleURL: URL

    private let statusProvider: @Sendable (MacPermission) -> MacPermissionStatus
    private let openSettingsHandler: @MainActor (MacPermission) -> Bool
    private let requestHandler: @MainActor (MacPermission) -> Bool
    private let requestMicrophoneAuthorization: @MainActor () async -> Bool
    private let requestCameraAuthorization: @MainActor () async -> Bool
    private let requestSpeechRecognitionAuthorization: @MainActor () async -> Bool
    private let autoOpenSettingsOnAdvance: Bool
    private let pollInterval: Duration
    private let onSystemPromptStateChange: (@MainActor (Bool) -> Void)?
    private let onAllGranted: (@MainActor () -> Void)?
    private let onRequestDismiss: (@MainActor () -> Void)?
    private let onRetry: (@MainActor () -> Void)?

    private var didInvokeAllGranted = false
    private var isStopped = false
    private var didRequestRetry = false
    private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var microphoneRequestTask: Task<Void, Never>?
    @ObservationIgnored private var microphoneRequestGeneration: UInt64 = 0

    public init(
        permissions: [MacPermission],
        appName: String? = nil,
        appBundleURL: URL = Bundle.main.bundleURL,
        autoOpenSettingsOnAdvance: Bool = true,
        pollInterval: Duration = .milliseconds(500),
        statusProvider: @escaping @Sendable (MacPermission) -> MacPermissionStatus = { $0.status },
        openSettingsHandler: @escaping @MainActor (MacPermission) -> Bool = { $0.openSystemSettings() },
        requestHandler: @escaping @MainActor (MacPermission) -> Bool = { $0.requestIfApplicable() },
        requestMicrophoneAuthorization: @escaping @MainActor () async -> Bool = {
            await AVCaptureDevice.requestAccess(for: .audio)
        },
        requestCameraAuthorization: @escaping @MainActor () async -> Bool = {
            await AVCaptureDevice.requestAccess(for: .video)
        },
        requestSpeechRecognitionAuthorization: @escaping @MainActor () async -> Bool = {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        },
        localNetworkRecovery: LocalNetworkRecovery? = nil,
        onSystemPromptStateChange: (@MainActor (Bool) -> Void)? = nil,
        onAllGranted: (@MainActor () -> Void)? = nil,
        onRequestDismiss: (@MainActor () -> Void)? = nil
    ) {
        var seen = Set<MacPermission>()
        self.permissions = permissions.filter { seen.insert($0).inserted }
        self.appName = appName ?? Self.defaultAppDisplayName()
        self.appBundleURL = appBundleURL
        self.autoOpenSettingsOnAdvance = autoOpenSettingsOnAdvance
        self.pollInterval = pollInterval
        let localNetworkStatus = localNetworkRecovery?.status
        self.statusProvider = { permission in
            if permission == .localNetwork, let localNetworkStatus {
                return localNetworkStatus()
            }
            return statusProvider(permission)
        }
        self.openSettingsHandler = openSettingsHandler
        self.requestHandler = requestHandler
        self.requestMicrophoneAuthorization = requestMicrophoneAuthorization
        self.requestCameraAuthorization = requestCameraAuthorization
        self.requestSpeechRecognitionAuthorization = requestSpeechRecognitionAuthorization
        self.onSystemPromptStateChange = onSystemPromptStateChange
        self.onAllGranted = onAllGranted
        self.onRetry = localNetworkRecovery?.retry
        self.onRequestDismiss = onRequestDismiss

        evaluateInitialState()
    }

    /// Currently active permission step, if any.
    public var currentPermission: MacPermission? {
        guard permissions.indices.contains(currentIndex) else { return nil }
        return permissions[currentIndex]
    }

    /// Number of permissions currently granted.
    public var grantedCount: Int {
        permissions.filter { statuses[$0]?.isGranted == true }.count
    }

    /// `true` when every permission in `permissions` is granted (or the list is empty).
    public var allGranted: Bool {
        permissions.allSatisfy { statuses[$0]?.isGranted == true }
    }

    /// `true` when the current step is Local Network and its status is `.unknown`.
    ///
    /// macOS has no general Local Network authorization query (Apple TN3179). This state is
    /// neither granted nor denied; the host must verify access by retrying its own operation.
    public var isLocalNetworkUnverifiable: Bool {
        currentPermission == .localNetwork && statuses[.localNetwork] == .unknown
    }

    /// `true` when the person can hand an unverifiable Local Network step back to the host.
    ///
    /// Every other requested permission must be truly granted, so an unknown Local Network status
    /// cannot hide a permission that still needs action or produce a false all-granted result.
    public var canRetryUnverifiable: Bool {
        guard !isFinished, !isAwaitingSystemPrompt, !isStopped, !didRequestRetry else { return false }
        guard isLocalNetworkUnverifiable else { return false }
        return permissions.allSatisfy { $0 == .localNetwork || statuses[$0]?.isGranted == true }
    }

    /// Only offer an in-panel retry when the host can actually perform the action.
    var hasRetryHandler: Bool { onRetry != nil }

    /// Re-evaluates all permission statuses, advances past granted items, and completes when all are granted.
    public func refreshStatuses() {
        guard !isFinished, !isAwaitingSystemPrompt, !isStopped else { return }

        let previousIndex = currentIndex
        for permission in permissions {
            statuses[permission] = statusProvider(permission)
        }

        if allGranted {
            finishIfNeeded()
            return
        }

        if let current = currentPermission, statuses[current]?.isGranted == true,
           let nextIndex = nextStepIndex(startingAt: currentIndex + 1)
        {
            currentIndex = nextIndex
            if autoOpenSettingsOnAdvance,
               currentIndex != previousIndex,
               let nextPermission = currentPermission
            {
                _ = requestAndOpenSettings(for: nextPermission)
            }
        }
    }

    /// Starts the first step. Returns true while a system microphone prompt is pending.
    @discardableResult
    func startInitialPermission() -> Bool {
        guard let permission = currentPermission else { return false }
        return requestAndOpenSettings(for: permission)
    }

    /// Selects a specific permission step.
    public func selectPermission(at index: Int, openSettings: Bool = true) {
        guard !isStopped, !isAwaitingSystemPrompt, permissions.indices.contains(index) else { return }
        currentIndex = index
        if openSettings, let permission = currentPermission {
            if let asyncRequest = asyncPromptRequest(for: permission), statusProvider(permission) == .notDetermined {
                beginAsyncPromptRequest(asyncRequest)
            } else {
                _ = openSettingsHandler(permission)
            }
        }
    }

    /// Moves from the current step to the next ungranted, verifiable permission.
    ///
    /// An unknown Local Network step is skipped because the system may not list the app before a
    /// real local-network operation. This method only changes the selected step; it never changes
    /// a status and never marks Local Network as granted.
    @discardableResult
    public func continueToNextVerifiablePermission(openSettings: Bool = true) -> Bool {
        guard !isStopped, !isFinished, !isAwaitingSystemPrompt, permissions.count > 1 else {
            return false
        }

        let order = Array((currentIndex + 1)..<permissions.count) + Array(0..<currentIndex)
        guard let target = order.first(where: { index in
            let permission = permissions[index]
            return statuses[permission]?.isGranted != true && !isUnverifiable(permission)
        }) else {
            return false
        }

        selectPermission(at: target, openSettings: openSettings)
        return true
    }

    /// Hands an unverifiable Local Network step back to the host to re-run its product operation.
    ///
    /// The guide stops polling, cancels pending system-prompt work, and dismisses its panel before
    /// invoking `onRetry`, so a guide presented by the retry cannot be closed by this one. This
    /// method never reports all permissions granted and never changes the Local Network status.
    @discardableResult
    public func retryUnverifiablePermission() -> Bool {
        guard canRetryUnverifiable else { return false }
        didRequestRetry = true
        isStopped = true
        cancelPendingRequest()
        stopMonitoring()
        onRequestDismiss?()
        onRetry?()
        return true
    }

    /// Opens System Settings for the current permission (and triggers native prompt if applicable).
    public func openCurrentSettings(requestFirst: Bool = false) {
        guard !isStopped, !isAwaitingSystemPrompt, let permission = currentPermission else { return }
        if let asyncRequest = asyncPromptRequest(for: permission), statusProvider(permission) == .notDetermined {
            beginAsyncPromptRequest(asyncRequest)
            return
        }
        if requestFirst {
            _ = requestHandler(permission)
        }
        _ = openSettingsHandler(permission)
    }

    /// Reveals the host `.app` bundle in Finder as a manual drag fallback.
    public func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([appBundleURL])
    }

    /// Requests closing the guide window.
    public func requestDismiss() {
        isStopped = true
        cancelPendingRequest()
        stopMonitoring()
        onRequestDismiss?()
    }

    /// Starts periodic background polling for permission grants.
    public func startMonitoring() {
        guard pollingTask == nil, !isFinished, !isAwaitingSystemPrompt, !isStopped else { return }
        let interval = pollInterval
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                guard let self else { break }
                self.refreshStatuses()
                if self.isFinished {
                    break
                }
            }
        }
    }

    /// Stops periodic polling.
    public func stopMonitoring() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    /// Invalidates late system responses after the guide is dismissed or replaced.
    func cancelPendingRequest() {
        isStopped = true
        microphoneRequestGeneration &+= 1
        microphoneRequestTask?.cancel()
        microphoneRequestTask = nil
        isAwaitingSystemPrompt = false
    }

    private func requestAndOpenSettings(for permission: MacPermission) -> Bool {
        if permission == .localNetwork, statusProvider(permission) == .unknown {
            return false
        }
        if let asyncRequest = asyncPromptRequest(for: permission), statusProvider(permission) == .notDetermined {
            beginAsyncPromptRequest(asyncRequest)
            return true
        }
        _ = requestHandler(permission)
        _ = openSettingsHandler(permission)
        return false
    }

    private func asyncPromptRequest(for permission: MacPermission) -> (@MainActor () async -> Bool)? {
        switch permission {
        case .microphone:
            return requestMicrophoneAuthorization
        case .camera:
            return requestCameraAuthorization
        case .speechRecognition:
            return requestSpeechRecognitionAuthorization
        case .accessibility, .inputMonitoring, .screenRecording, .fullDiskAccess, .automation, .localNetwork:
            return nil
        }
    }

    private func beginAsyncPromptRequest(_ request: @escaping @MainActor () async -> Bool) {
        guard !isAwaitingSystemPrompt else { return }
        isAwaitingSystemPrompt = true
        microphoneRequestGeneration &+= 1
        let generation = microphoneRequestGeneration
        onSystemPromptStateChange?(true)
        microphoneRequestTask = Task { [weak self] in
            _ = await request()
            guard !Task.isCancelled, let self,
                  self.microphoneRequestGeneration == generation else { return }
            self.microphoneRequestTask = nil
            self.isAwaitingSystemPrompt = false
            self.refreshStatuses()
            if !self.isFinished, !self.isAwaitingSystemPrompt {
                self.onSystemPromptStateChange?(false)
            }
        }
    }

    private func evaluateInitialState() {
        for permission in permissions {
            statuses[permission] = statusProvider(permission)
        }

        if allGranted {
            isFinished = true
            return
        }

        if let firstPending = nextStepIndex(startingAt: 0) {
            currentIndex = firstPending
        }
    }

    /// Returns the next pending step, preferring permissions that can be verified now.
    ///
    /// An unknown Local Network status stays pending until every other ungranted permission has
    /// been handled, because the system may not have added the app before a real operation.
    private func nextStepIndex(startingAt start: Int) -> Int? {
        guard !permissions.isEmpty else { return nil }
        let normalizedStart = start % permissions.count
        let order = Array(normalizedStart..<permissions.count) + Array(0..<normalizedStart)
        let pending = order.filter { statuses[permissions[$0]]?.isGranted != true }
        return pending.first { !isUnverifiable(permissions[$0]) } ?? pending.first
    }

    private func isUnverifiable(_ permission: MacPermission) -> Bool {
        permission == .localNetwork && statuses[permission] == .unknown
    }

    private func finishIfNeeded() {
        isFinished = true
        isStopped = true
        stopMonitoring()
        guard !didInvokeAllGranted else { return }
        didInvokeAllGranted = true
        // The callback may present a new guide; dismiss this one before invoking it.
        onRequestDismiss?()
        onAllGranted?()
    }

    private static func defaultAppDisplayName() -> String {
        if let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !displayName.isEmpty
        {
            return displayName
        }
        if let bundleName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String,
           !bundleName.isEmpty
        {
            return bundleName
        }
        return ProcessInfo.processInfo.processName
    }
}
