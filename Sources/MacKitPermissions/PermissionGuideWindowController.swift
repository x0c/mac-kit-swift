import AppKit
import SwiftUI

/// Non-activating floating panel that stays visible beside System Settings without stealing focus.
/// Keeps `canBecomeKey = false` so System Settings and its OpenPanel remain focused and ready
/// to receive app drops.
private final class NonActivatingGuidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Manages the floating side-by-side permission guide panel and magnetically tracks System Settings
/// and its `+` file-picker sheet at ~60 Hz.
@MainActor
public final class PermissionGuideWindowController: NSObject, NSWindowDelegate {
    private let coordinator: PermissionGuideCoordinator
    private let locator: SettingsWindowLocator
    private let appIcon: NSImage
    private let style: PermissionGuideStyle
    private let onBack: (@MainActor () -> Void)?
    private let liveState = PermissionGuideLiveState()

    private var panel: NSPanel?
    private var trackingTask: Task<Void, Never>?
    private var isProgrammaticMove = false
    private var userManuallyMovedPanel = false
    private var hasSeenSystemSettingsOnce = false
    private var shownAt: ContinuousClock.Instant?
    private var lastAnchorKind: SystemSettingsWindowKind = .none

    private static let launchGracePeriod: Duration = .seconds(2.5)
    private static let activePollInterval: Duration = .milliseconds(16)
    private static let idlePollInterval: Duration = .milliseconds(120)

    public init(
        coordinator: PermissionGuideCoordinator,
        locator: SettingsWindowLocator = SettingsWindowLocator(),
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage(),
        style: PermissionGuideStyle = .stepByStep,
        onBack: (@MainActor () -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.locator = locator
        self.appIcon = appIcon
        self.style = style
        self.onBack = onBack
        super.init()
    }

    /// Presents the floating guide panel beside System Settings and starts status & position tracking.
    public func show() {
        let panel = ensurePanel()
        userManuallyMovedPanel = false
        hasSeenSystemSettingsOnce = false
        lastAnchorKind = .none
        shownAt = ContinuousClock.now
        liveState.resetForPermissionChange()

        let snapshot = locator.inspectActiveSystemSettings()
        liveState.windowSnapshot = snapshot
        if snapshot.anchorFrame != nil {
            hasSeenSystemSettingsOnce = true
            lastAnchorKind = snapshot.kind
        }

        reposition(for: snapshot, animated: false)
        panel.orderFrontRegardless()
        coordinator.startMonitoring()
        startTrackingSettingsWindow()
    }

    /// Keeps the floating guide hidden below the system's first-authorization prompt.
    func suspendForSystemPrompt() {
        trackingTask?.cancel()
        trackingTask = nil
        coordinator.stopMonitoring()
        panel?.orderOut(nil)
    }

    /// Closes the floating guide panel and cancels tracking & status polling.
    public func dismiss() {
        trackingTask?.cancel()
        trackingTask = nil
        coordinator.stopMonitoring()
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    public func windowDidMove(_ notification: Notification) {
        if !isProgrammaticMove {
            userManuallyMovedPanel = true
        }
    }

    public func windowWillClose(_ notification: Notification) {
        trackingTask?.cancel()
        trackingTask = nil
        coordinator.stopMonitoring()
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }

        let rootView = PermissionGuideView(
            coordinator: coordinator,
            liveState: liveState,
            appIcon: appIcon,
            style: style,
            onBack: onBack,
            onDragStateChange: { [weak self] isDragging in
                self?.liveState.isDraggingApp = isDragging
                self?.setDraggingPassthrough(isDragging)
            },
            onDragCompleted: { [weak self] succeeded in
                guard let self, succeeded else { return }
                self.liveState.didDropApp = true
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []
        let initialSize = measuredGuideSize(for: hostingController)

        let panel = NonActivatingGuidePanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hostingController
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self

        self.panel = panel
        return panel
    }

    /// Makes the floating guide temporarily mouse-transparent while dragging the app bundle
    /// so drops into System Settings or its file picker underneath are never intercepted.
    func setDraggingPassthrough(_ isDragging: Bool) {
        guard let panel else { return }
        panel.ignoresMouseEvents = isDragging
        panel.alphaValue = isDragging ? 0.72 : 1.0
        if !isDragging {
            panel.orderFrontRegardless()
        }
    }

    private func startTrackingSettingsWindow() {
        trackingTask?.cancel()
        trackingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let interval = self.liveState.windowSnapshot.anchorFrame != nil
                    ? Self.activePollInterval
                    : Self.idlePollInterval
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                self.tickTracking()
            }
        }
    }

    private func tickTracking() {
        guard let panel else { return }
        let snapshot = locator.inspectActiveSystemSettings()

        if liveState.windowSnapshot != snapshot {
            liveState.windowSnapshot = snapshot
        }

        if snapshot.anchorFrame != nil {
            hasSeenSystemSettingsOnce = true
            let switchedAnchorKind = lastAnchorKind != .none && lastAnchorKind != snapshot.kind
            lastAnchorKind = snapshot.kind
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
            if !userManuallyMovedPanel {
                // Zero-lag direct tracking during continuous window drags; crisp glide when
                // switching between Main Settings and the `+` File Picker sheet.
                reposition(for: snapshot, animated: switchedAnchorKind)
            }
        } else {
            let withinGrace: Bool
            if let shownAt {
                withinGrace = (ContinuousClock.now - shownAt) < Self.launchGracePeriod
            } else {
                withinGrace = false
            }

            // Once System Settings has appeared, hide the floating guide whenever Settings is
            // closed, minimized, or moved to another Space, and re-show when it returns.
            if hasSeenSystemSettingsOnce || !withinGrace {
                if panel.isVisible, !liveState.isDraggingApp {
                    panel.orderOut(nil)
                }
            }
        }
    }

    private func reposition(for snapshot: SystemSettingsWindowSnapshot, animated: Bool) {
        guard let panel else { return }

        let desiredSize: CGSize
        if let hostingController = panel.contentViewController as? NSHostingController<PermissionGuideView> {
            desiredSize = measuredGuideSize(for: hostingController)
        } else {
            desiredSize = panel.frame.size
        }

        let anchorFrame = snapshot.anchorFrame
        let visibleFrame = targetVisibleFrame(for: anchorFrame)
        let alignment: PermissionGuideVerticalAlignment = style == .stepByStep ? .center : .top
        let targetFrame = PermissionGuidePlacement.frame(
            guideSize: desiredSize,
            settingsFrame: anchorFrame,
            visibleFrame: visibleFrame,
            verticalAlignment: alignment
        )

        let originDelta = max(
            abs(panel.frame.origin.x - targetFrame.origin.x),
            abs(panel.frame.origin.y - targetFrame.origin.y)
        )
        let sizeDelta = max(
            abs(panel.frame.size.width - targetFrame.size.width),
            abs(panel.frame.size.height - targetFrame.size.height)
        )
        guard originDelta > 0.5 || sizeDelta > 0.5 else {
            return
        }

        isProgrammaticMove = true
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
        isProgrammaticMove = false
    }

    private func measuredGuideSize(for hostingController: NSHostingController<PermissionGuideView>) -> CGSize {
        let fixedWidth: CGFloat = style == .stepByStep ? 304 : 336
        let minHeight: CGFloat = style == .stepByStep ? 180 : 96
        let fitted = hostingController.sizeThatFits(in: CGSize(width: fixedWidth, height: 1200))
        let width = fitted.width >= fixedWidth * 0.8 ? fitted.width : fixedWidth
        let height = max(fitted.height, minHeight)
        return CGSize(width: ceil(width), height: ceil(height))
    }

    private func targetVisibleFrame(for anchorFrame: CGRect?) -> CGRect {
        if let anchorFrame {
            let center = CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)
            if let matchingScreen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return matchingScreen.visibleFrame
            }
        }
        if let main = NSScreen.main {
            return main.visibleFrame
        }
        if let first = NSScreen.screens.first {
            return first.visibleFrame
        }
        return CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
