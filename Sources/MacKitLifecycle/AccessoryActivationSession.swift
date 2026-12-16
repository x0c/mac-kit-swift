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
        ForegroundWindowActivator.activateApplication()
    }

    /// Brings `window` to the active Space and top of normal window z-order, including when the window
    /// was already open behind another app or triggered from a status bar `NSMenu` action.
    public func bringWindowToFront(_ window: NSWindow) {
        beginIfAccessory()
        ForegroundWindowActivator.bringWindowToFront(window, moveToActiveSpace: true)
    }

    public func endIfNeeded() {
        if previousPolicy == .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
        previousPolicy = nil
    }
}
