import Foundation

/// Canonical slots for a standard macOS menu bar utility's right-click menu.
public enum StandardMenuSlot: String, CaseIterable, Hashable, Sendable {
    case openMainWindow
    case launchAtLogin
    case hideMenuBarIcon
    case checkForUpdates
    case quit
}

/// Explicit justification when a menu bar utility allows hiding its status bar icon.
public enum IconHideEligibilityReason: Equatable, Hashable, Sendable {
    /// The app has an equivalent primary entry such as a global hotkey or persistent main window.
    case alternatePrimaryEntry
    /// The app performs useful background work automatically without clicking the status icon.
    case backgroundAutomaticUtility
    /// Product-specific documented justification.
    case custom(String)
}

/// Explicit justification when a menu bar utility refuses to hide its status bar icon.
public enum IconHideDisallowedReason: Equatable, Hashable, Sendable {
    /// Clicking the status bar icon is the only trigger and the app has no automatic background work.
    case clickOnlyWithoutBackgroundWork
    /// Product-specific documented justification.
    case custom(String)
}

/// App-injected prompt shown after the user hides the menu bar icon, explaining how to reopen
/// the app from Applications / Spotlight and turn the menu bar icon back on in its window.
public struct HiddenIconPrompt: Equatable, Hashable, Sendable {
    public var title: String
    public var message: String
    public var confirmTitle: String

    public init(title: String, message: String, confirmTitle: String) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
    }

    public var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !confirmTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Pure snapshot of a built status bar menu for automated compliance verification.
public struct StandardMenuSnapshot: Equatable, Sendable {
    public var presentSlots: Set<StandardMenuSlot>
    public var titles: [StandardMenuSlot: String]
    public var customCommandCount: Int
    public var hiddenIconPrompt: HiddenIconPrompt?

    public init(
        presentSlots: Set<StandardMenuSlot>,
        titles: [StandardMenuSlot: String],
        customCommandCount: Int = 0,
        hiddenIconPrompt: HiddenIconPrompt? = nil
    ) {
        self.presentSlots = presentSlots
        self.titles = titles
        self.customCommandCount = customCommandCount
        self.hiddenIconPrompt = hiddenIconPrompt
    }
}

/// Automated compliance checks for menu bar utilities.
public enum StandardMenuCompliance {
    public enum Violation: Equatable, Hashable, Sendable {
        case missingRequiredSlot(StandardMenuSlot)
        case unexpectedHideIconSlot
        case emptyTitle(StandardMenuSlot)
        case missingHiddenIconPrompt
        case missingSettingsWindowParity(StandardMenuSlot)
    }

    /// Validates that a menu snapshot includes every expected standard slot with non-empty titles,
    /// provides a non-empty hidden-icon recovery prompt when hiding is enabled, omits `hideMenuBarIcon`
    /// when disallowed, and (when `settingsWindowSlots` is supplied) confirms settings/main-window
    /// parity for every standard capability exposed in the menu.
    public static func validate(
        snapshot: StandardMenuSnapshot,
        expectsHideIcon: Bool,
        expectsLaunchAtLogin: Bool = true,
        expectsCheckForUpdates: Bool = true,
        settingsWindowSlots: Set<StandardMenuSlot>? = nil
    ) -> [Violation] {
        var violations: [Violation] = []

        var required: [StandardMenuSlot] = [.openMainWindow]
        if expectsLaunchAtLogin {
            required.append(.launchAtLogin)
        }
        if expectsHideIcon {
            required.append(.hideMenuBarIcon)
        }
        if expectsCheckForUpdates {
            required.append(.checkForUpdates)
        }
        required.append(.quit)

        for slot in required {
            if !snapshot.presentSlots.contains(slot) {
                violations.append(.missingRequiredSlot(slot))
            } else {
                let trimmed = (snapshot.titles[slot] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    violations.append(.emptyTitle(slot))
                }
            }
        }

        if expectsHideIcon {
            guard let prompt = snapshot.hiddenIconPrompt, prompt.isValid else {
                violations.append(.missingHiddenIconPrompt)
                // Continue checking parity below.
                return appendParityViolations(violations, snapshot: snapshot, settingsWindowSlots: settingsWindowSlots)
            }
        } else if snapshot.presentSlots.contains(.hideMenuBarIcon) {
            violations.append(.unexpectedHideIconSlot)
        }

        return appendParityViolations(violations, snapshot: snapshot, settingsWindowSlots: settingsWindowSlots)
    }

    private static func appendParityViolations(
        _ initial: [Violation],
        snapshot: StandardMenuSnapshot,
        settingsWindowSlots: Set<StandardMenuSlot>?
    ) -> [Violation] {
        guard let windowSlots = settingsWindowSlots else { return initial }
        var violations = initial
        let paritySlots: [StandardMenuSlot] = [.launchAtLogin, .hideMenuBarIcon, .checkForUpdates, .quit]
        for slot in paritySlots where snapshot.presentSlots.contains(slot) {
            if !windowSlots.contains(slot) {
                violations.append(.missingSettingsWindowParity(slot))
            }
        }
        return violations
    }
}
