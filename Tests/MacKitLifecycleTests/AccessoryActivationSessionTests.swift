import AppKit
import MacKitLifecycle
import Testing

@Suite("AccessoryActivationSession")
@MainActor
struct AccessoryActivationSessionTests {
    @Test("bringWindowToFront configures moveToActiveSpace and orders window visible")
    func bringWindowToFrontSetsMoveToActiveSpace() {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        let session = AccessoryActivationSession()
        session.bringWindowToFront(window)

        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
        #expect(window.isVisible)

        session.endIfNeeded()
    }
}
