import AppKit
import SwiftUI

/// Non-activating floating panel that stays visible beside System Settings without stealing focus.
/// Contains only buttons and the draggable app card (no `NSSwitch`), so keeping `canBecomeKey = false`
/// lets System Settings remain focused and ready to receive app drops.
private final class NonActivatingGuidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Manages the floating side-by-side permission guide panel and tracks System Settings geometry.
@MainActor
public final class PermissionGuideWindowController: NSObject, NSWindowDelegate {
    private let coordinator: PermissionGuideCoordinator
    private let locator: SettingsWindowLocator
    private let appIcon: NSImage

    private var panel: NSPanel?
    private var trackingTask: Task<Void, Never>?
    private var isProgrammaticMove = false
    private var userManuallyMovedPanel = false

    public init(
        coordinator: PermissionGuideCoordinator,
        locator: SettingsWindowLocator = SettingsWindowLocator(),
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    ) {
        self.coordinator = coordinator
        self.locator = locator
        self.appIcon = appIcon
        super.init()
    }

    /// Presents the floating guide panel beside System Settings and starts status & position tracking.
    public func show() {
        let panel = ensurePanel()
        userManuallyMovedPanel = false
        repositionBesideSettings(animated: false)
        panel.orderFrontRegardless()
        coordinator.startMonitoring()
        startTrackingSettingsWindow()
    }

    /// Keeps the floating guide below the system's first-authorization prompt.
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
            appIcon: appIcon,
            onDragStateChange: { [weak self] isDragging in
                self?.setDraggingPassthrough(isDragging)
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []
        let fittingSize = hostingController.view.fittingSize
        let initialSize = CGSize(
            width: max(fittingSize.width, 312),
            height: max(fittingSize.height, 180)
        )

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
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        self.panel = panel
        return panel
    }

    /// Makes the floating guide temporarily mouse-transparent while dragging the app bundle
    /// so drops into System Settings underneath are never intercepted by the guide window.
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
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { break }
                guard let self else { break }
                if !self.userManuallyMovedPanel {
                    self.repositionBesideSettings(animated: true)
                }
            }
        }
    }

    private func repositionBesideSettings(animated: Bool) {
        guard let panel else { return }

        if let contentView = panel.contentViewController?.view {
            let fitting = contentView.fittingSize
            if fitting.width > 0, fitting.height > 0 {
                let currentSize = panel.frame.size
                if abs(currentSize.width - fitting.width) > 1 || abs(currentSize.height - fitting.height) > 1 {
                    panel.setContentSize(fitting)
                }
            }
        }

        let settingsFrame = locator.activeSystemSettingsFrame()
        let visibleFrame = targetVisibleFrame(for: settingsFrame)
        let targetFrame = PermissionGuidePlacement.frame(
            guideSize: panel.frame.size,
            settingsFrame: settingsFrame,
            visibleFrame: visibleFrame
        )

        guard abs(panel.frame.origin.x - targetFrame.origin.x) > 1
            || abs(panel.frame.origin.y - targetFrame.origin.y) > 1
        else {
            return
        }

        isProgrammaticMove = true
        if animated {
            panel.animator().setFrame(targetFrame, display: true)
        } else {
            panel.setFrame(targetFrame, display: true)
        }
        isProgrammaticMove = false
    }

    private func targetVisibleFrame(for settingsFrame: CGRect?) -> CGRect {
        if let settingsFrame {
            let center = CGPoint(x: settingsFrame.midX, y: settingsFrame.midY)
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
