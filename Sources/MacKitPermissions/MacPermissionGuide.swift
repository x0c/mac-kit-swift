import AppKit
import Foundation

/// Product-owned evidence and retry action for Local Network access.
/// A retry runs the real feature; it does not assert that permission was granted.
public struct LocalNetworkRecovery {
    let status: @Sendable () -> MacPermissionStatus
    let retry: (@MainActor () -> Void)?

    public init(
        status: @escaping @Sendable () -> MacPermissionStatus = { .unknown },
        retry: (@MainActor () -> Void)? = nil
    ) {
        self.status = status
        self.retry = retry
    }
}

/// Public single-entry facade for presenting macOS side-by-side permission onboarding guides.
@MainActor
public final class MacPermissionGuide {
    public static let shared = MacPermissionGuide()

    private var activeController: PermissionGuideWindowController?
    private(set) var activeCoordinator: PermissionGuideCoordinator?
    private var presentationGeneration: UInt64 = 0

    public init() {}

    /// Presents a floating side-by-side guide for one or more required permissions.
    ///
    /// - Parameters:
    ///   - permissions: Ordered list of permissions to verify and guide. Already-granted permissions are skipped.
    ///   - openSettings: When `true` (default), opens Settings for the first ungranted permission.
    ///     An undecided microphone first shows the system prompt; a fresh denial keeps Settings closed.
    ///     An unverifiable Local Network step keeps Settings closed until the person acts.
    ///   - appName: Optional override for the displayed application name (defaults to `Bundle.main`).
    ///   - appBundleURL: Optional override for the dragged `.app` bundle URL (defaults to `Bundle.main.bundleURL`).
    ///   - localNetworkRecovery: Optional verified result and retry action for the product's own Local
    ///     Network operation. Other permissions always use their native status checks.
    ///   - onAllGranted: Invoked immediately if all permissions are already granted, or once the user finishes granting all of them.
    public func present(
        for permissions: [MacPermission],
        openSettings: Bool = true,
        appName: String? = nil,
        appBundleURL: URL = Bundle.main.bundleURL,
        localNetworkRecovery: LocalNetworkRecovery? = nil,
        onAllGranted: (@MainActor () -> Void)? = nil
    ) {
        dismiss()
        presentationGeneration &+= 1
        let generation = presentationGeneration

        let coordinator = PermissionGuideCoordinator(
            permissions: permissions,
            appName: appName,
            appBundleURL: appBundleURL,
            autoOpenSettingsOnAdvance: openSettings,
            localNetworkRecovery: localNetworkRecovery,
            onSystemPromptStateChange: { [weak self] isPending in
                guard let self, self.presentationGeneration == generation else { return }
                if isPending {
                    self.activeController?.suspendForSystemPrompt()
                } else {
                    self.activeController?.show()
                }
            },
            onAllGranted: onAllGranted,
            onRequestDismiss: { [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.dismiss()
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
        localNetworkRecovery: LocalNetworkRecovery? = nil,
        onGranted: (@MainActor () -> Void)? = nil
    ) {
        present(
            for: [permission],
            openSettings: openSettings,
            localNetworkRecovery: localNetworkRecovery,
            onAllGranted: onGranted
        )
    }

    /// Dismisses any currently presented permission guide window and stops polling.
    public func dismiss() {
        presentationGeneration &+= 1
        activeCoordinator?.cancelPendingRequest()
        activeController?.dismiss()
        activeController = nil
        activeCoordinator = nil
    }
}
