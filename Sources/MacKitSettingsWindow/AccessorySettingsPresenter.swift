import AppKit
import MacKitLifecycle

/// 附件应用的设置窗外壳：打开时切到普通激活，关掉改回附件。内容视图由应用提供。
@MainActor
public final class AccessorySettingsPresenter: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let session = AccessoryActivationSession()
    private let title: String
    private let size: NSSize
    private let makeContent: () -> NSViewController

    public init(title: String, size: NSSize, makeContent: @escaping () -> NSViewController) {
        self.title = title
        self.size = size
        self.makeContent = makeContent
    }

    public func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = title
            window.contentViewController = makeContent()
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }

        session.beginIfAccessory()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    public func windowWillClose(_ notification: Notification) {
        session.endIfNeeded()
    }
}
