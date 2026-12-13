import AppKit
import CoreGraphics
import Foundation
@testable import MacKitPermissions
import Testing

@Suite("PermissionGuidePlacement")
struct PermissionGuidePlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let guideSize = CGSize(width: 312, height: 220)

    @Test("Places guide to the right of System Settings with 16pt gap when it fits")
    func placesToRightWhenItFits() {
        let settingsFrame = CGRect(x: 200, y: 200, width: 700, height: 560)
        let result = PermissionGuidePlacement.frame(
            guideSize: guideSize,
            settingsFrame: settingsFrame,
            visibleFrame: screen
        )

        #expect(result.origin.x == settingsFrame.maxX + 16)
        #expect(result.maxY == settingsFrame.maxY)
        #expect(result.size == guideSize)
    }

    @Test("Falls back to the left of System Settings when right side overflows screen")
    func fallsBackToLeftWhenRightOverflows() {
        let settingsFrame = CGRect(x: 680, y: 200, width: 700, height: 560)
        let result = PermissionGuidePlacement.frame(
            guideSize: guideSize,
            settingsFrame: settingsFrame,
            visibleFrame: screen
        )

        #expect(result.origin.x == settingsFrame.minX - 16 - guideSize.width)
        #expect(result.maxY == settingsFrame.maxY)
        #expect(result.size == guideSize)
    }

    @Test("Centers guide inside visible frame when System Settings frame is nil")
    func centersWhenSettingsFrameIsNil() {
        let result = PermissionGuidePlacement.frame(
            guideSize: guideSize,
            settingsFrame: nil,
            visibleFrame: screen
        )

        #expect(result.midX == screen.midX)
        #expect(result.midY == screen.midY)
        #expect(result.size == guideSize)
    }

    @Test("Clamps guide inside visible frame when System Settings spans nearly full screen")
    func clampsInsideVisibleFrame() {
        let visible = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let hugeSettings = CGRect(x: 120, y: 80, width: 1160, height: 790)
        let result = PermissionGuidePlacement.frame(
            guideSize: guideSize,
            settingsFrame: hugeSettings,
            visibleFrame: visible
        )

        #expect(result.minX >= visible.minX)
        #expect(result.maxX <= visible.maxX)
        #expect(result.minY >= visible.minY)
        #expect(result.maxY <= visible.maxY)
    }

    @Test("Converts CoreGraphics top-left rect to AppKit bottom-left rect")
    func convertsCGToAppKitCoordinates() {
        let cgRect = CGRect(x: 100, y: 80, width: 700, height: 500)
        let appKitRect = SettingsWindowLocator.convertCGToAppKit(cgRect, primaryScreenHeight: 900)

        #expect(appKitRect == CGRect(x: 100, y: 320, width: 700, height: 500))
    }
}

@Suite("MacPermission")
struct MacPermissionTests {
    @Test("Drag-to-Settings support flags match macOS privacy pane behavior")
    func dragSupportFlags() {
        #expect(MacPermission.accessibility.supportsDragToSettings == true)
        #expect(MacPermission.inputMonitoring.supportsDragToSettings == true)
        #expect(MacPermission.screenRecording.supportsDragToSettings == true)
        #expect(MacPermission.fullDiskAccess.supportsDragToSettings == true)
        #expect(MacPermission.microphone.supportsDragToSettings == false)
        #expect(MacPermission.camera.supportsDragToSettings == false)
        #expect(MacPermission.speechRecognition.supportsDragToSettings == false)
        #expect(MacPermission.automation.supportsDragToSettings == false)
        #expect(MacPermission.localNetwork.supportsDragToSettings == false)
    }

    @Test("AppBundlePasteboardWriter provides Finder-compatible bundle drag types")
    func pasteboardWriterExportsFinderTypes() {
        let appURL = URL(fileURLWithPath: "/Applications/NeatSwitch.app")
        let writer = AppBundlePasteboardWriter(url: appURL)
        let types = writer.writableTypes(for: .general)

        #expect(types.contains(.fileURL))
        #expect(types.contains(.URL))
        #expect(types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")))
        #expect(types.contains(NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url")))
        #expect(types.contains(.string))
        #expect(writer.pasteboardPropertyList(forType: .fileURL) as? String == appURL.absoluteString)
        #expect(writer.pasteboardPropertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] == [appURL.path])
        #expect(writer.pasteboardPropertyList(forType: .string) as? String == appURL.path)
    }

    @Test("Camera, Speech Recognition, and Automation expose dedicated Settings anchors")
    func newPermissionsSettingsAnchors() {
        #expect(MacPermission.camera.systemSettingsURLs.first?.absoluteString.contains("Privacy_Camera") == true)
        #expect(MacPermission.speechRecognition.systemSettingsURLs.first?.absoluteString.contains("Privacy_SpeechRecognition") == true)
        #expect(MacPermission.automation.systemSettingsURLs.first?.absoluteString.contains("Privacy_Automation") == true)
    }

    @Test("Every permission has ordered System Settings fallback URLs")
    func systemSettingsURLsPresent() {
        for permission in MacPermission.allCases {
            let urls = permission.systemSettingsURLs
            #expect(urls.count >= 4)
            #expect(urls.allSatisfy { $0.scheme == "x-apple.systempreferences" })
            #expect(!permission.symbolName.isEmpty)
            #expect(!permission.localizedTitle.isEmpty)
        }
    }

    @Test("Accessibility uses Privacy_AccessibilityApps first on macOS 27+ with fallback to Privacy_Accessibility")
    func accessibilityMacOS27FallbackOrder() {
        let urls27 = MacPermission.accessibility.systemSettingsURLs(forMacOSMajorVersion: 27)
        #expect(urls27.first?.absoluteString.contains("Privacy_AccessibilityApps") == true)
        #expect(urls27.contains { $0.absoluteString.contains("Privacy_Accessibility") })

        let urls26 = MacPermission.accessibility.systemSettingsURLs(forMacOSMajorVersion: 26)
        #expect(urls26.first?.absoluteString.contains("Privacy_Accessibility") == true)
        #expect(!urls26.contains { $0.absoluteString.contains("Privacy_AccessibilityApps") })

        let title27 = MacPermission.accessibility.localizedTitle(forMacOSMajorVersion: 27)
        let title26 = MacPermission.accessibility.localizedTitle(forMacOSMajorVersion: 26)
        #expect(!title27.isEmpty)
        #expect(!title26.isEmpty)
        #expect(title27 != title26)
    }
}

private final class MutablePermissionBox: @unchecked Sendable {
    var statuses: [MacPermission: MacPermissionStatus]

    init(_ statuses: [MacPermission: MacPermissionStatus]) {
        self.statuses = statuses
    }

    func status(for permission: MacPermission) -> MacPermissionStatus {
        statuses[permission] ?? .denied
    }
}

@MainActor
private final class ControlledMicrophoneRequest {
    private var continuation: CheckedContinuation<Bool, Never>?
    let started: AsyncStream<Void>
    let returned: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let returnedContinuation: AsyncStream<Void>.Continuation

    init() {
        (started, startedContinuation) = AsyncStream.makeStream()
        (returned, returnedContinuation) = AsyncStream.makeStream()
    }

    func request() async -> Bool {
        let result = await withCheckedContinuation { continuation in
            self.continuation = continuation
            startedContinuation.yield(())
        }
        returnedContinuation.yield(())
        return result
    }

    func resolve(_ result: Bool) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}

private enum PermissionTestError: Error {
    case eventTimedOut
    case streamFinished
}

private func waitForEvent(_ stream: AsyncStream<Void>) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
            var iterator = stream.makeAsyncIterator()
            guard await iterator.next() != nil else { throw PermissionTestError.streamFinished }
        }
        group.addTask {
            try await Task.sleep(for: .seconds(2))
            throw PermissionTestError.eventTimedOut
        }
        defer { group.cancelAll() }
        try await group.next()
    }
}

@Suite("PermissionGuideCoordinator")
@MainActor
struct PermissionGuideCoordinatorTests {
    @Test("Skips already-granted permissions, advances on grant, and completes when all granted")
    func multiPermissionProgression() async throws {
        let box = MutablePermissionBox([
            .accessibility: .granted,
            .inputMonitoring: .denied,
            .microphone: .notDetermined
        ])
        let microphone = ControlledMicrophoneRequest()
        defer { microphone.resolve(false) }
        let (completed, completion) = AsyncStream<Void>.makeStream()
        var openedSettings: [MacPermission] = []
        var promptStates: [Bool] = []
        var allGrantedCount = 0
        var dismissCount = 0

        let coordinator = PermissionGuideCoordinator(
            permissions: [.accessibility, .inputMonitoring, .microphone, .inputMonitoring],
            appName: "TestApp",
            autoOpenSettingsOnAdvance: true,
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { permission in
                openedSettings.append(permission)
                return true
            },
            requestHandler: { _ in false },
            requestMicrophoneAuthorization: { await microphone.request() },
            onSystemPromptStateChange: { promptStates.append($0) },
            onAllGranted: { allGrantedCount += 1 },
            onRequestDismiss: { dismissCount += 1; completion.yield(()) }
        )

        #expect(coordinator.permissions == [.accessibility, .inputMonitoring, .microphone])
        #expect(coordinator.currentPermission == .inputMonitoring)
        #expect(coordinator.grantedCount == 1)
        #expect(!coordinator.isFinished)

        box.statuses[.inputMonitoring] = .granted
        coordinator.refreshStatuses()
        #expect(coordinator.currentPermission == .microphone)
        #expect(coordinator.grantedCount == 2)
        #expect(coordinator.isAwaitingSystemPrompt)
        #expect(openedSettings.isEmpty)
        #expect(promptStates == [true])
        try await waitForEvent(microphone.started)

        box.statuses[.microphone] = .granted
        microphone.resolve(true)
        try await waitForEvent(completed)
        #expect(coordinator.allGranted)
        #expect(coordinator.isFinished)
        #expect(!coordinator.isAwaitingSystemPrompt)
        #expect(allGrantedCount == 1)
        #expect(dismissCount == 1)
        #expect(openedSettings.isEmpty)
        #expect(promptStates == [true])

        coordinator.refreshStatuses()
        #expect(allGrantedCount == 1)
        #expect(dismissCount == 1)
    }

    @Test("Polling advances to a microphone request after suspending the guide")
    func pollingAdvanceSurvivesMonitoringCancellation() async throws {
        let box = MutablePermissionBox([.inputMonitoring: .denied, .microphone: .notDetermined])
        let microphone = ControlledMicrophoneRequest()
        defer { microphone.resolve(false) }
        let (completed, completion) = AsyncStream<Void>.makeStream()
        var activeCoordinator: PermissionGuideCoordinator?
        let coordinator = PermissionGuideCoordinator(
            permissions: [.inputMonitoring, .microphone],
            pollInterval: .milliseconds(10),
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in Issue.record("Unexpected Settings open"); return true },
            requestHandler: { _ in false },
            requestMicrophoneAuthorization: { await microphone.request() },
            onSystemPromptStateChange: { pending in
                if pending { activeCoordinator?.stopMonitoring() }
            },
            onAllGranted: { completion.yield(()) }
        )
        activeCoordinator = coordinator
        defer {
            coordinator.stopMonitoring()
            activeCoordinator = nil
        }

        coordinator.startMonitoring()
        box.statuses[.inputMonitoring] = .granted
        try await waitForEvent(microphone.started)
        #expect(coordinator.isAwaitingSystemPrompt)
        box.statuses[.microphone] = .granted
        microphone.resolve(true)
        try await waitForEvent(completed)
        #expect(coordinator.isFinished)
    }

    @Test("First microphone request waits for denial before offering Settings")
    func firstMicrophoneDenialKeepsSettingsClosedUntilUserAction() async throws {
        let box = MutablePermissionBox([.microphone: .notDetermined])
        let microphone = ControlledMicrophoneRequest()
        defer { microphone.resolve(false) }
        let (resumed, resume) = AsyncStream<Void>.makeStream()
        var openedSettings: [MacPermission] = []
        var promptStates: [Bool] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.microphone],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { openedSettings.append($0); return true },
            requestHandler: { _ in false },
            requestMicrophoneAuthorization: { await microphone.request() },
            onSystemPromptStateChange: { pending in
                promptStates.append(pending)
                if !pending { resume.yield(()) }
            }
        )

        #expect(coordinator.startInitialPermission())
        #expect(coordinator.isAwaitingSystemPrompt)
        #expect(openedSettings.isEmpty)
        try await waitForEvent(microphone.started)
        coordinator.refreshStatuses()
        #expect(openedSettings.isEmpty)

        box.statuses[.microphone] = .denied
        microphone.resolve(false)
        try await waitForEvent(resumed)
        #expect(promptStates == [true, false])
        #expect(!coordinator.isAwaitingSystemPrompt)
        #expect(openedSettings.isEmpty)
        coordinator.openCurrentSettings(requestFirst: true)
        #expect(openedSettings == [.microphone])
    }

    @Test("A late microphone response cannot reopen a dismissed guide")
    func dismissedGuideIgnoresLateMicrophoneResponse() async throws {
        let box = MutablePermissionBox([.microphone: .notDetermined])
        let microphone = ControlledMicrophoneRequest()
        defer { microphone.resolve(false) }
        var promptStates: [Bool] = []
        var completionCount = 0
        var dismissCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.microphone],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in Issue.record("Unexpected Settings open"); return true },
            requestMicrophoneAuthorization: { await microphone.request() },
            onSystemPromptStateChange: { promptStates.append($0) },
            onAllGranted: { completionCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        #expect(coordinator.startInitialPermission())
        try await waitForEvent(microphone.started)
        coordinator.requestDismiss()
        box.statuses[.microphone] = .granted
        microphone.resolve(true)
        try await waitForEvent(microphone.returned)
        try await Task.sleep(for: .milliseconds(30))
        #expect(!coordinator.isAwaitingSystemPrompt)
        #expect(promptStates == [true])
        #expect(completionCount == 0)
        #expect(dismissCount == 1)
    }

    @Test("A denied microphone opens Settings through the existing recovery path")
    func previouslyDeniedMicrophoneOpensSettings() {
        var openedSettings: [MacPermission] = []
        var requests: [MacPermission] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.microphone],
            statusProvider: { _ in .denied },
            openSettingsHandler: { openedSettings.append($0); return true },
            requestHandler: { requests.append($0); return false }
        )
        #expect(!coordinator.startInitialPermission())
        #expect(requests == [.microphone])
        #expect(openedSettings == [.microphone])
    }

    @Test("Completion dismisses the old guide before invoking the client callback")
    func completionDismissesBeforeClientCallback() {
        let box = MutablePermissionBox([.accessibility: .denied])
        var events: [String] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.accessibility],
            statusProvider: { box.status(for: $0) },
            onAllGranted: { events.append("completed") },
            onRequestDismiss: { events.append("dismissed") }
        )
        box.statuses[.accessibility] = .granted
        coordinator.refreshStatuses()
        #expect(events == ["dismissed", "completed"])
    }

    @Test("Marks finished immediately when all requested permissions are already granted")
    func alreadyGrantedFinishesImmediately() {
        let coordinator = PermissionGuideCoordinator(
            permissions: [.accessibility, .microphone],
            appName: "TestApp",
            statusProvider: { _ in .granted },
            openSettingsHandler: { _ in true },
            requestHandler: { _ in true }
        )

        #expect(coordinator.allGranted)
        #expect(coordinator.isFinished)
        #expect(coordinator.grantedCount == 2)
    }

    @Test("An unknown Local Network status requires manual verification and never opens Settings automatically")
    func localNetworkUnknownRequiresManualVerification() {
        let box = MutablePermissionBox([.localNetwork: .unknown])
        var openedSettings: [MacPermission] = []
        var requests: [MacPermission] = []
        var completionCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { openedSettings.append($0); return true },
            requestHandler: { requests.append($0); return false },
            onAllGranted: { completionCount += 1 }
        )

        #expect(coordinator.isLocalNetworkUnverifiable)
        #expect(coordinator.canRetryUnverifiable)
        #expect(!coordinator.hasRetryHandler)
        #expect(!coordinator.allGranted)
        #expect(!coordinator.isFinished)
        #expect(!coordinator.startInitialPermission())
        #expect(openedSettings.isEmpty)
        #expect(requests.isEmpty)
        #expect(!coordinator.continueToNextVerifiablePermission())

        coordinator.refreshStatuses()
        #expect(coordinator.isLocalNetworkUnverifiable)
        #expect(openedSettings.isEmpty)
        #expect(requests.isEmpty)
        #expect(completionCount == 0)
    }

    @Test("A multi-permission guide handles verifiable permissions before an unknown Local Network step")
    func multiPermissionPrefersVerifiableStepsBeforeUnknownLocalNetwork() {
        let box = MutablePermissionBox([
            .localNetwork: .unknown,
            .accessibility: .denied
        ])
        var openedSettings: [MacPermission] = []
        var completionCount = 0
        var dismissCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork, .accessibility],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { openedSettings.append($0); return true },
            requestHandler: { _ in false },
            onAllGranted: { completionCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        #expect(coordinator.currentPermission == .accessibility)
        #expect(!coordinator.isLocalNetworkUnverifiable)
        #expect(!coordinator.startInitialPermission())
        #expect(openedSettings == [.accessibility])

        box.statuses[.accessibility] = .granted
        coordinator.refreshStatuses()
        #expect(coordinator.currentPermission == .localNetwork)
        #expect(coordinator.isLocalNetworkUnverifiable)
        #expect(coordinator.canRetryUnverifiable)
        #expect(openedSettings == [.accessibility])
        #expect(!coordinator.allGranted)
        #expect(completionCount == 0)
        #expect(dismissCount == 0)
    }

    @Test("Switching away from unknown Local Network keeps it pending and returns after others are granted")
    func switchingAwayKeepsLocalNetworkPending() {
        let box = MutablePermissionBox([
            .localNetwork: .unknown,
            .accessibility: .denied
        ])
        var openedSettings: [MacPermission] = []
        var completionCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork, .accessibility],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { openedSettings.append($0); return true },
            requestHandler: { _ in false },
            onAllGranted: { completionCount += 1 }
        )

        #expect(coordinator.currentPermission == .accessibility)
        coordinator.selectPermission(at: 0, openSettings: false)
        #expect(coordinator.currentPermission == .localNetwork)
        #expect(coordinator.isLocalNetworkUnverifiable)

        #expect(coordinator.continueToNextVerifiablePermission(openSettings: false))
        #expect(coordinator.currentPermission == .accessibility)
        #expect(coordinator.statuses[.localNetwork] == .unknown)
        #expect(!coordinator.allGranted)

        box.statuses[.accessibility] = .granted
        coordinator.refreshStatuses()
        #expect(coordinator.currentPermission == .localNetwork)
        #expect(coordinator.isLocalNetworkUnverifiable)
        #expect(!coordinator.allGranted)
        #expect(completionCount == 0)
        #expect(openedSettings.isEmpty)
    }

    @Test("Existing coordinator trailing closure still dismisses")
    func existingCoordinatorTrailingClosureStillDismisses() {
        var events: [String] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { _ in .unknown },
            requestMicrophoneAuthorization: { false },
            onSystemPromptStateChange: { _ in },
            onAllGranted: {}
        ) {
            events.append("dismiss")
        }

        coordinator.requestDismiss()
        #expect(events == ["dismiss"])
    }

    @Test("Manual Local Network retry dismisses before retrying and never reports success")
    func manualLocalNetworkRetryDismissesBeforeRetrying() {
        let box = MutablePermissionBox([.localNetwork: .unknown])
        var events: [String] = []
        var coordinator: PermissionGuideCoordinator?
        let guide = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in Issue.record("Unexpected Settings open"); return true },
            requestHandler: { _ in Issue.record("Unexpected permission request"); return false },
            localNetworkRecovery: LocalNetworkRecovery(retry: {
                events.append("retry")
                _ = coordinator?.retryUnverifiablePermission()
            }),
            onAllGranted: { events.append("granted") },
            onRequestDismiss: { events.append("dismissed") }
        )
        coordinator = guide

        #expect(guide.hasRetryHandler)
        #expect(guide.retryUnverifiablePermission())
        #expect(events == ["dismissed", "retry"])
        #expect(!guide.allGranted)
        #expect(!guide.isFinished)
        #expect(!guide.canRetryUnverifiable)
        #expect(!guide.retryUnverifiablePermission())
        #expect(events == ["dismissed", "retry"])
    }

    @Test("Manual retry is unavailable until every other permission is granted")
    func manualRetryRequiresOtherPermissionsGranted() {
        let box = MutablePermissionBox([
            .localNetwork: .unknown,
            .accessibility: .denied
        ])
        var dismissCount = 0
        var retryCount = 0
        var grantedCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork, .accessibility],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in true },
            requestHandler: { _ in false },
            localNetworkRecovery: LocalNetworkRecovery(retry: { retryCount += 1 }),
            onAllGranted: { grantedCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        coordinator.selectPermission(at: 0, openSettings: false)
        #expect(!coordinator.canRetryUnverifiable)
        #expect(!coordinator.retryUnverifiablePermission())
        #expect(dismissCount == 0)
        #expect(retryCount == 0)

        box.statuses[.accessibility] = .granted
        coordinator.refreshStatuses()
        #expect(coordinator.currentPermission == .localNetwork)
        #expect(coordinator.canRetryUnverifiable)
        #expect(coordinator.retryUnverifiablePermission())
        #expect(dismissCount == 1)
        #expect(retryCount == 1)
        #expect(grantedCount == 0)
    }

    @Test("Retry without a host callback still dismisses without reporting success")
    func retryWithoutHostCallbackStillDismisses() {
        let box = MutablePermissionBox([.localNetwork: .unknown])
        var dismissCount = 0
        var grantedCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in true },
            requestHandler: { _ in false },
            onAllGranted: { grantedCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        #expect(coordinator.retryUnverifiablePermission())
        #expect(dismissCount == 1)
        #expect(grantedCount == 0)
        #expect(!coordinator.isFinished)
    }

    @Test("User cancellation dismisses without retrying")
    func userCancellationNeverRetries() {
        let box = MutablePermissionBox([.localNetwork: .unknown])
        var dismissCount = 0
        var retryCount = 0
        var grantedCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in true },
            requestHandler: { _ in false },
            localNetworkRecovery: LocalNetworkRecovery(retry: { retryCount += 1 }),
            onAllGranted: { grantedCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        coordinator.requestDismiss()
        #expect(dismissCount == 1)
        #expect(retryCount == 0)
        #expect(grantedCount == 0)
        #expect(!coordinator.retryUnverifiablePermission())
        #expect(dismissCount == 1)
        #expect(retryCount == 0)
    }

    @Test("Coordinator recovery overrides only the Local Network status")
    func coordinatorRecoveryOverridesOnlyLocalNetwork() {
        let box = MutablePermissionBox([
            .localNetwork: .denied,
            .accessibility: .denied
        ])
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork, .accessibility],
            statusProvider: { box.status(for: $0) },
            localNetworkRecovery: LocalNetworkRecovery(status: { .granted })
        )

        #expect(coordinator.statuses[.localNetwork] == .granted)
        #expect(coordinator.statuses[.accessibility] == .denied)
        #expect(!coordinator.allGranted)
    }

    @Test("Local Network completes only after the host provider reports a verified grant")
    func localNetworkCompletesOnlyAfterVerifiedGrant() {
        let box = MutablePermissionBox([.localNetwork: .unknown])
        var grantedCount = 0
        var dismissCount = 0
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { _ in true },
            requestHandler: { _ in false },
            onAllGranted: { grantedCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        #expect(!coordinator.allGranted)
        #expect(coordinator.isLocalNetworkUnverifiable)
        coordinator.refreshStatuses()
        #expect(grantedCount == 0)
        #expect(!coordinator.isFinished)

        box.statuses[.localNetwork] = .granted
        coordinator.refreshStatuses()
        #expect(coordinator.allGranted)
        #expect(coordinator.isFinished)
        #expect(grantedCount == 1)
        #expect(dismissCount == 1)
    }
}

@Suite("MacPermissionGuide")
@MainActor
struct MacPermissionGuideTests {
    @Test("Existing trailing closures still receive verified completion")
    func existingTrailingClosuresReceiveCompletion() {
        _ = NSApplication.shared
        let guide = MacPermissionGuide()
        defer { guide.dismiss() }
        var events: [String] = []

        guide.present(for: [], openSettings: false) {
            events.append("present-granted")
        }
        guide.ensure(
            .localNetwork,
            openSettings: false,
            localNetworkRecovery: LocalNetworkRecovery(status: { .granted })
        ) {
            events.append("ensure-granted")
        }

        #expect(events == ["present-granted", "ensure-granted"])
    }

    @Test("ensure forwards the host status provider and completes without presenting")
    func ensureForwardsStatusProvider() {
        _ = NSApplication.shared
        let guide = MacPermissionGuide()
        defer { guide.dismiss() }
        var grantedCount = 0

        guide.ensure(
            .localNetwork,
            openSettings: false,
            localNetworkRecovery: LocalNetworkRecovery(status: { .granted }),
            onGranted: { grantedCount += 1 }
        )

        #expect(grantedCount == 1)
        #expect(guide.activeCoordinator == nil)
    }

    @Test("A superseded guide cannot dismiss the guide that replaced it")
    func supersededGuideCannotDismissReplacement() {
        _ = NSApplication.shared
        let guide = MacPermissionGuide()
        defer { guide.dismiss() }
        let box = MutablePermissionBox([.localNetwork: .unknown])
        var retryCount = 0
        var firstGrantedCount = 0

        guide.present(
            for: [.localNetwork],
            openSettings: false,
            localNetworkRecovery: LocalNetworkRecovery(
                status: { box.status(for: .localNetwork) },
                retry: {
                    retryCount += 1
                    guide.present(
                        for: [.localNetwork],
                        openSettings: false,
                        localNetworkRecovery: LocalNetworkRecovery(status: { box.status(for: .localNetwork) })
                    )
                }
            ),
            onAllGranted: { firstGrantedCount += 1 }
        )

        guard let first = guide.activeCoordinator else {
            Issue.record("Expected a presented guide")
            return
        }
        #expect(first.isLocalNetworkUnverifiable)
        #expect(first.retryUnverifiablePermission())
        #expect(retryCount == 1)

        guard let replacement = guide.activeCoordinator else {
            Issue.record("Expected the retry to present a replacement guide")
            return
        }
        #expect(replacement !== first)
        #expect(replacement.isLocalNetworkUnverifiable)

        first.requestDismiss()
        #expect(guide.activeCoordinator === replacement)
        #expect(replacement.isLocalNetworkUnverifiable)

        box.statuses[.localNetwork] = .granted
        first.refreshStatuses()
        #expect(firstGrantedCount == 0)
        #expect(guide.activeCoordinator === replacement)
    }

    @Test("Undecided camera and speech recognition await native prompt before revealing guide")
    func undecidedCameraAndSpeechAwaitPrompt() async {
        let box = MutablePermissionBox([.camera: .notDetermined, .speechRecognition: .notDetermined])
        var openedSettings: [MacPermission] = []
        var promptStates: [Bool] = []
        var cameraRequests = 0
        var speechRequests = 0
        var allGrantedCount = 0

        let coordinator = PermissionGuideCoordinator(
            permissions: [.camera, .speechRecognition],
            autoOpenSettingsOnAdvance: true,
            statusProvider: { box.status(for: $0) },
            openSettingsHandler: { openedSettings.append($0); return true },
            requestHandler: { _ in false },
            requestCameraAuthorization: {
                cameraRequests += 1
                box.statuses[.camera] = .granted
                return true
            },
            requestSpeechRecognitionAuthorization: {
                speechRequests += 1
                box.statuses[.speechRecognition] = .granted
                return true
            },
            onSystemPromptStateChange: { promptStates.append($0) },
            onAllGranted: { allGrantedCount += 1 }
        )

        let pending = coordinator.startInitialPermission()
        #expect(pending == true)
        for _ in 0..<40 where !coordinator.isFinished {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(cameraRequests == 1)
        #expect(speechRequests == 1)
        #expect(openedSettings.isEmpty)
        #expect(promptStates.contains(true))
        #expect(coordinator.isFinished)
        #expect(allGrantedCount == 1)
    }
}
