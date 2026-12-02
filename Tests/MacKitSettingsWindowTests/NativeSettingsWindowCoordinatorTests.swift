import AppKit
import XCTest
@testable import MacKitSettingsWindow

@MainActor
final class NativeSettingsWindowCoordinatorTests: XCTestCase {
    func testClampedFramePullsOffScreenWindowInsideVisibleBounds() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let offRightBottom = NSRect(x: 1300, y: -40, width: 520, height: 360)

        let clamped = SettingsWindowFrameClamping.clampedFrame(offRightBottom, within: visible)

        XCTAssertEqual(clamped.origin.x, 920)
        XCTAssertEqual(clamped.origin.y, 25)
        XCTAssertEqual(clamped.size, offRightBottom.size)
    }

    func testClampedFramePinsToLeadingEdgeWhenWindowExceedsVisibleSize() {
        let visible = NSRect(x: 100, y: 50, width: 400, height: 300)
        let oversized = NSRect(x: 20, y: 200, width: 600, height: 500)

        let clamped = SettingsWindowFrameClamping.clampedFrame(oversized, within: visible)

        XCTAssertEqual(clamped.origin.x, 100)
        XCTAssertEqual(clamped.origin.y, 50)
    }

    func testAttachAppliesTitleAutosaveAndClampsOnResize() {
        let center = NotificationCenter()
        let visible = NSRect(x: 0, y: 0, width: 1000, height: 700)
        var activated = 0
        var presented = 0

        let coordinator = NativeSettingsWindowCoordinator(
            title: "NeatMonitor Settings",
            frameAutosaveName: "MacResourceMonitor.Recovery.Test",
            notificationCenter: center,
            activateApp: { activated += 1 },
            visibleFrameProvider: { _ in visible }
        )
        coordinator.present = { presented += 1 }
        coordinator.show()

        XCTAssertEqual(presented, 1)
        XCTAssertEqual(activated, 1)

        let window = NSWindow(
            contentRect: NSRect(x: 850, y: 600, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        coordinator.attach(window)

        XCTAssertEqual(window.title, "NeatMonitor Settings")
        XCTAssertEqual(window.frameAutosaveName, "MacResourceMonitor.Recovery.Test")

        center.post(name: NSWindow.didResizeNotification, object: window)
        XCTAssertLessThanOrEqual(window.frame.maxX, visible.maxX)
        XCTAssertLessThanOrEqual(window.frame.maxY, visible.maxY)
        XCTAssertGreaterThanOrEqual(window.frame.minX, visible.minX)
        XCTAssertGreaterThanOrEqual(window.frame.minY, visible.minY)

        coordinator.detach()
    }
}
