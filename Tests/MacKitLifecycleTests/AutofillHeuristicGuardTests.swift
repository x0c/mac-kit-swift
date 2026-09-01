import MacKitLifecycle
import XCTest

final class AutofillHeuristicGuardTests: XCTestCase {
    func testRegisteredDefaultsDisableHeuristic() {
        let defaults = AutofillHeuristicGuard.registeredDefaults()
        XCTAssertEqual(defaults[AutofillHeuristicGuard.defaultsKey], false)
    }

    func testInstallDoesNotCrash() {
        let name = "MacKit.AutofillHeuristicGuardTests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: name) else {
            XCTFail("无法创建隔离偏好存储")
            return
        }
        AutofillHeuristicGuard.install(defaults: suite)
        XCTAssertEqual(suite.bool(forKey: AutofillHeuristicGuard.defaultsKey), false)
    }
}
