import AppKit
import SwiftUI

/// Pasteboard writer that mimics a Finder-originated `.app` bundle drag so macOS
/// System Settings reliably accepts drops into Privacy & Security lists.
///
/// Design adapted from the MIT-licensed PermissionFlow reference (`AppDropArea.swift`).
public final class AppBundlePasteboardWriter: NSObject, NSPasteboardWriting {
    public let url: URL

    public init(url: URL) {
        self.url = url
        super.init()
    }

    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [
            .fileURL,
            .URL,
            NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"),
            .string
        ]
    }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .fileURL, .URL, NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"):
            return url.absoluteString
        case .string:
            return url.path
        default:
            return nil
        }
    }
}

/// AppKit-backed draggable app card view that starts a Finder-compatible `NSDraggingSession`
/// on the first mouse drag without requiring a prior activation click.
struct AppBundleDragView<Content: View>: NSViewRepresentable {
    let url: URL
    let appIcon: NSImage
    let minHeight: CGFloat
    let onDragStateChange: (Bool) -> Void
    let onDragCompleted: (Bool) -> Void
    let content: Content

    init(
        url: URL,
        appIcon: NSImage,
        minHeight: CGFloat = 44,
        onDragStateChange: @escaping (Bool) -> Void,
        onDragCompleted: @escaping (Bool) -> Void = { _ in },
        @ViewBuilder content: () -> Content
    ) {
        self.url = url
        self.appIcon = appIcon
        self.minHeight = minHeight
        self.onDragStateChange = onDragStateChange
        self.onDragCompleted = onDragCompleted
        self.content = content()
    }

    func makeNSView(context: Context) -> AppBundleDragSourceView {
        let view = AppBundleDragSourceView(
            url: url,
            appIcon: appIcon,
            minHeight: minHeight,
            rootView: AnyView(content.allowsHitTesting(false))
        )
        view.onDragStateChange = onDragStateChange
        view.onDragCompleted = onDragCompleted
        return view
    }

    func updateNSView(_ nsView: AppBundleDragSourceView, context: Context) {
        nsView.update(
            url: url,
            appIcon: appIcon,
            minHeight: minHeight,
            rootView: AnyView(content.allowsHitTesting(false))
        )
        nsView.onDragStateChange = onDragStateChange
        nsView.onDragCompleted = onDragCompleted
    }
}

@MainActor
final class AppBundleDragSourceView: NSView, NSDraggingSource {
    private var url: URL
    private var appIcon: NSImage
    private var minHeight: CGFloat
    private let hostingView: NSHostingView<AnyView>
    private var mouseDownPoint: NSPoint?
    private var hasBegunDragging = false

    var onDragStateChange: ((Bool) -> Void)?
    var onDragCompleted: ((Bool) -> Void)?

    init(url: URL, appIcon: NSImage, minHeight: CGFloat, rootView: AnyView) {
        self.url = url
        self.appIcon = appIcon
        self.minHeight = minHeight
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(url: URL, appIcon: NSImage, minHeight: CGFloat, rootView: AnyView) {
        self.url = url
        self.appIcon = appIcon
        self.minHeight = minHeight
        hostingView.rootView = rootView
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let fitting = hostingView.fittingSize
        return NSSize(width: NSView.noIntrinsicMetric, height: max(minHeight, fitting.height))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        hasBegunDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !hasBegunDragging, let mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - mouseDownPoint.x, current.y - mouseDownPoint.y) > 4 else { return }
        hasBegunDragging = true
        beginAppDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        hasBegunDragging = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        true
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        onDragStateChange?(true)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragStateChange?(false)
        onDragCompleted?(operation != [])
        mouseDownPoint = nil
        hasBegunDragging = false
    }

    private func beginAppDrag(with event: NSEvent) {
        let writer = AppBundlePasteboardWriter(url: url)
        let draggingItem = NSDraggingItem(pasteboardWriter: writer)
        let icon: NSImage
        if FileManager.default.fileExists(atPath: url.path) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            icon = (appIcon.copy() as? NSImage) ?? appIcon
        }
        icon.size = NSSize(width: 56, height: 56)

        let dragPoint = convert(event.locationInWindow, from: nil)
        let dragFrame = NSRect(x: dragPoint.x - 28, y: dragPoint.y - 28, width: 56, height: 56)
        draggingItem.setDraggingFrame(dragFrame, contents: icon)

        let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }
}
