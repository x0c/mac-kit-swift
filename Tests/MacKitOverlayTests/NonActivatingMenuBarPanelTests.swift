import AppKit
@testable import MacKitOverlay
import Testing

@Suite("NonActivatingMenuBarPanel")
@MainActor
struct NonActivatingMenuBarPanelTests {
    @Test("Configures nonactivating, non-hiding, non-main panel defaults")
    func configuresPanelDefaults() {
        _ = NSApplication.shared
        let panel = NonActivatingMenuBarPanel()
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.styleMask.contains(.fullSizeContentView))
        #expect(panel.canHide == false)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.canBecomeKey == true)
        #expect(panel.level == .statusBar)
        #expect(panel.isFloatingPanel == true)
        #expect(panel.isReleasedWhenClosed == false)
    }

    @Test("Allows configuring key focus and panel defaults helper")
    func configuresExistingPanelViaHelper() {
        _ = NSApplication.shared
        let raw = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        NonActivatingPanelDefaults.configure(raw, level: .floating, collectionBehavior: [.canJoinAllSpaces])
        #expect(raw.canHide == false)
        #expect(raw.hidesOnDeactivate == false)
        #expect(raw.level == .floating)
        #expect(raw.collectionBehavior.contains(.canJoinAllSpaces))
    }

    @Test("Dismisses cleanly on NSApplication.willHideNotification")
    func dismissesOnWillHideNotification() async {
        _ = NSApplication.shared
        let panel = NonActivatingMenuBarPanel(contentRect: NSRect(x: -5000, y: -5000, width: 200, height: 120))
        panel.dismissesOnOutsideClick = false
        var didHide = false
        panel.onDidHide = { didHide = true }

        panel.presentNonActivating(makeKey: false)
        #expect(panel.isVisible == true)

        NotificationCenter.default.post(name: NSApplication.willHideNotification, object: NSApp)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(panel.isVisible == false)
        #expect(didHide == true)
    }
}
