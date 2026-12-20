import AppKit
import SwiftUI

/// Non-activating floating panel that stays visible at the bottom-right of the primary display
/// without stealing focus or activating the host application.
private final class NonActivatingUpdatePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Ensures SwiftUI buttons inside the non-activating panel trigger on the first click even while another app is active,
/// and keeps the hosting layer transparent so macOS 26+ Liquid Glass samples the real desktop behind the panel.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureTransparentLayer()
    }

    override func layout() {
        super.layout()
        configureTransparentLayer()
    }

    private func configureTransparentLayer() {
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

@MainActor
public protocol UpdatePromptPresenting: AnyObject {
    var isVisible: Bool { get }
    func present(
        _ info: UpdatePromptInfo,
        deferDuringFullScreen: Bool,
        onUpdate: @escaping @MainActor () -> Void,
        onDismiss: @escaping @MainActor () -> Void
    )
    func dismiss(animated: Bool)
}

/// Manages the persistent non-activating bottom-right floating update prompt,
/// including cross-process stacking, fullscreen deferral, and screen-geometry reflow.
@MainActor
public final class UpdatePromptPanelController: UpdatePromptPresenting {
    private struct PendingRequest {
        let info: UpdatePromptInfo
        let deferDuringFullScreen: Bool
        let onUpdate: @MainActor () -> Void
        let onDismiss: @MainActor () -> Void
    }

    private let slotRegistry: UpdateToastSlotRegistry
    private let fullScreenDetector: any FullScreenDetecting
    private let bundleIdentifier: String
    private let appIconProvider: @MainActor () -> NSImage
    private let primaryVisibleFrameProvider: @MainActor () -> CGRect
    private let reduceMotionProvider: @MainActor () -> Bool

    private let slotToken = UUID().uuidString
    private var panel: NSPanel?
    private var activeInfo: UpdatePromptInfo?
    private var pendingRequest: PendingRequest?
    private var retryTask: Task<Void, Never>?
    private var isDismissing = false
    nonisolated(unsafe) private var hasAcquiredSlot = false
    nonisolated(unsafe) private var slotObserver: NSObjectProtocol?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var spaceObserver: NSObjectProtocol?

    public var isVisible: Bool {
        panel?.isVisible == true && !isDismissing
    }

    public init(
        slotRegistry: UpdateToastSlotRegistry = UpdateToastSlotRegistry(),
        fullScreenDetector: any FullScreenDetecting = SystemFullScreenDetector(),
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "app.mackit.updater",
        appIconProvider: @escaping @MainActor () -> NSImage = {
            NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        },
        primaryVisibleFrameProvider: @escaping @MainActor () -> CGRect = {
            NSScreen.screens.first?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        },
        reduceMotionProvider: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    ) {
        self.slotRegistry = slotRegistry
        self.fullScreenDetector = fullScreenDetector
        self.bundleIdentifier = bundleIdentifier
        self.appIconProvider = appIconProvider
        self.primaryVisibleFrameProvider = primaryVisibleFrameProvider
        self.reduceMotionProvider = reduceMotionProvider
        installObservers()
    }

    deinit {
        if let slotObserver {
            DistributedNotificationCenter.default().removeObserver(slotObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
        if hasAcquiredSlot {
            slotRegistry.release(token: slotToken)
        }
    }

    public func present(
        _ info: UpdatePromptInfo,
        deferDuringFullScreen: Bool = true,
        onUpdate: @escaping @MainActor () -> Void,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        let request = PendingRequest(
            info: info,
            deferDuringFullScreen: deferDuringFullScreen,
            onUpdate: onUpdate,
            onDismiss: onDismiss
        )

        if isVisible, activeInfo == info {
            return
        }

        pendingRequest = request
        attemptPresentation(request)
    }

    public func dismiss(animated: Bool = true) {
        pendingRequest = nil
        retryTask?.cancel()
        retryTask = nil
        activeInfo = nil

        guard let currentPanel = panel else {
            releaseSlotIfNeeded()
            return
        }
        guard !isDismissing else { return }

        isDismissing = true
        currentPanel.ignoresMouseEvents = true

        let finishDismiss: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            currentPanel.orderOut(nil)
            currentPanel.close()
            if self.panel === currentPanel {
                self.panel = nil
            }
            self.isDismissing = false
            self.releaseSlotIfNeeded()
        }

        if !animated || reduceMotionProvider() {
            finishDismiss()
            return
        }

        let targetFrame = currentPanel.frame.offsetBy(dx: 0, dy: -6)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            currentPanel.animator().alphaValue = 0
            currentPanel.animator().setFrame(targetFrame, display: true)
        }, completionHandler: {
            Task { @MainActor in
                finishDismiss()
            }
        })
    }

    private func attemptPresentation(_ request: PendingRequest) {
        if request.deferDuringFullScreen, fullScreenDetector.isPrimaryDisplayInFullScreen() {
            scheduleDeferredRetry()
            return
        }

        let cardView = UpdatePromptCardView(
            info: request.info,
            appIcon: appIconProvider(),
            onUpdate: { [weak self] in
                self?.dismiss(animated: false)
                request.onUpdate()
            },
            onLater: { [weak self] in
                self?.dismiss(animated: true)
                request.onDismiss()
            },
            onClose: { [weak self] in
                self?.dismiss(animated: true)
                request.onDismiss()
            }
        )

        let hostingView = FirstMouseHostingView(rootView: cardView)
        let fitting = hostingView.fittingSize
        let margin = UpdatePromptCardView.shadowMargin
        let panelSize = CGSize(
            width: max(UpdatePromptCardView.cardWidth + margin * 2, fitting.width),
            height: max(96 + margin * 2, fitting.height)
        )
        let visibleCardHeight = max(84, panelSize.height - margin * 2)

        let acquisition = slotRegistry.acquire(
            token: slotToken,
            bundleID: bundleIdentifier,
            height: visibleCardHeight
        )
        guard case .acquired(let stackOffsetBelow) = acquisition else {
            scheduleDeferredRetry()
            return
        }

        hasAcquiredSlot = true
        pendingRequest = nil
        retryTask?.cancel()
        retryTask = nil
        activeInfo = request.info

        let visibleFrame = primaryVisibleFrameProvider()
        let visibleCardFrame = UpdateToastPlacement.frame(
            cardSize: CGSize(width: panelSize.width - margin * 2, height: visibleCardHeight),
            stackOffsetBelow: stackOffsetBelow,
            primaryVisibleFrame: visibleFrame
        )
        let finalFrame = visibleCardFrame.insetBy(dx: -margin, dy: -margin)

        let targetPanel = ensurePanel(initialFrame: finalFrame)
        isDismissing = false
        targetPanel.ignoresMouseEvents = false
        targetPanel.contentView = hostingView
        hostingView.frame = NSRect(origin: .zero, size: finalFrame.size)

        if reduceMotionProvider() {
            targetPanel.setFrame(finalFrame, display: true)
            targetPanel.alphaValue = 1
            targetPanel.orderFrontRegardless()
        } else {
            let startFrame = finalFrame.offsetBy(dx: 0, dy: -12)
            targetPanel.setFrame(startFrame, display: false)
            targetPanel.alphaValue = 0
            targetPanel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                targetPanel.animator().alphaValue = 1
                targetPanel.animator().setFrame(finalFrame, display: true)
            }
        }
    }

    private func ensurePanel(initialFrame: CGRect) -> NSPanel {
        if let panel {
            return panel
        }
        let created = NonActivatingUpdatePanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.level = .floating
        created.isFloatingPanel = true
        created.hidesOnDeactivate = false
        created.canHide = false
        created.isReleasedWhenClosed = false
        created.isMovableByWindowBackground = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.panel = created
        return created
    }

    private func scheduleDeferredRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.retryPendingPresentationIfNeeded()
        }
    }

    private func retryPendingPresentationIfNeeded() {
        guard let request = pendingRequest else { return }
        attemptPresentation(request)
    }

    private func reflowVisiblePanel(animated: Bool) {
        guard isVisible, let panel, hasAcquiredSlot else { return }
        let offset = slotRegistry.currentOffset(for: slotToken) ?? 0
        let margin = UpdatePromptCardView.shadowMargin
        let visibleCardSize = CGSize(
            width: max(UpdatePromptCardView.cardWidth, panel.frame.width - margin * 2),
            height: max(84, panel.frame.height - margin * 2)
        )
        let visibleCardFrame = UpdateToastPlacement.frame(
            cardSize: visibleCardSize,
            stackOffsetBelow: offset,
            primaryVisibleFrame: primaryVisibleFrameProvider()
        )
        let targetFrame = visibleCardFrame.insetBy(dx: -margin, dy: -margin)
        guard abs(panel.frame.origin.x - targetFrame.origin.x) > 0.5
            || abs(panel.frame.origin.y - targetFrame.origin.y) > 0.5
        else {
            return
        }
        if animated && !reduceMotionProvider() {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func releaseSlotIfNeeded() {
        guard hasAcquiredSlot else { return }
        hasAcquiredSlot = false
        slotRegistry.release(token: slotToken)
    }

    private func installObservers() {
        slotObserver = DistributedNotificationCenter.default().addObserver(
            forName: .macKitUpdateToastSlotsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reflowVisiblePanel(animated: true)
                self?.retryPendingPresentationIfNeeded()
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reflowVisiblePanel(animated: false)
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.retryPendingPresentationIfNeeded()
            }
        }
    }
}
