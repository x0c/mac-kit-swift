import AppKit
import Foundation

/// Public single-entry facade for presenting macOS side-by-side permission onboarding guides.
@MainActor
public final class MacPermissionGuide {
    public static let shared = MacPermissionGuide()

    private var activeController: PermissionGuideWindowController?
    private var activeCoordinator: PermissionGuideCoordinator?

    public init() {}

    /// Presents a floating side-by-side guide for one or more required permissions.
    ///
    /// - Parameters:
    ///   - permissions: Ordered list of permissions to verify and guide. Already-granted permissions are skipped.
    ///   - openSettings: When `true` (default), opens Settings for the first ungranted permission.
    ///     An undecided microphone first shows the system prompt; a fresh denial keeps Settings closed.
    ///   - appName: Optional override for the displayed application name (defaults to `Bundle.main`).
    ///   - appBundleURL: Optional override for the dragged `.app` bundle URL (defaults to `Bundle.main.bundleURL`).
    ///   - onAllGranted: Invoked immediately if all permissions are already granted, or once the user finishes granting all of them.
    public func present(
        for permissions: [MacPermission],
        openSettings: Bool = true,
        appName: String? = nil,
        appBundleURL: URL = Bundle.main.bundleURL,
        onAllGranted: (@MainActor () -> Void)? = nil
    ) {
        dismiss()

        let coordinator = PermissionGuideCoordinator(
            permissions: permissions,
            appName: appName,
            appBundleURL: appBundleURL,
            autoOpenSettingsOnAdvance: openSettings,
            onSystemPromptStateChange: { [weak self] isPending in
                if isPending {
                    self?.activeController?.suspendForSystemPrompt()
                } else {
                    self?.activeController?.show()
                }
            },
            onAllGranted: onAllGranted,
            onRequestDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        if coordinator.allGranted {
            onAllGranted?()
            return
        }

        let controller = PermissionGuideWindowController(coordinator: coordinator)
        self.activeCoordinator = coordinator
        self.activeController = controller
        if openSettings, coordinator.startInitialPermission() {
            return
        }
        controller.show()
    }

    /// Ensures a single permission is granted, presenting the floating guide if needed.
    public func ensure(
        _ permission: MacPermission,
        openSettings: Bool = true,
        onGranted: (@MainActor () -> Void)? = nil
    ) {
        present(for: [permission], openSettings: openSettings, onAllGranted: onGranted)
    }

    /// Dismisses any currently presented permission guide window and stops polling.
    public func dismiss() {
        activeCoordinator?.cancelPendingRequest()
        activeController?.dismiss()
        activeController = nil
        activeCoordinator = nil
    }
}
