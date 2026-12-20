#if os(macOS)
import AppKit

/// Shared defaults for non-activating floating panels so ordering in a menu-bar
/// or utility panel never activates the app or unhides a `⌘H`-hidden application.
@MainActor
public enum NonActivatingPanelDefaults {
    public static func configure(
        _ panel: NSPanel,
        level: NSWindow.Level = .statusBar,
        collectionBehavior: NSWindow.CollectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
    ) {
        panel.isFloatingPanel = true
        panel.level = level
        panel.collectionBehavior = collectionBehavior
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        // Ordering in a hideable panel on macOS 27 unhides a `⌘H`-hidden app and raises its
        // ordinary windows even when `.nonactivatingPanel` is set. Explicit app Hide dismisses
        // visible panels through `NSApplication.willHideNotification`.
        panel.canHide = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
    }
}

/// Reusable non-activating menu-bar panel configured with `canHide = false`,
/// `NSApplication.willHideNotification` auto-dismissal, Escape handling, and optional
/// outside-click dismissal. Never calls `NSApp.activate(...)`.
@MainActor
open class NonActivatingMenuBarPanel: NSPanel {
    public var allowsKeyFocus: Bool = true
    public var dismissesOnOutsideClick: Bool = true
    public var additionalKeptFrames: () -> [NSRect] = { [] }
    public var onDidShow: (() -> Void)?
    public var onDidHide: (() -> Void)?

    private let outsideClickMonitor = OutsideClickMonitor()
    nonisolated(unsafe) private var willHideObserver: NSObjectProtocol?

    public init(
        contentRect: NSRect = NSRect(x: 0, y: 0, width: 320, height: 240),
        level: NSWindow.Level = .statusBar,
        collectionBehavior: NSWindow.CollectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        NonActivatingPanelDefaults.configure(
            self,
            level: level,
            collectionBehavior: collectionBehavior
        )
        installWillHideObserver()
        orderOut(nil)
    }

    deinit {
        if let willHideObserver {
            NotificationCenter.default.removeObserver(willHideObserver)
        }
    }

    override open var canBecomeKey: Bool { allowsKeyFocus }
    override open var canBecomeMain: Bool { false }

    override open func cancelOperation(_ sender: Any?) {
        hidePanel()
    }

    /// Presents the panel without activating the application or reordering its main windows.
    public func presentNonActivating(makeKey shouldMakeKey: Bool = true) {
        orderFrontRegardless()
        if shouldMakeKey && allowsKeyFocus {
            makeKey()
        }
        if dismissesOnOutsideClick {
            installOutsideClickMonitor()
        } else {
            outsideClickMonitor.remove()
        }
        onDidShow?()
    }

    /// Hides the panel and removes its outside-click monitor.
    public func hidePanel() {
        outsideClickMonitor.remove()
        guard isVisible else { return }
        orderOut(nil)
        onDidHide?()
    }

    private func installWillHideObserver() {
        willHideObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hidePanel()
            }
        }
    }

    private func installOutsideClickMonitor() {
        outsideClickMonitor.panelFrame = { [weak self] in self?.frame ?? .zero }
        outsideClickMonitor.isPanelVisible = { [weak self] in
            guard let self else { return false }
            return self.isVisible && NSApp.modalWindow == nil
        }
        outsideClickMonitor.isOwnWindow = { [weak self] window in
            guard let self else { return false }
            if window === self {
                return true
            }
            if let window {
                if window.parent === self || window.sheetParent === self {
                    return true
                }
                if window.level.rawValue >= NSWindow.Level.popUpMenu.rawValue {
                    return true
                }
            }
            return false
        }
        outsideClickMonitor.additionalKeptFrames = { [weak self] in
            self?.additionalKeptFrames() ?? []
        }
        outsideClickMonitor.onOutsideClick = { [weak self] in
            self?.hidePanel()
        }
        outsideClickMonitor.install()
    }
}
#endif
