import AppKit
import MacKitLifecycle
import Testing

@Suite("ForegroundWindowActivator")
@MainActor
struct ForegroundWindowActivatorTests {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 140),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }

    @Test("Deferred cold-launch request latches until window becomes available")
    func deferredRequestCompletesOnWindowMount() {
        _ = NSApplication.shared
        let activator = ForegroundWindowActivator()

        let immediate = activator.requestForeground { nil }
        #expect(immediate == false)
        #expect(activator.hasPendingForegroundRequest == true)

        let window = makeWindow()
        defer { window.orderOut(nil) }

        let completed = activator.windowDidBecomeAvailable(window)
        #expect(completed == true)
        #expect(activator.hasPendingForegroundRequest == false)
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
        #expect(window.isVisible)
    }

    @Test("Immediate foreground request orders existing window front without latching")
    func immediateRequestBringsExistingWindowFront() {
        _ = NSApplication.shared
        let activator = ForegroundWindowActivator()
        let window = makeWindow()
        defer { window.orderOut(nil) }

        let immediate = activator.requestForeground { window }
        #expect(immediate == true)
        #expect(activator.hasPendingForegroundRequest == false)
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
        #expect(window.isVisible)
    }

    @Test("Suppressed activator does not latch or order window front")
    func suppressedActivatorNoOps() {
        _ = NSApplication.shared
        let activator = ForegroundWindowActivator(isSuppressed: { true })
        let window = makeWindow()
        defer { window.orderOut(nil) }

        #expect(activator.requestForeground { nil } == false)
        #expect(activator.hasPendingForegroundRequest == false)
        #expect(activator.windowDidBecomeAvailable(window, force: true) == false)
        #expect(window.isVisible == false)
    }

    @Test("Cold open with createSceneIfMissing triggers registered scene opener once available")
    func coldOpenLatchesAndFiresSceneOpener() {
        _ = NSApplication.shared
        let activator = ForegroundWindowActivator()
        var openedCount = 0

        _ = activator.requestForeground(createSceneIfMissing: true) { nil }
        #expect(activator.hasPendingForegroundRequest == true)
        #expect(activator.hasPendingSceneOpen == true)

        activator.registerSceneOpener { openedCount += 1 }
        #expect(openedCount == 1)
        #expect(activator.hasPendingSceneOpen == false)
    }
}
