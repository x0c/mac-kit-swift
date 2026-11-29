import MacKitCore
import Testing
@testable import MyMenuBarApp

@Suite("StandardMenuBarCompliance")
@MainActor
struct StandardMenuBarComplianceTests {
    @Test("Status menu and settings window satisfy MacKit standard compliance")
    func standardMenuCompliance() {
        guard let host = AppDelegate.shared?.host else {
            Issue.record("AppDelegate host was not initialized")
            return
        }
        let violations = host.complianceViolations(
            settingsWindowSlots: SettingsView.exposedStandardSlots
        )
        #expect(violations.isEmpty)
    }
}
