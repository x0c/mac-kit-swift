import AppKit

/// 附件应用（无程序坞图标）打开普通窗口时，临时切到普通激活并确保窗口稳定出现在当前空间最前层，关掉再改回附件。
@MainActor
public final class AccessoryActivationSession {
    private var previousPolicy: NSApplication.ActivationPolicy?

    public init() {}

    public func beginIfAccessory() {
        if NSApp.activationPolicy() == .accessory {
            previousPolicy = .accessory
            NSApp.setActivationPolicy(.regular)
        }
        activateApplication()
    }

    /// Brings `window` to the active Space and top of normal window z-order, including when the window
    /// was already open behind another app or triggered from a status bar `NSMenu` action.
    public func bringWindowToFront(_ window: NSWindow) {
        beginIfAccessory()
        window.collectionBehavior.insert(.moveToActiveSpace)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        activateApplication()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        // Re-assert activation on the next main run-loop turn after NSMenu tracking and
        // `.accessory -> .regular` WindowServer transitions settle so the previous frontmost
        // app does not reclaim z-order.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, window.isVisible else { return }
            self.activateApplication()
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    public func endIfNeeded() {
        if previousPolicy == .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
        previousPolicy = nil
    }

    private func activateApplication() {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
    }
}
