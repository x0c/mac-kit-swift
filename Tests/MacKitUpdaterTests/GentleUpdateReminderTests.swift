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

    func testAutomaticUpdateReadyPresentsRestartCardAndRespectsSnooze() {
        let driver = FakeUpdateNotificationDriver()
        let presenter = FakeUpdatePromptPresenter()
        let availability = UpdateAvailabilityState()
        let (snoozeStore, defaults, suiteName) = makeIsolatedSnoozeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        var activateCount = 0

        let coordinator = GentleUpdateReminderCoordinator(
            policy: .floatingToast(snoozeDuration: 24 * 3600),
            availability: availability,
            notificationIdentifier: "test.auto.ready",
            appDisplayName: "Corral",
            currentVersion: "1.1.3",
            notificationDriver: driver,
            promptPresenter: presenter,
            snoozeStore: snoozeStore,
            isAppActive: { true },
            now: { clock },
            isChinesePreferred: { true }
        )
        coordinator.onActivateUpdate = { activateCount += 1 }

        coordinator.processAutomaticUpdateReadyToInstall(
            displayVersion: "1.1.4",
            buildVersion: "244",
            summary: "Auto-collapsed completed turn steps."
        )

        XCTAssertTrue(coordinator.isAwaitingUserAttention)
        XCTAssertEqual(availability.availableVersion, "1.1.4")
        XCTAssertEqual(presenter.presentedInfos.count, 1)
        XCTAssertEqual(presenter.presentedInfos.last?.isDownloadedReadyToInstall, true)
        XCTAssertEqual(presenter.presentedInfos.last?.targetBuildVersion, "244")

        // User clicks Later -> snoozed for 24h, availability kept for Settings/menu.
        presenter.simulateLaterClick()
        XCTAssertFalse(presenter.isVisible)
        XCTAssertEqual(availability.availableVersion, "1.1.4")

        // A subsequent 30-min resumeInstallingUpdate callback for the same build stays snoozed.
        clock = clock.addingTimeInterval(30 * 60)
        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.1.4",
            buildVersion: "244",
            summary: "Auto-collapsed completed turn steps.",
            userInitiated: false,
            isDownloadedReadyToInstall: true
        )
        XCTAssertEqual(presenter.presentedInfos.count, 1)

        // Newer build breaks the snooze immediately and clicking Restart clears attention and activates Sparkle.
        coordinator.processAutomaticUpdateReadyToInstall(
            displayVersion: "1.1.5",
            buildVersion: "245",
            summary: "Next build."
        )
        XCTAssertEqual(presenter.presentedInfos.count, 2)
        XCTAssertEqual(presenter.presentedInfos.last?.isDownloadedReadyToInstall, true)

        presenter.simulateUpdateClick()
        XCTAssertEqual(activateCount, 1)
        XCTAssertFalse(coordinator.isAwaitingUserAttention)
        XCTAssertFalse(snoozeStore.shouldSuppressPrompt(forBuildVersion: "245", now: clock))
    }

    func testDelegateProxyDefersSilentReadyUntilCycleCompletionAndForwardsExternalDelegate() {
        final class CustomUpdaterDelegate: NSObject, SPUUpdaterDelegate {
            var didFinishCount = 0
            var willInstallOnQuitCalled = false
            var handleOnQuit = false

            func updater(
                _ updater: SPUUpdater,
                willInstallUpdateOnQuit item: SUAppcastItem,
                immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
            ) -> Bool {
                willInstallOnQuitCalled = true
                return handleOnQuit
            }

            func updater(
                _ updater: SPUUpdater,
                didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                error: (any Error)?
            ) {
                didFinishCount += 1
            }

            @objc func customExternalProbeSelector() {}
        }

        let external = CustomUpdaterDelegate()
        let proxy = SparkleUpdaterDelegateProxy(externalDelegate: external)
        var readyItems: [SUAppcastItem] = []
        proxy.onAutomaticUpdateReadyToInstall = { readyItems.append($0) }

        // Unrelated selectors on externalDelegate remain visible through responds(to:)/forwardingTarget(for:).
        let probeSelector = #selector(CustomUpdaterDelegate.customExternalProbeSelector)
        XCTAssertTrue(proxy.responds(to: probeSelector))
        XCTAssertTrue(proxy.forwardingTarget(for: probeSelector) as AnyObject? === external)

        // When external does not take over install-on-quit, proxy returns false and defers callback.
        let item = SUAppcastItem.empty()
        XCTAssertFalse(proxy.handleWillInstallUpdateOnQuit(item, externalHandled: false))
        XCTAssertTrue(readyItems.isEmpty)
        XCTAssertNotNil(proxy.pendingSilentInstallItem)

        proxy.completeUpdateCycleForTesting(updateCheck: .updatesInBackground, error: nil)
        XCTAssertEqual(readyItems.count, 1)
        XCTAssertNil(proxy.pendingSilentInstallItem)

        // If external delegate returns true, proxy does not fire onAutomaticUpdateReadyToInstall.
        XCTAssertTrue(proxy.handleWillInstallUpdateOnQuit(item, externalHandled: true))
        XCTAssertNil(proxy.pendingSilentInstallItem)
        proxy.completeUpdateCycleForTesting(updateCheck: .updatesInBackground, error: nil)
        XCTAssertEqual(readyItems.count, 1)

        // Abort clears pending silent item.
        XCTAssertFalse(proxy.handleWillInstallUpdateOnQuit(item, externalHandled: false))
        proxy.handleAbort(error: NSError(domain: "test", code: 1))
        XCTAssertNil(proxy.pendingSilentInstallItem)
        proxy.completeUpdateCycleForTesting(updateCheck: .updatesInBackground, error: nil)
        XCTAssertEqual(readyItems.count, 1)

        // Non-nil error on cycle finish clears pending item and suppresses ready callback.
        XCTAssertFalse(proxy.handleWillInstallUpdateOnQuit(item, externalHandled: false))
        proxy.completeUpdateCycleForTesting(updateCheck: .updatesInBackground, error: NSError(domain: "test", code: 2))
        XCTAssertNil(proxy.pendingSilentInstallItem)
        XCTAssertEqual(readyItems.count, 1)

        // Direct external delegate forwarding works when invoked with an SPUUpdater instance.
        let bundle = Bundle.main
        let updater = SPUUpdater(
            hostBundle: bundle,
            applicationBundle: bundle,
            userDriver: SPUStandardUserDriver(hostBundle: bundle, delegate: nil),
            delegate: proxy
        )
        XCTAssertFalse(proxy.updater(updater, willInstallUpdateOnQuit: item, immediateInstallationBlock: {}))
        XCTAssertTrue(external.willInstallOnQuitCalled)
        XCTAssertTrue(readyItems.count == 1)
        proxy.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        XCTAssertEqual(external.didFinishCount, 1)
        XCTAssertEqual(readyItems.count, 2)

        external.handleOnQuit = true
        XCTAssertTrue(proxy.updater(updater, willInstallUpdateOnQuit: item, immediateInstallationBlock: {}))
        proxy.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        XCTAssertEqual(external.didFinishCount, 2)
        XCTAssertEqual(readyItems.count, 2)
    }
}
