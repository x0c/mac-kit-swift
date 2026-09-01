import AppKit

/// 附件应用（无程序坞图标）打开普通窗口时，临时切到普通激活，关掉再改回附件。
@MainActor
public final class AccessoryActivationSession {
    private var previousPolicy: NSApplication.ActivationPolicy?

    public init() {}

    public func beginIfAccessory() {
        guard NSApp.activationPolicy() == .accessory else { return }
        previousPolicy = .accessory
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func endIfNeeded() {
        if previousPolicy == .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
        previousPolicy = nil
    }
}
