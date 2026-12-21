import SwiftUI

#if os(macOS)
import AppKit
import ObjectiveC
#endif

public extension View {
    /// Configures the enclosing native macOS `NSScrollView` to use thin overlay
    /// scrollers asynchronously without contesting SwiftUI `List`/`NSTableView`
    /// graph updates. Attach inside `ScrollView` or `Form` content.
    @ViewBuilder
    func nativeOverlayScrollers() -> some View {
        #if os(macOS)
        background {
            NativeOverlayScrollerConfiguration()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
public extension MacScrollerPreference {
    /// Immediately switches an AppKit-owned `NSScrollView` (including one
    /// whose document view is an `NSTableView`) to `.overlay` and keeps it
    /// on `.overlay` across `NSScroller.preferredScrollerStyleDidChangeNotification`.
    /// Never pass a SwiftUI `List`-owned scroll view here.
    @MainActor
    static func enforceOverlay(on scrollView: NSScrollView) {
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        NativeOverlayScrollerOwner.attach(to: scrollView, excludeTableViews: false)
    }
}

private struct NativeOverlayScrollerConfiguration: NSViewRepresentable {
    func makeNSView(context: Context) -> NativeOverlayScrollerView {
        NativeOverlayScrollerView()
    }

    func updateNSView(_ view: NativeOverlayScrollerView, context: Context) {
        view.applyOverlayStyleIfNeeded()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NativeOverlayScrollerView,
        context: Context
    ) -> CGSize? {
        .zero
    }
}

@MainActor
final class NativeOverlayScrollerView: NSView {
    private var retryScheduled = false
    private weak var attachedScrollView: NSScrollView?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        applyOverlayStyle()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyOverlayStyle()
    }

    func applyOverlayStyleIfNeeded() {
        if let scroll = enclosingScrollView, scroll === attachedScrollView {
            return
        }
        applyOverlayStyle()
    }

    func applyOverlayStyle() {
        if let scroll = enclosingScrollView {
            attachedScrollView = scroll
            NativeOverlayScrollerOwner.attach(to: scroll, excludeTableViews: true)
        } else if superview != nil {
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            retryScheduled = false
            // One attachment retry only; never poll a detached content view.
            if let scroll = enclosingScrollView {
                attachedScrollView = scroll
                NativeOverlayScrollerOwner.attach(to: scroll, excludeTableViews: true)
            }
        }
    }
}

/// The policy lives as long as the native container, even after its initial
/// SwiftUI row is virtualized. One observer serves all realized row markers.
@MainActor
final class NativeOverlayScrollerOwner: NSObject {
    private static var associationKey: UInt8 = 0
    private weak var scroll: NSScrollView?
    private var updateScheduled = false

    static func attach(to scroll: NSScrollView, excludeTableViews: Bool) {
        // SwiftUI's List coordinator re-applies the system scroller style
        // during its graph update and retiles synchronously; contesting it
        // reenters row hosting layout and aborts AttributeGraph.
        if excludeTableViews, scroll.documentView is NSTableView {
            return
        }
        let owner: NativeOverlayScrollerOwner
        if let existing = objc_getAssociatedObject(scroll, &associationKey) as? NativeOverlayScrollerOwner {
            owner = existing
        } else {
            owner = NativeOverlayScrollerOwner(scroll: scroll)
            objc_setAssociatedObject(scroll, &associationKey, owner, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        owner.scheduleOverlayStyle()
    }

    private init(scroll: NSScrollView) {
        self.scroll = scroll
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(preferredStyleChanged),
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil
        )
    }

    private func scheduleOverlayStyle() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            updateScheduled = false
            // Retiling during updateNSView or row attachment can reenter the
            // SwiftUI graph. Change geometry only after that update completes.
            guard let scroll else { return }
            if scroll.scrollerStyle != .overlay {
                scroll.scrollerStyle = .overlay
            }
        }
    }

    @objc nonisolated private func preferredStyleChanged(_ notification: Notification) {
        // AppKit also updates each scroll view for this notification. Reapply
        // after its delivery, without carrying the notification across actors.
        DispatchQueue.main.async { [weak self] in
            self?.scheduleOverlayStyle()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
#endif
