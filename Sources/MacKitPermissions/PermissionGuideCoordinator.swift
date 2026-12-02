import AppKit
import AVFoundation
import Foundation
import Observation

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
    private let autoOpenSettingsOnAdvance: Bool
    private let pollInterval: Duration
    private let onSystemPromptStateChange: (@MainActor (Bool) -> Void)?
    private let onAllGranted: (@MainActor () -> Void)?
    private let onRequestDismiss: (@MainActor () -> Void)?

    private var didInvokeAllGranted = false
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
        self.statusProvider = statusProvider
        self.openSettingsHandler = openSettingsHandler
        self.requestHandler = requestHandler
        self.requestMicrophoneAuthorization = requestMicrophoneAuthorization
        self.onSystemPromptStateChange = onSystemPromptStateChange
        self.onAllGranted = onAllGranted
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

    /// Re-evaluates all permission statuses, advances past granted items, and completes when all are granted.
    public func refreshStatuses() {
        guard !isFinished, !isAwaitingSystemPrompt else { return }

        let previousIndex = currentIndex
        for permission in permissions {
            statuses[permission] = statusProvider(permission)
        }

        if allGranted {
            finishIfNeeded()
            return
        }

        if let current = currentPermission, statuses[current]?.isGranted == true {
            if let nextIndex = firstUngrantedIndex(startingAfter: currentIndex)
                ?? firstUngrantedIndex(startingAt: 0)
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
    }

    /// Starts the first step. Returns true while a system microphone prompt is pending.
    @discardableResult
    func startInitialPermission() -> Bool {
        guard let permission = currentPermission else { return false }
        return requestAndOpenSettings(for: permission)
    }

    /// Selects a specific permission step.
    public func selectPermission(at index: Int, openSettings: Bool = true) {
        guard !isAwaitingSystemPrompt, permissions.indices.contains(index) else { return }
        currentIndex = index
        if openSettings, let permission = currentPermission {
            if permission == .microphone, statusProvider(permission) == .notDetermined {
                beginMicrophoneRequest()
            } else {
                _ = openSettingsHandler(permission)
            }
        }
    }

    /// Opens System Settings for the current permission (and triggers native prompt if applicable).
    public func openCurrentSettings(requestFirst: Bool = false) {
        guard !isAwaitingSystemPrompt, let permission = currentPermission else { return }
        if permission == .microphone, statusProvider(permission) == .notDetermined {
            beginMicrophoneRequest()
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
        cancelPendingRequest()
        stopMonitoring()
        onRequestDismiss?()
    }

    /// Starts periodic background polling for permission grants.
    public func startMonitoring() {
        guard pollingTask == nil, !isFinished, !isAwaitingSystemPrompt else { return }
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
        microphoneRequestGeneration &+= 1
        microphoneRequestTask?.cancel()
        microphoneRequestTask = nil
        isAwaitingSystemPrompt = false
    }

    private func requestAndOpenSettings(for permission: MacPermission) -> Bool {
        if permission == .microphone, statusProvider(permission) == .notDetermined {
            beginMicrophoneRequest()
            return true
        }
        _ = requestHandler(permission)
        _ = openSettingsHandler(permission)
        return false
    }

    private func beginMicrophoneRequest() {
        guard !isAwaitingSystemPrompt else { return }
        isAwaitingSystemPrompt = true
        microphoneRequestGeneration &+= 1
        let generation = microphoneRequestGeneration
        let request = requestMicrophoneAuthorization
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

        if let firstPending = firstUngrantedIndex(startingAt: 0) {
            currentIndex = firstPending
        }
    }

    private func firstUngrantedIndex(startingAt start: Int) -> Int? {
        guard start < permissions.count else { return nil }
        for idx in start..<permissions.count {
            if statuses[permissions[idx]]?.isGranted != true {
                return idx
            }
        }
        return nil
    }

    private func firstUngrantedIndex(startingAfter index: Int) -> Int? {
        firstUngrantedIndex(startingAt: index + 1)
    }

    private func finishIfNeeded() {
        isFinished = true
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
