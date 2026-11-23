import Sparkle
import UserNotifications
import XCTest
@testable import MacKitUpdater

@MainActor
private final class FakeUpdateNotificationDriver: UpdateNotificationDriver {
    struct PostedNotification: Equatable {
        let identifier: String
        let title: String
        let body: String
    }

    var delegateInstalled = false
    var posted: [PostedNotification] = []
    var removedIdentifiers: [String] = []

    func installDelegateIfNeeded(_ delegate: any UNUserNotificationCenterDelegate) {
        delegateInstalled = true
    }

    func postUpdateNotification(identifier: String, title: String, body: String) {
        posted.append(PostedNotification(identifier: identifier, title: title, body: body))
    }

    func removeDeliveredNotification(identifier: String) {
        removedIdentifiers.append(identifier)
    }
}

@MainActor
final class GentleUpdateReminderTests: XCTestCase {
    func testUpdateAvailabilityStateDeduplicatesRepeatedWrites() {
        let state = UpdateAvailabilityState()
        XCTAssertNil(state.availableVersion)

        state.setAvailableVersion("1.2.0")
        XCTAssertEqual(state.availableVersion, "1.2.0")

        state.setAvailableVersion("1.2.0")
        XCTAssertEqual(state.availableVersion, "1.2.0")

        state.setAvailableVersion(nil)
        XCTAssertNil(state.availableVersion)
    }

    func testMenuBarOnlyPostsNotificationAndTracksVersionOnDeferredUpdate() {
        let driver = FakeUpdateNotificationDriver()
        let availability = UpdateAvailabilityState()
        var reportedChanges: [String?] = []
        var activateCount = 0

        let coordinator = GentleUpdateReminderCoordinator(
            mode: .menuBarOnly,
            availability: availability,
            notificationIdentifier: "test.app.update",
            appDisplayName: "SampleApp",
            notificationDriver: driver,
            isAppActive: { false },
            isChinesePreferred: { false }
        )
        coordinator.onAvailableVersionChange = { reportedChanges.append($0) }
        coordinator.onActivateUpdate = { activateCount += 1 }

        XCTAssertTrue(driver.delegateInstalled)
        XCTAssertTrue(coordinator.supportsGentleScheduledUpdateReminders)

        let dummyItem = SUAppcastItem.empty()
        XCTAssertFalse(coordinator.standardUserDriverShouldHandleShowingScheduledUpdate(dummyItem, andInImmediateFocus: false))
        XCTAssertTrue(coordinator.standardUserDriverShouldHandleShowingScheduledUpdate(dummyItem, andInImmediateFocus: true))

        coordinator.processShowingUpdate(false, displayVersion: "1.2.3", userInitiated: false)
        XCTAssertEqual(availability.availableVersion, "1.2.3")
        XCTAssertEqual(reportedChanges, ["1.2.3"])
        XCTAssertEqual(
            driver.posted,
            [
                .init(
                    identifier: "test.app.update",
                    title: "SampleApp Update Available",
                    body: "Version 1.2.3 is available. Click to view update details."
                )
            ]
        )

        coordinator.handleNotificationClick()
        XCTAssertEqual(activateCount, 1)

        // Duplicate notification/version write does not fire onAvailableVersionChange again.
        coordinator.processShowingUpdate(false, displayVersion: "1.2.3", userInitiated: false)
        XCTAssertEqual(reportedChanges, ["1.2.3"])

        coordinator.standardUserDriverDidReceiveUserAttention(forUpdate: dummyItem)
        XCTAssertNil(availability.availableVersion)
        XCTAssertEqual(reportedChanges, ["1.2.3", nil])
        XCTAssertEqual(driver.removedIdentifiers, ["test.app.update"])

        coordinator.processShowingUpdate(false, displayVersion: "1.2.4", userInitiated: false)
        coordinator.standardUserDriverWillFinishUpdateSession()
        XCTAssertNil(availability.availableVersion)
        XCTAssertEqual(driver.removedIdentifiers, ["test.app.update", "test.app.update"])
    }

    func testMenuBarOnlyClearsPendingStateWhenSparkleHandlesShowing() {
        let driver = FakeUpdateNotificationDriver()
        let availability = UpdateAvailabilityState(availableVersion: "1.2.0")

        let coordinator = GentleUpdateReminderCoordinator(
            mode: .menuBarOnly,
            availability: availability,
            notificationIdentifier: "test.app.update",
            appDisplayName: "SampleApp",
            notificationDriver: driver,
            isAppActive: { false },
            isChinesePreferred: { true }
        )

        coordinator.processShowingUpdate(true, displayVersion: "1.2.0", userInitiated: false)
        XCTAssertNil(availability.availableVersion)
        XCTAssertTrue(driver.posted.isEmpty)
        XCTAssertEqual(driver.removedIdentifiers, ["test.app.update"])
    }

    func testDockWithMenuBarNotifiesOnlyWhenBackgroundScheduledCheckRunsWhileInactive() {
        @MainActor
        final class ActiveFlag {
            var value = false
        }

        let driver = FakeUpdateNotificationDriver()
        let availability = UpdateAvailabilityState()
        let activeFlag = ActiveFlag()

        let coordinator = GentleUpdateReminderCoordinator(
            mode: .dockWithMenuBar,
            availability: availability,
            notificationIdentifier: "test.hybrid.update",
            appDisplayName: "HybridApp",
            notificationDriver: driver,
            isAppActive: { activeFlag.value },
            isChinesePreferred: { true }
        )

        let dummyItem = SUAppcastItem.empty()
        XCTAssertTrue(coordinator.standardUserDriverShouldHandleShowingScheduledUpdate(dummyItem, andInImmediateFocus: false))

        coordinator.processShowingUpdate(true, displayVersion: "2.0.0", userInitiated: false)
        XCTAssertEqual(availability.availableVersion, "2.0.0")
        XCTAssertEqual(
            driver.posted,
            [
                .init(
                    identifier: "test.hybrid.update",
                    title: "HybridApp 有新版本可用",
                    body: "版本 2.0.0 已发布，点击查看更新详情。"
                )
            ]
        )

        // When user initiates or app is already active, clear pending state and skip notification.
        activeFlag.value = true
        coordinator.processShowingUpdate(true, displayVersion: "2.0.0", userInitiated: false)
        XCTAssertNil(availability.availableVersion)
        XCTAssertEqual(driver.removedIdentifiers, ["test.hybrid.update"])

        activeFlag.value = false
        coordinator.processShowingUpdate(true, displayVersion: "2.0.0", userInitiated: true)
        XCTAssertNil(availability.availableVersion)
        XCTAssertEqual(driver.posted.count, 1)
    }

    func testSystemNotificationDriverNoOpsSafelyOutsideAppBundle() {
        let driver = SystemUpdateNotificationDriver()
        let coordinator = GentleUpdateReminderCoordinator(
            mode: .menuBarOnly,
            notificationIdentifier: "test.unbundled.update",
            appDisplayName: "Unbundled",
            notificationDriver: driver,
            isAppActive: { false },
            isChinesePreferred: { false }
        )
        driver.installDelegateIfNeeded(coordinator)
        driver.postUpdateNotification(identifier: "test.unbundled.update", title: "Title", body: "Body")
        driver.removeDeliveredNotification(identifier: "test.unbundled.update")
    }
}
