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
        #expect(MacPermission.localNetwork.supportsDragToSettings == false)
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
}
