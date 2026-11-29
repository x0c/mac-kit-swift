import AppKit
import Foundation
import MacKitCore
import MacKitLifecycle

/// Persistence hook for whether the menu bar icon is visible.
@MainActor
public protocol MenuBarIconVisibilityStoring: AnyObject {
    var isMenuBarIconVisible: Bool { get set }
}

/// Default `UserDefaults`-backed store for menu bar icon visibility (defaults to `true`).
@MainActor
public final class UserDefaultsMenuBarIconVisibilityStore: MenuBarIconVisibilityStoring {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "menuBarIconVisible") {
        self.defaults = defaults
        self.key = key
    }

    public var isMenuBarIconVisible: Bool {
        get {
            guard defaults.object(forKey: key) != nil else { return true }
            return defaults.bool(forKey: key)
        }
        set {
            defaults.set(newValue, forKey: key)
        }
    }
}

/// Compile-time-enforced specification for a standard macOS menu bar utility's right-click menu.
///
/// Every standard capability (open main window, launch at login, icon visibility, check for updates, quit)
/// is an explicit required parameter so omitting a capability requires an intentional typed choice rather
/// than silent omission. Product-visible copy remains app-injected.
@MainActor
public struct StandardStatusMenuSpec {
    public enum LaunchAtLoginOption {
        case enabled(
            title: String,
            action: () -> Void,
            state: () -> NSControl.StateValue
        )
        case disabled(reason: String)

        public var isEnabled: Bool {
            if case .enabled = self { return true }
            return false
        }
    }

    public enum IconVisibilityOption {
        case hideable(
            hideTitle: String,
            eligibility: IconHideEligibilityReason,
            store: any MenuBarIconVisibilityStoring,
            onVisibilityChanged: ((Bool) -> Void)? = nil
        )
        case alwaysVisible(reason: IconHideDisallowedReason)

        public var allowsHiding: Bool {
            if case .hideable = self { return true }
            return false
        }
    }

    public enum UpdatesOption {
        case enabled(title: String, action: () -> Void)
        case disabled(reason: String)

        public var isEnabled: Bool {
            if case .enabled = self { return true }
            return false
        }
    }

    public var leadingCommands: [StatusItemCommand]
    public var openMainWindowTitle: String
    public var openMainWindow: () -> Void
    public var launchAtLogin: LaunchAtLoginOption
    public var iconVisibility: IconVisibilityOption
    public var updates: UpdatesOption
    public var quitTitle: String
    public var quitKeyEquivalent: String
    public var quit: () -> Void

    public init(
        leadingCommands: [StatusItemCommand] = [],
        openMainWindowTitle: String,
        openMainWindow: @escaping () -> Void,
        launchAtLogin: LaunchAtLoginOption,
        iconVisibility: IconVisibilityOption,
        updates: UpdatesOption,
        quitTitle: String,
        quitKeyEquivalent: String = "q",
        quit: @escaping () -> Void
    ) {
        self.leadingCommands = leadingCommands
        self.openMainWindowTitle = openMainWindowTitle
        self.openMainWindow = openMainWindow
        self.launchAtLogin = launchAtLogin
        self.iconVisibility = iconVisibility
        self.updates = updates
        self.quitTitle = quitTitle
        self.quitKeyEquivalent = quitKeyEquivalent
        self.quit = quit
    }

    /// Builds the canonical ordered menu commands with semantic `StandardMenuSlot` tags.
    public func buildCommands(
        onHideIcon: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) -> [StatusItemCommand] {
        var items: [StatusItemCommand] = []

        if !leadingCommands.isEmpty {
            items.append(contentsOf: leadingCommands)
            items.append(.separator())
        }

        items.append(
            StatusItemCommand(
                title: openMainWindowTitle,
                standardSlot: .openMainWindow,
                action: openMainWindow
            )
        )

        var middleItems: [StatusItemCommand] = []
        if case let .enabled(title, action, state) = launchAtLogin {
            middleItems.append(
                StatusItemCommand(
                    title: title,
                    standardSlot: .launchAtLogin,
                    action: action,
                    state: state
                )
            )
        }
        if case let .hideable(hideTitle, _, _, _) = iconVisibility {
            middleItems.append(
                StatusItemCommand(
                    title: hideTitle,
                    standardSlot: .hideMenuBarIcon,
                    action: onHideIcon
                )
            )
        }

        if !middleItems.isEmpty {
            items.append(.separator())
            items.append(contentsOf: middleItems)
        }

        items.append(.separator())
        if case let .enabled(title, action) = updates {
            items.append(
                StatusItemCommand(
                    title: title,
                    standardSlot: .checkForUpdates,
                    action: action
                )
            )
        }
        items.append(
            StatusItemCommand(
                title: quitTitle,
                keyEquivalent: quitKeyEquivalent,
                standardSlot: .quit,
                action: onQuit
            )
        )

        return items
    }
}

/// Opinionated lifecycle and status-item coordinator for macOS menu bar utilities.
///
/// Wires `StatusItemController`, `TerminationGuard`, `LoginLaunchDetector.isSilentLoginLaunch`,
/// `MenuBarReopenPolicy`, and silent icon hiding/restoration into one single-source-of-truth host.
@MainActor
public final class StandardMenuBarAppHost {
    public let spec: StandardStatusMenuSpec
    public let statusItemController: StatusItemController
    public let terminationGuard: TerminationGuard
    public let menubarIsPrimaryEntry: Bool
    public let secondLaunchWindowSeconds: Double
    public private(set) var readyAt: Date

    private var iconVisibilityObservation: NSKeyValueObservation?
    private var isSynchronizingVisibility = false

    public var isIconVisible: Bool {
        switch spec.iconVisibility {
        case let .hideable(_, _, store, _):
            return store.isMenuBarIconVisible
        case .alwaysVisible:
            return true
        }
    }

    public init(
        spec: StandardStatusMenuSpec,
        menubarIsPrimaryEntry: Bool = true,
        secondLaunchWindowSeconds: Double = MenuBarReopenPolicy.defaultSecondLaunchWindowSeconds,
        terminationGuard: TerminationGuard = TerminationGuard(),
        onPrimaryAction: @escaping () -> Void
    ) {
        self.spec = spec
        self.menubarIsPrimaryEntry = menubarIsPrimaryEntry
        self.secondLaunchWindowSeconds = secondLaunchWindowSeconds
        self.terminationGuard = terminationGuard
        self.readyAt = Date()

        // Initialize with empty commands, then bind self-referential hide/quit closures.
        self.statusItemController = StatusItemController(
            commands: [],
            onPrimaryAction: onPrimaryAction
        )

        let commands = spec.buildCommands(
            onHideIcon: { [weak self] in
                self?.setIconVisible(false)
            },
            onQuit: { [weak self] in
                guard let self else { return }
                self.terminationGuard.allowTermination = true
                self.spec.quit()
            }
        )
        self.statusItemController.setCommands(commands)
        applyStoredVisibilityToStatusItem()
        observeSystemRemovalIfHideable()
    }

    /// Updates menu bar icon visibility. Hiding is always silent (never opens a recovery window).
    public func setIconVisible(_ visible: Bool) {
        switch spec.iconVisibility {
        case let .hideable(_, _, store, onVisibilityChanged):
            guard !isSynchronizingVisibility else { return }
            isSynchronizingVisibility = true
            defer { isSynchronizingVisibility = false }
            store.isMenuBarIconVisible = visible
            statusItemController.isIconVisible = visible
            onVisibilityChanged?(visible)
        case .alwaysVisible:
            statusItemController.isIconVisible = true
        }
    }

    /// Call from `applicationDidFinishLaunching`.
    /// Records readiness time, applies persisted icon visibility, and opens the main window only when
    /// the user explicitly cold-launched the app while the icon is hidden (never on login launches).
    @discardableResult
    public func handleDidFinishLaunching(
        isSilentLoginLaunch: Bool = LoginLaunchDetector.isSilentLoginLaunch,
        now: Date = Date()
    ) -> RecoveryPresentation {
        readyAt = now
        applyStoredVisibilityToStatusItem()
        if MenuBarReopenPolicy.shouldShowRecoveryWindow(
            iconVisible: isIconVisible,
            isLoginLaunch: isSilentLoginLaunch
        ) {
            spec.openMainWindow()
            return .showRecoveryWindow
        }
        return .none
    }

    /// Call from `applicationShouldHandleReopen(_:hasVisibleWindows:)`.
    @discardableResult
    public func handleReopen(now: Date = Date()) -> RecoveryPresentation {
        let presentation = MenuBarReopenPolicy.presentation(
            iconVisible: isIconVisible,
            isReopenOrLaunch: true,
            isLoginLaunch: false,
            menubarIsPrimaryEntry: menubarIsPrimaryEntry,
            secondsSinceReady: now.timeIntervalSince(readyAt),
            secondLaunchWindowSeconds: secondLaunchWindowSeconds
        )
        if presentation == .showRecoveryWindow {
            spec.openMainWindow()
        }
        return presentation
    }

    /// Call from `applicationShouldTerminate(_:)`.
    public func shouldTerminate() -> NSApplication.TerminateReply {
        terminationGuard.shouldTerminate() ? .terminateNow : .terminateCancel
    }

    /// Explicitly approves termination and invokes `terminate`.
    public func requestTermination(terminate: () -> Void = { NSApp.terminate(nil) }) {
        terminationGuard.allowTermination = true
        terminate()
    }

    /// Runs automated compliance verification against the live menu and optional settings-window parity slots.
    public func complianceViolations(
        settingsWindowSlots: Set<StandardMenuSlot>? = nil
    ) -> [StandardMenuCompliance.Violation] {
        StandardMenuCompliance.validate(
            snapshot: statusItemController.menuSnapshot(),
            expectsHideIcon: spec.iconVisibility.allowsHiding,
            expectsLaunchAtLogin: spec.launchAtLogin.isEnabled,
            expectsCheckForUpdates: spec.updates.isEnabled,
            settingsWindowSlots: settingsWindowSlots
        )
    }

    private func applyStoredVisibilityToStatusItem() {
        isSynchronizingVisibility = true
        defer { isSynchronizingVisibility = false }
        statusItemController.isIconVisible = isIconVisible
    }

    private func observeSystemRemovalIfHideable() {
        guard spec.iconVisibility.allowsHiding else {
            return
        }
        iconVisibilityObservation = statusItemController.statusItem.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            guard let newValue = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.handleSystemVisibilityChange(newValue)
            }
        }
    }

    private func handleSystemVisibilityChange(_ newValue: Bool) {
        guard !isSynchronizingVisibility,
              case let .hideable(_, _, store, onVisibilityChanged) = spec.iconVisibility
        else {
            return
        }
        if store.isMenuBarIconVisible != newValue {
            isSynchronizingVisibility = true
            store.isMenuBarIconVisible = newValue
            isSynchronizingVisibility = false
            onVisibilityChanged?(newValue)
        }
    }
}
