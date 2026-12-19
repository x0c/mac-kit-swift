import AppKit
import SwiftUI

/// Hosts the Skydive-style permission onboarding checklist window and coordinates
/// launching the magnetic floating guide beside System Settings for each selected item.
@MainActor
public final class PermissionOnboardingWindowController: NSObject, NSWindowDelegate {
    public let model: PermissionOnboardingModel
    private let appIcon: NSImage
    private let appBundleURL: URL
    private let localNetworkRecovery: LocalNetworkRecovery?
    private let onComplete: (@MainActor () -> Void)?
    private let onDismissed: (@MainActor () -> Void)?

    private var window: NSWindow?
    private var activeGuideController: PermissionGuideWindowController?
    private var activeGuideCoordinator: PermissionGuideCoordinator?
    private var guideGeneration: UInt64 = 0

    public init(
        items: [PermissionOnboardingItem],
        appName: String? = nil,
        appBundleURL: URL = Bundle.main.bundleURL,
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage(),
        title: String? = nil,
        subtitle: String? = nil,
        localNetworkRecovery: LocalNetworkRecovery? = nil,
        statusProvider: @escaping @Sendable (MacPermission) -> MacPermissionStatus = { $0.status },
        onComplete: (@MainActor () -> Void)? = nil,
        onDismissed: (@MainActor () -> Void)? = nil
    ) {
        let resolvedAppName = appName
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? ProcessInfo.processInfo.processName

        let localNetworkStatus = localNetworkRecovery?.status
        self.model = PermissionOnboardingModel(
            items: items,
            appName: resolvedAppName,
            title: title,
            subtitle: subtitle,
            statusProvider: { permission in
                if permission == .localNetwork, let localNetworkStatus {
                    return localNetworkStatus()
                }
                return statusProvider(permission)
            }
        )
        self.appIcon = appIcon
        self.appBundleURL = appBundleURL
        self.localNetworkRecovery = localNetworkRecovery
        self.onComplete = onComplete
        self.onDismissed = onDismissed
        super.init()

        self.model.onSelectPermission = { [weak self] permission in
            self?.presentFloatingGuide(for: permission)
        }
        self.model.onPermissionBecameGranted = { [weak self] _ in
            self?.handlePermissionGranted()
        }
        self.model.onContinue = { [weak self] in
            self?.finishAndClose(invokingComplete: true)
        }
        self.model.onClose = { [weak self] in
            self?.finishAndClose(invokingComplete: false)
        }
    }

    /// Shows the onboarding checklist window and starts live status polling.
    public func show() {
        let window = ensureWindow()
        positionOnRightHalfIfNeeded(window)
        window.makeKeyAndOrderFront(nil)
        NSApp?.activate(ignoringOtherApps: true)
        model.refreshStatuses()
        model.startMonitoring()
    }

    /// Closes both the onboarding window and any attached floating guide.
    public func dismiss() {
        dismissFloatingGuide()
        model.stopMonitoring()
        window?.orderOut(nil)
        window?.close()
        window = nil
    }

    public func windowWillClose(_ notification: Notification) {
        dismissFloatingGuide()
        model.stopMonitoring()
        onDismissed?()
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }

        let rootView = PermissionOnboardingView(model: model, appIcon: appIcon)
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]
        let fittingSize = hostingController.view.fittingSize
        let size = CGSize(
            width: max(500, fittingSize.width),
            height: max(380, fittingSize.height)
        )

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self

        self.window = window
        return window
    }

    private func positionOnRightHalfIfNeeded(_ window: NSWindow) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let size = window.frame.size
        // Place slightly right of center so System Settings + floating guide have clean room on the left.
        let x = min(
            visible.maxX - size.width - 36,
            max(visible.minX + 36, visible.midX + 40)
        )
        let y = visible.midY - size.height / 2
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func presentFloatingGuide(for permission: MacPermission) {
        dismissFloatingGuide()
        guideGeneration &+= 1
        let generation = guideGeneration

        let coordinator = PermissionGuideCoordinator(
            permissions: [permission],
            appName: model.appName,
            appBundleURL: appBundleURL,
            autoOpenSettingsOnAdvance: true,
            localNetworkRecovery: localNetworkRecovery,
            onSystemPromptStateChange: { [weak self] isPending in
                guard let self, self.guideGeneration == generation else { return }
                if isPending {
                    self.activeGuideController?.suspendForSystemPrompt()
                } else {
                    self.activeGuideController?.show()
                }
            },
            onAllGranted: { [weak self] in
                guard let self, self.guideGeneration == generation else { return }
                self.model.refreshStatuses()
            },
            onRequestDismiss: { [weak self] in
                guard let self, self.guideGeneration == generation else { return }
                self.dismissFloatingGuide()
                self.model.clearActiveInSettings()
            }
        )

        if coordinator.allGranted {
            model.refreshStatuses()
            return
        }

        let controller = PermissionGuideWindowController(
            coordinator: coordinator,
            appIcon: appIcon,
            style: .stepByStep,
            onBack: { [weak self] in
                guard let self, self.guideGeneration == generation else { return }
                self.dismissFloatingGuide()
                self.model.clearActiveInSettings()
                self.bringOnboardingWindowToFront()
            }
        )
        self.activeGuideCoordinator = coordinator
        self.activeGuideController = controller

        if coordinator.startInitialPermission() {
            return
        }
        controller.show()
    }

    private func handlePermissionGranted() {
        dismissFloatingGuide()
        bringOnboardingWindowToFront()
    }

    private func bringOnboardingWindowToFront() {
        window?.makeKeyAndOrderFront(nil)
        NSApp?.activate(ignoringOtherApps: true)
    }

    private func dismissFloatingGuide() {
        guideGeneration &+= 1
        activeGuideCoordinator?.cancelPendingRequest()
        activeGuideController?.dismiss()
        activeGuideController = nil
        activeGuideCoordinator = nil
    }

    private func finishAndClose(invokingComplete: Bool) {
        dismiss()
        if invokingComplete {
            onComplete?()
        }
        onDismissed?()
    }
}
