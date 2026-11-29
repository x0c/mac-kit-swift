import MacKitCore
import Testing

@Suite("StandardMenuCompliance")
struct StandardMenuComplianceTests {
    @Test("Passes when all five standard slots and window parity are present")
    func fullHideableCompliancePasses() {
        let snapshot = StandardMenuSnapshot(
            presentSlots: [.openMainWindow, .launchAtLogin, .hideMenuBarIcon, .checkForUpdates, .quit],
            titles: [
                .openMainWindow: "Open Main Window",
                .launchAtLogin: "Launch at Login",
                .hideMenuBarIcon: "Hide Menu Bar Icon",
                .checkForUpdates: "Check for Updates…",
                .quit: "Quit"
            ]
        )

        let violations = StandardMenuCompliance.validate(
            snapshot: snapshot,
            expectsHideIcon: true,
            settingsWindowSlots: [.launchAtLogin, .hideMenuBarIcon, .checkForUpdates, .quit]
        )
        #expect(violations.isEmpty)
    }

    @Test("Reports missing hideMenuBarIcon when hideable")
    func missingHideIconReported() {
        let snapshot = StandardMenuSnapshot(
            presentSlots: [.openMainWindow, .launchAtLogin, .checkForUpdates, .quit],
            titles: [
                .openMainWindow: "Open Main Window",
                .launchAtLogin: "Launch at Login",
                .checkForUpdates: "Check for Updates…",
                .quit: "Quit"
            ]
        )

        let violations = StandardMenuCompliance.validate(
            snapshot: snapshot,
            expectsHideIcon: true
        )
        #expect(violations == [.missingRequiredSlot(.hideMenuBarIcon)])
    }

    @Test("Reports unexpected hideMenuBarIcon when disallowed")
    func unexpectedHideIconReported() {
        let snapshot = StandardMenuSnapshot(
            presentSlots: [.openMainWindow, .launchAtLogin, .hideMenuBarIcon, .checkForUpdates, .quit],
            titles: [
                .openMainWindow: "Open Main Window",
                .launchAtLogin: "Launch at Login",
                .hideMenuBarIcon: "Hide Menu Bar Icon",
                .checkForUpdates: "Check for Updates…",
                .quit: "Quit"
            ]
        )

        let violations = StandardMenuCompliance.validate(
            snapshot: snapshot,
            expectsHideIcon: false
        )
        #expect(violations == [.unexpectedHideIconSlot])
    }

    @Test("Reports missing settings-window parity slots")
    func missingWindowParityReported() {
        let snapshot = StandardMenuSnapshot(
            presentSlots: [.openMainWindow, .launchAtLogin, .hideMenuBarIcon, .checkForUpdates, .quit],
            titles: [
                .openMainWindow: "Open Main Window",
                .launchAtLogin: "Launch at Login",
                .hideMenuBarIcon: "Hide Menu Bar Icon",
                .checkForUpdates: "Check for Updates…",
                .quit: "Quit"
            ]
        )

        let violations = StandardMenuCompliance.validate(
            snapshot: snapshot,
            expectsHideIcon: true,
            settingsWindowSlots: [.launchAtLogin, .quit]
        )
        #expect(violations.contains(.missingSettingsWindowParity(.hideMenuBarIcon)))
        #expect(violations.contains(.missingSettingsWindowParity(.checkForUpdates)))
        #expect(violations.count == 2)
    }

    @Test("Reports blank title on a required slot")
    func emptyTitleReported() {
        let snapshot = StandardMenuSnapshot(
            presentSlots: [.openMainWindow, .launchAtLogin, .checkForUpdates, .quit],
            titles: [
                .openMainWindow: "Open Main Window",
                .launchAtLogin: "   ",
                .checkForUpdates: "Check for Updates…",
                .quit: "Quit"
            ]
        )

        let violations = StandardMenuCompliance.validate(
            snapshot: snapshot,
            expectsHideIcon: false
        )
        #expect(violations == [.emptyTitle(.launchAtLogin)])
    }
}
