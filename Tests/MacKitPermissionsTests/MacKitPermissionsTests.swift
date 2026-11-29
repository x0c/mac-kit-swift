import CoreGraphics
import Foundation
import MacKitPermissions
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

@Suite("PermissionGuideCoordinator")
@MainActor
struct PermissionGuideCoordinatorTests {
    @Test("Skips already-granted permissions, advances on grant, and completes when all granted")
    func multiPermissionProgression() {
        let box = MutablePermissionBox([
            .accessibility: .granted,
            .inputMonitoring: .denied,
            .microphone: .notDetermined
        ])

        var openedSettings: [MacPermission] = []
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
            onAllGranted: { allGrantedCount += 1 },
            onRequestDismiss: { dismissCount += 1 }
        )

        // Deduplicated and starts on the first ungranted permission (.inputMonitoring).
        #expect(coordinator.permissions == [.accessibility, .inputMonitoring, .microphone])
        #expect(coordinator.currentPermission == .inputMonitoring)
        #expect(coordinator.grantedCount == 1)
        #expect(!coordinator.allGranted)
        #expect(!coordinator.isFinished)

        // Grant inputMonitoring -> should advance to microphone and open its Settings pane.
        box.statuses[.inputMonitoring] = .granted
        coordinator.refreshStatuses()

        #expect(coordinator.currentPermission == .microphone)
        #expect(coordinator.grantedCount == 2)
        #expect(openedSettings == [.microphone])
        #expect(allGrantedCount == 0)

        // Grant microphone -> should complete and fire callbacks once.
        box.statuses[.microphone] = .granted
        coordinator.refreshStatuses()

        #expect(coordinator.allGranted)
        #expect(coordinator.isFinished)
        #expect(allGrantedCount == 1)
        #expect(dismissCount == 1)

        // Subsequent refreshes are no-ops.
        coordinator.refreshStatuses()
        #expect(allGrantedCount == 1)
        #expect(dismissCount == 1)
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
