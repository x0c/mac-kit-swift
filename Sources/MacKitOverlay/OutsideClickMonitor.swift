#if os(macOS)
import AppKit
import MacKitCore

/// 全局 + 本地鼠标按下监听。形态 1 浮层用它做点外面关；关窗动作由调用方提供。
@MainActor
public final class OutsideClickMonitor {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    public var additionalKeptFrames: () -> [NSRect] = { [] }
    public var panelFrame: () -> NSRect = { .zero }
    public var isPanelVisible: () -> Bool = { false }
    public var isOwnWindow: (NSWindow?) -> Bool = { _ in false }
    public var onOutsideClick: () -> Void = {}

    public init() {}

    public func install() {
        remove()
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor in
                self?.handle(at: point, eventWindow: nil)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            guard let self else { return event }
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            self.handle(at: point, eventWindow: event.window)
            return event
        }
    }

    public func remove() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handle(at point: NSPoint, eventWindow: NSWindow?) {
        guard isPanelVisible() else { return }
        if isOwnWindow(eventWindow) { return }
        let kept = ([panelFrame()] + additionalKeptFrames()).map {
            KitRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height)
        }
        let click = KitPoint(x: point.x, y: point.y)
        guard PanelDismissPolicy.shouldHide(click: click, keptFrames: kept) else { return }
        onOutsideClick()
    }
}
#endif
