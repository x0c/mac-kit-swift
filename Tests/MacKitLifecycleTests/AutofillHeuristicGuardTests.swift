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

final class LoginLaunchDetectorAPITests: XCTestCase {
    func testDetectorIsReadableWithoutCrashing() {
        // 单测进程不是登录项拉起；只保证 API 可调用且返回 Bool。
        _ = LoginLaunchDetector.isLaunchedAsLoginItem
    }
}
