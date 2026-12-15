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
private final class FakeUpdatePromptPresenter: UpdatePromptPresenting {
    var isVisible = false
    var presentedInfos: [UpdatePromptInfo] = []
    var lastDeferDuringFullScreen: Bool?
    var dismissCount = 0

    private var onUpdateHandler: (@MainActor () -> Void)?
    private var onDismissHandler: (@MainActor () -> Void)?

    func present(
        _ info: UpdatePromptInfo,
        deferDuringFullScreen: Bool,
        onUpdate: @escaping @MainActor () -> Void,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        isVisible = true
        presentedInfos.append(info)
        lastDeferDuringFullScreen = deferDuringFullScreen
        onUpdateHandler = onUpdate
        onDismissHandler = onDismiss
    }

    func dismiss(animated: Bool) {
        isVisible = false
        dismissCount += 1
        onUpdateHandler = nil
        onDismissHandler = nil
    }

    func simulateUpdateClick() {
        let handler = onUpdateHandler
        dismiss(animated: false)
        handler?()
    }

    func simulateLaterClick() {
        let handler = onDismissHandler
        dismiss(animated: true)
        handler?()
    }
}

@MainActor
final class GentleUpdateReminderTests: XCTestCase {
    private func makeIsolatedSnoozeStore() -> (UpdateSnoozeStore, UserDefaults, String) {
        let suiteName = "MacKitUpdaterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (UpdateSnoozeStore(defaults: defaults), defaults, suiteName)
    }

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

    func testFloatingToastPresentsOnBackgroundUpdateAndSnoozesOnDismiss() {
        let driver = FakeUpdateNotificationDriver()
        let presenter = FakeUpdatePromptPresenter()
        let availability = UpdateAvailabilityState()
        let (snoozeStore, defaults, suiteName) = makeIsolatedSnoozeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        var reportedChanges: [String?] = []
        var activateCount = 0

        let coordinator = GentleUpdateReminderCoordinator(
            policy: .floatingToast(snoozeDuration: 24 * 3600),
            availability: availability,
            notificationIdentifier: "test.floating.update",
            appDisplayName: "NeatMonitor",
            currentVersion: "1.1.12",
            notificationDriver: driver,
            promptPresenter: presenter,
            snoozeStore: snoozeStore,
            isAppActive: { true },
            now: { clock },
            isChinesePreferred: { false }
        )
        coordinator.onAvailableVersionChange = { reportedChanges.append($0) }
        coordinator.onActivateUpdate = { activateCount += 1 }

        // Floating toast mode does not install UNUserNotificationCenterDelegate or post system notifications.
        XCTAssertFalse(driver.delegateInstalled)
        XCTAssertTrue(coordinator.supportsGentleScheduledUpdateReminders)

        let dummyItem = SUAppcastItem.empty()
        XCTAssertFalse(coordinator.standardUserDriverShouldHandleShowingScheduledUpdate(dummyItem, andInImmediateFocus: false))
        XCTAssertFalse(coordinator.standardUserDriverShouldHandleShowingScheduledUpdate(dummyItem, andInImmediateFocus: true))

        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.2.0",
            buildVersion: "49",
            summary: "Faster sampling and lower CPU usage.",
            userInitiated: false,
            isDownloadedReadyToInstall: false
        )

        XCTAssertTrue(coordinator.isAwaitingUserAttention)
        XCTAssertEqual(availability.availableVersion, "1.2.0")
        XCTAssertEqual(reportedChanges, ["1.2.0"])
        XCTAssertTrue(driver.posted.isEmpty)
        XCTAssertEqual(presenter.presentedInfos.count, 1)
        XCTAssertEqual(
            presenter.presentedInfos.first,
            UpdatePromptInfo(
                appDisplayName: "NeatMonitor",
                currentVersion: "1.1.12",
                targetDisplayVersion: "1.2.0",
                targetBuildVersion: "49",
                summary: "Faster sampling and lower CPU usage.",
                isDownloadedReadyToInstall: false
            )
        )

        // User clicks Later -> card dismisses, 24h snooze recorded, menu availability stays active.
        presenter.simulateLaterClick()
        XCTAssertFalse(presenter.isVisible)
        XCTAssertEqual(availability.availableVersion, "1.2.0")

        // Same build within 24h is suppressed.
        clock = clock.addingTimeInterval(3600)
        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.2.0",
            buildVersion: "49",
            summary: "Faster sampling and lower CPU usage.",
            userInitiated: false
        )
        XCTAssertEqual(presenter.presentedInfos.count, 1)

        // A newer build immediately breaks the snooze window.
        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.2.1",
            buildVersion: "50",
            summary: "Bug fix release.",
            userInitiated: false,
            isDownloadedReadyToInstall: true
        )
        XCTAssertEqual(presenter.presentedInfos.count, 2)
        XCTAssertEqual(presenter.presentedInfos.last?.isDownloadedReadyToInstall, true)

        // User clicks Update Now -> clears awaiting flag and activates Sparkle.
        presenter.simulateUpdateClick()
        XCTAssertEqual(activateCount, 1)
        XCTAssertFalse(coordinator.isAwaitingUserAttention)

        coordinator.standardUserDriverWillFinishUpdateSession()
        XCTAssertNil(availability.availableVersion)
    }

    func testFloatingToastClearsWhenUserInitiatesCheck() {
        let driver = FakeUpdateNotificationDriver()
        let presenter = FakeUpdatePromptPresenter()
        let availability = UpdateAvailabilityState(availableVersion: "1.2.0")
        let (snoozeStore, defaults, suiteName) = makeIsolatedSnoozeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = GentleUpdateReminderCoordinator(
            policy: .floatingToast(),
            availability: availability,
            notificationIdentifier: "test.floating.manual",
            appDisplayName: "NeatGit",
            currentVersion: "0.1.2",
            notificationDriver: driver,
            promptPresenter: presenter,
            snoozeStore: snoozeStore,
            isAppActive: { true },
            isChinesePreferred: { true }
        )

        coordinator.processShowingUpdate(true, displayVersion: "0.2.0", buildVersion: "4", userInitiated: true)
        XCTAssertNil(availability.availableVersion)
        XCTAssertFalse(coordinator.isAwaitingUserAttention)
        XCTAssertTrue(presenter.presentedInfos.isEmpty)
        XCTAssertEqual(presenter.dismissCount, 1)
    }

    func testLegacySystemNotificationMenuBarModeStillWorks() {
        let driver = FakeUpdateNotificationDriver()
        let presenter = FakeUpdatePromptPresenter()
        let availability = UpdateAvailabilityState()
        let (snoozeStore, defaults, suiteName) = makeIsolatedSnoozeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var reportedChanges: [String?] = []
        var activateCount = 0

        let coordinator = GentleUpdateReminderCoordinator(
            policy: .systemNotification(),
            legacyMode: .menuBarOnly,
            availability: availability,
            notificationIdentifier: "test.app.update",
            appDisplayName: "SampleApp",
            notificationDriver: driver,
            promptPresenter: presenter,
            snoozeStore: snoozeStore,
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
        XCTAssertTrue(presenter.presentedInfos.isEmpty)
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

        coordinator.standardUserDriverDidReceiveUserAttention(forUpdate: dummyItem)
        XCTAssertNil(availability.availableVersion)
        XCTAssertEqual(reportedChanges, ["1.2.3", nil])
        XCTAssertEqual(driver.removedIdentifiers, ["test.app.update"])
    }

    func testSystemNotificationDriverNoOpsSafelyOutsideAppBundle() {
        let driver = SystemUpdateNotificationDriver()
        let presenter = FakeUpdatePromptPresenter()
        let coordinator = GentleUpdateReminderCoordinator(
            policy: .systemNotification(),
            legacyMode: .menuBarOnly,
            notificationIdentifier: "test.unbundled.update",
            appDisplayName: "Unbundled",
            notificationDriver: driver,
            promptPresenter: presenter,
            isAppActive: { false },
            isChinesePreferred: { false }
        )
        driver.installDelegateIfNeeded(coordinator)
        driver.postUpdateNotification(identifier: "test.unbundled.update", title: "Title", body: "Body")
        driver.removeDeliveredNotification(identifier: "test.unbundled.update")
    }
}
