import MacKitCore
import XCTest

final class PanelDismissPolicyTests: XCTestCase {
    func testKeepsClickInsidePanel() {
        let panel = KitRect(x: 10, y: 10, width: 100, height: 80)
        let click = KitPoint(x: 50, y: 40)
        XCTAssertFalse(PanelDismissPolicy.shouldHide(click: click, keptFrames: [panel]))
    }

    func testHidesClickOutsideAllFrames() {
        let panel = KitRect(x: 10, y: 10, width: 100, height: 80)
        let click = KitPoint(x: 200, y: 200)
        XCTAssertTrue(PanelDismissPolicy.shouldHide(click: click, keptFrames: [panel]))
    }

    func testKeepsClickOnStatusItem() {
        let panel = KitRect(x: 10, y: 10, width: 100, height: 80)
        let icon = KitRect(x: 300, y: 900, width: 22, height: 22)
        let click = KitPoint(x: 310, y: 910)
        XCTAssertFalse(PanelDismissPolicy.shouldHide(click: click, keptFrames: [panel, icon]))
    }
}

final class MenuBarAnchorPolicyTests: XCTestCase {
    func testRejectsEmptyRect() {
        let screen = KitRect(x: 0, y: 0, width: 1440, height: 900)
        let empty = KitRect(x: 0, y: 0, width: 0, height: 0)
        XCTAssertFalse(MenuBarAnchorPolicy.isMenuBarAnchor(empty, screens: [screen]))
    }

    func testRejectsBottomCorner() {
        let screen = KitRect(x: 0, y: 0, width: 1440, height: 900)
        let bottom = KitRect(x: 0, y: 0, width: 22, height: 22)
        XCTAssertFalse(MenuBarAnchorPolicy.isMenuBarAnchor(bottom, screens: [screen]))
    }

    func testAcceptsTopMenuBarBand() {
        let screen = KitRect(x: 0, y: 0, width: 1440, height: 900)
        let icon = KitRect(x: 700, y: 876, width: 22, height: 22)
        XCTAssertTrue(MenuBarAnchorPolicy.isMenuBarAnchor(icon, screens: [screen]))
    }
}

final class ConcentricCornerTests: XCTestCase {
    func testInnerRadiusIsOuterMinusInset() {
        XCTAssertEqual(ConcentricCorner.innerRadius(outer: 30, inset: 16), 14)
        XCTAssertEqual(ConcentricCorner.innerRadius(outer: 8, inset: 16), 0)
    }

    func testCapsuleWhenInnerIsHalfHeight() {
        let composerHeight = 40.0
        let margin = 16.0
        let inner = composerHeight / 2
        XCTAssertEqual(ConcentricCorner.outerRadius(inner: inner, inset: margin), 36)
    }

    func testCornerTipIsOutsideSolid() {
        let bounds = KitRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertFalse(ConcentricCorner.isInsideRoundedSolid(KitPoint(x: 0, y: 0), in: bounds, radius: 16))
        XCTAssertTrue(ConcentricCorner.isInsideRoundedSolid(KitPoint(x: 50, y: 50), in: bounds, radius: 16))
    }
}

final class LaunchAtLoginStatusMapperTests: XCTestCase {
    func testRequiresApprovalIsNotEnabled() {
        XCTAssertEqual(LaunchAtLoginStatusMapper.map(.requiresApproval), .needsApproval)
        XCTAssertFalse(LaunchAtLoginStatusMapper.map(.requiresApproval).isEffectivelyEnabled)
        XCTAssertEqual(LaunchAtLoginStatusMapper.map(.requiresApproval).menuTriState, .mixed)
    }

    func testEnabledMapsToOn() {
        XCTAssertEqual(LaunchAtLoginStatusMapper.map(.enabled), .on)
        XCTAssertTrue(LaunchAtLoginStatusMapper.map(.enabled).isEffectivelyEnabled)
    }

    func testNotRegisteredMapsToOff() {
        XCTAssertEqual(LaunchAtLoginStatusMapper.map(.notRegistered), .off)
        XCTAssertEqual(LaunchAtLoginStatusMapper.map(.notFound), .off)
    }
}

final class MenuBarReopenPolicyTests: XCTestCase {
    func testHiddenIconOnReopenShowsRecovery() {
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(iconVisible: false, isReopenOrLaunch: true),
            .showRecoveryWindow
        )
        XCTAssertTrue(MenuBarReopenPolicy.shouldShowRecoveryWindow(iconVisible: false))
    }

    func testVisibleIconDoesNotForceRecoveryByDefault() {
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(iconVisible: true, isReopenOrLaunch: true),
            .none
        )
        XCTAssertFalse(MenuBarReopenPolicy.shouldShowRecoveryWindow(iconVisible: true))
    }

    func testMenubarPrimarySecondLaunchWithinWindowShowsEvenIfIconVisible() {
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(
                iconVisible: true,
                isReopenOrLaunch: true,
                menubarIsPrimaryEntry: true,
                secondsSinceReady: 15
            ),
            .showRecoveryWindow
        )
    }

    func testMenubarPrimarySecondLaunchOutsideWindowDoesNotForceWhenIconVisible() {
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(
                iconVisible: true,
                isReopenOrLaunch: true,
                menubarIsPrimaryEntry: true,
                secondsSinceReady: 61
            ),
            .none
        )
    }

    func testMenubarPrimaryOutsideWindowStillShowsWhenIconHidden() {
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(
                iconVisible: false,
                isReopenOrLaunch: true,
                menubarIsPrimaryEntry: true,
                secondsSinceReady: 120
            ),
            .showRecoveryWindow
        )
    }

    func testLoginLaunchNeverShowsRecoveryEvenIfIconHidden() {
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(
                iconVisible: false,
                isReopenOrLaunch: true,
                isLoginLaunch: true
            ),
            .none
        )
        XCTAssertFalse(
            MenuBarReopenPolicy.shouldShowRecoveryWindow(iconVisible: false, isLoginLaunch: true)
        )
        XCTAssertEqual(
            MenuBarReopenPolicy.presentation(
                iconVisible: true,
                isReopenOrLaunch: true,
                isLoginLaunch: true,
                menubarIsPrimaryEntry: true,
                secondsSinceReady: 5
            ),
            .none
        )
    }
}

final class PersonalBuildUpdateCheckerTests: XCTestCase {
    func testDoesNotPretendUpToDate() {
        XCTAssertEqual(PersonalBuildUpdateChecker().check(), .noPublicChannel)
    }
}
