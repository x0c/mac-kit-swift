import CoreGraphics
import Foundation
import XCTest
@testable import MacKitUpdater

final class UpdatePromptPolicyAndSlotTests: XCTestCase {
    // MARK: - UpdateSnoozeStore

    func testSnoozeSuppressesSameBuildWithinDurationAndExpiresAfter() {
        let suiteName = "MacKitUpdaterSnoozeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UpdateSnoozeStore(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertFalse(store.shouldSuppressPrompt(forBuildVersion: "49", now: start))

        store.recordSnooze(forBuildVersion: "49", duration: 24 * 3600, now: start)
        XCTAssertTrue(store.shouldSuppressPrompt(forBuildVersion: "49", now: start.addingTimeInterval(3600)))
        XCTAssertTrue(store.shouldSuppressPrompt(forBuildVersion: "49", now: start.addingTimeInterval(24 * 3600 - 1)))
        XCTAssertFalse(store.shouldSuppressPrompt(forBuildVersion: "49", now: start.addingTimeInterval(24 * 3600)))

        // Newer build breaks snooze immediately.
        XCTAssertFalse(store.shouldSuppressPrompt(forBuildVersion: "50", now: start.addingTimeInterval(60)))

        store.clear()
        XCTAssertFalse(store.shouldSuppressPrompt(forBuildVersion: "49", now: start.addingTimeInterval(60)))
    }

    // MARK: - UpdatePromptSummaryExtractor

    func testSummaryExtractorStripsHTMLAndBoilerplateHeadings() {
        let html = """
        <style>body { font-family: -apple-system; }</style>
        <h2>What's New</h2>
        <h3>v1.3.0</h3>
        <ul>
          <li>Added proactive bottom-right update reminders.</li>
          <li>Fixed memory spikes during sleep &amp; wake.</li>
          <li>Third item should be omitted.</li>
        </ul>
        """
        let summary = UpdatePromptSummaryExtractor.extract(from: html)
        XCTAssertEqual(
            summary,
            "Added proactive bottom-right update reminders. · Fixed memory spikes during sleep & wake."
        )
    }

    func testSummaryExtractorTruncatesLongTextAndHandlesEmptyInput() {
        XCTAssertNil(UpdatePromptSummaryExtractor.extract(from: nil))
        XCTAssertNil(UpdatePromptSummaryExtractor.extract(from: "   \n  "))
        XCTAssertNil(UpdatePromptSummaryExtractor.extract(from: "<h1>Release Notes</h1><h2>v2.0.0</h2>"))

        let longText = String(repeating: "A", count: 200)
        let summary = UpdatePromptSummaryExtractor.extract(from: longText, maxLength: 40)
        XCTAssertNotNil(summary)
        XCTAssertLessThanOrEqual(summary?.count ?? 999, 40)
        XCTAssertTrue(summary?.hasSuffix("…") == true)
    }

    func testSummaryExtractorSelectsBilingualSectionByPreferredLanguage() {
        let bilingual = """
        # NeatGit 0.2.0

        ### Changed
        - Native diff preview renders without WebKit.
        - Faster repository switching.

        ### 简体中文
        - 原生差异预览不再依赖 WebKit。
        - 切换仓库响应更快。
        """
        let zh = UpdatePromptSummaryExtractor.extract(from: bilingual, preferChinese: true)
        XCTAssertEqual(zh, "原生差异预览不再依赖 WebKit。 · 切换仓库响应更快。")

        let en = UpdatePromptSummaryExtractor.extract(from: bilingual, preferChinese: false)
        XCTAssertEqual(en, "Native diff preview renders without WebKit. · Faster repository switching.")
    }

    // MARK: - UpdateToastPlacement

    func testPlacementAnchorsBottomRightAndRespectsStackOffset() {
        let visibleFrame = CGRect(x: 0, y: 70, width: 1512, height: 877)
        let cardSize = CGSize(width: 336, height: 112)

        let first = UpdateToastPlacement.frame(
            cardSize: cardSize,
            stackOffsetBelow: 0,
            primaryVisibleFrame: visibleFrame
        )
        XCTAssertEqual(first.origin.x, 1512 - 16 - 336, accuracy: 0.01)
        XCTAssertEqual(first.origin.y, 70 + 16, accuracy: 0.01)

        let second = UpdateToastPlacement.frame(
            cardSize: cardSize,
            stackOffsetBelow: 112 + UpdateToastPlacement.stackSpacing,
            primaryVisibleFrame: visibleFrame
        )
        XCTAssertEqual(second.origin.x, first.origin.x, accuracy: 0.01)
        XCTAssertEqual(second.origin.y, first.maxY + UpdateToastPlacement.stackSpacing, accuracy: 0.01)
    }

    // MARK: - UpdateToastSlotRegistry

    func testSlotRegistryStacksUpToThreePrunesDeadPIDsAndReflows() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacKitSlotRegistryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var alivePIDs: Set<Int32> = [101, 102, 103, 104]
        var activePID: Int32 = 101
        var changeNotifications = 0

        let registry = UpdateToastSlotRegistry(
            directoryURL: tempDir,
            maxVisibleCards: 3,
            currentPID: { activePID },
            isProcessAlive: { alivePIDs.contains($0) },
            notifySlotsChanged: { changeNotifications += 1 }
        )

        let first = registry.acquire(token: "t1", bundleID: "app.one", height: 100)
        XCTAssertEqual(first, .acquired(stackOffsetBelow: 0))

        activePID = 102
        let second = registry.acquire(token: "t2", bundleID: "app.two", height: 120)
        XCTAssertEqual(second, .acquired(stackOffsetBelow: 110))

        activePID = 103
        let third = registry.acquire(token: "t3", bundleID: "app.three", height: 90)
        XCTAssertEqual(third, .acquired(stackOffsetBelow: 240))

        // Fourth concurrent app is deferred while 3 live prompts occupy the stack.
        activePID = 104
        let fourth = registry.acquire(token: "t4", bundleID: "app.four", height: 100)
        XCTAssertEqual(fourth, .deferred)

        // Release bottom slot -> remaining cards reflow downward and notification fires.
        registry.release(token: "t1")
        XCTAssertEqual(changeNotifications, 1)
        XCTAssertEqual(registry.currentOffset(for: "t2"), 0)
        XCTAssertEqual(registry.currentOffset(for: "t3"), 130)

        // Crash PID 102 -> automatically pruned when next app acquires a slot.
        alivePIDs.remove(102)
        let acquiredAfterCrash = registry.acquire(token: "t4", bundleID: "app.four", height: 100)
        XCTAssertEqual(acquiredAfterCrash, .acquired(stackOffsetBelow: 100))
        XCTAssertEqual(registry.activeEntries().map(\.token), ["t3", "t4"])
    }

    // MARK: - SystemFullScreenDetector

    func testFullScreenBoundsDistinguishesFullScreenFromMaximizedWindow() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = CGRect(x: 0, y: 70, width: 1512, height: 874)

        // Fullscreen window occupies the entire screen including menu bar & Dock.
        XCTAssertTrue(
            SystemFullScreenDetector.isFullScreenWindowBounds(
                screenFrame,
                screenFrame: screenFrame,
                visibleFrame: visibleFrame
            )
        )

        // Maximized desktop window stays inside visibleFrame.
        XCTAssertFalse(
            SystemFullScreenDetector.isFullScreenWindowBounds(
                visibleFrame,
                screenFrame: screenFrame,
                visibleFrame: visibleFrame
            )
        )
    }

    // MARK: - UpdateCheckScheduler

    @MainActor
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        var lastCheck: Date?
        var enabled = true
        var available = true
        var checks: [Date] = []
        var waits: [(delay: TimeInterval, continuation: CheckedContinuation<Void, Never>)] = []

        func delay(_ seconds: TimeInterval) async {
            await withCheckedContinuation { waits.append((seconds, $0)) }
        }

        func fire(_ delay: TimeInterval, advancing clock: TimeInterval = 0) {
            guard let index = waits.firstIndex(where: { $0.delay == delay }) else {
                XCTFail("No await for \(delay), actual waits: \(waits.map(\.delay))")
                return
            }
            now = now.addingTimeInterval(clock)
            waits.remove(at: index).continuation.resume()
        }

        func clear() {
            for wait in waits { wait.continuation.resume() }
            waits.removeAll()
        }

        func scheduler(policy: UpdateReminderPolicy = .floatingToast(), isLogin: Bool = false) -> UpdateCheckScheduler {
            UpdateCheckScheduler(policy: policy,
                                 isAutomaticChecksEnabled: { self.enabled },
                                 canCheckNow: { self.available },
                                 lastCheckDate: { self.lastCheck },
                                 isLoginLaunch: { isLogin }, now: { self.now }, sleep: { await self.delay($0) },
                                 performBackgroundCheck: { self.checks.append(self.now) })
        }
    }

    @MainActor
    private func drainSchedulerTasks() async {
        for _ in 0..<8 { await Task.yield() }
    }

    func testStandardUpdaterPoliciesUseThirtyMinutesAndNoStartupThrottle() {
        for policy in [UpdateReminderPolicy(), .floatingToast(), .systemNotification()] {
            XCTAssertEqual(policy.scheduledCheckInterval, 1800)
            XCTAssertTrue(policy.checkOnLaunch)
            XCTAssertEqual(policy.launchCheckDelay, 0)
            XCTAssertEqual(policy.loginLaunchCheckDelay, 0)
            XCTAssertEqual(policy.launchCheckThrottleInterval, 0)
        }
        XCTAssertEqual(UpdateReminderPolicy(scheduledCheckInterval: 10).scheduledCheckInterval, 1800)
    }

    @MainActor
    func testLaunchIgnoresFreshDateFromPreviousProcessAndDoesNotDuplicateOnActivation() async {
        let clock = Clock()
        clock.lastCheck = clock.now.addingTimeInterval(-30)
        let scheduler = clock.scheduler()
        defer { scheduler.stop(); clock.clear() }
        scheduler.start()
        scheduler.start()
        scheduler.handleApplicationActivation()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        scheduler.handleApplicationActivation()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)

        // Startup and periodic both work even if the transport has not persisted
        // a new lastCheckDate. The local attempted timestamp guards duplicates.
        clock.fire(1800, advancing: 1800)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)
        XCTAssertEqual(clock.checks.last!.timeIntervalSince(clock.checks.first!), 1800)
    }

    @MainActor
    func testDelayedStartupRetainsExactHalfHourCadenceRatherThanMissingFirstTick() async {
        let clock = Clock()
        let scheduler = clock.scheduler(policy: UpdateReminderPolicy(loginLaunchCheckDelay: 4), isLogin: true)
        defer { scheduler.stop(); clock.clear() }
        scheduler.start()
        await drainSchedulerTasks()
        clock.fire(4, advancing: 4)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        clock.fire(1800, advancing: 1796)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        clock.fire(4, advancing: 4)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)
        XCTAssertEqual(clock.checks.last!.timeIntervalSince(clock.checks.first!), 1800)
    }

    @MainActor
    func testNativeLaunchCheckPreventsDuplicateAndBusyStartupCanRecover() async {
        let busy = Clock()
        busy.available = false
        busy.lastCheck = busy.now.addingTimeInterval(-1)
        let first = busy.scheduler()
        defer { first.stop(); busy.clear() }
        first.start()
        await drainSchedulerTasks()
        XCTAssertTrue(busy.checks.isEmpty)
        busy.available = true
        busy.fire(1, advancing: 1)
        await drainSchedulerTasks()
        XCTAssertEqual(busy.checks.count, 1)

        let native = Clock()
        native.available = false
        native.lastCheck = native.now.addingTimeInterval(-1)
        let second = native.scheduler()
        defer { second.stop(); native.clear() }
        second.start()
        await drainSchedulerTasks()
        native.lastCheck = native.now
        native.available = true
        native.fire(1, advancing: 1)
        await drainSchedulerTasks()
        XCTAssertTrue(native.checks.isEmpty)
    }

    @MainActor
    func testWakeActivationAndOptOutRespectDueDateAndInflight() async {
        let clock = Clock()
        let scheduler = clock.scheduler()
        defer { scheduler.stop(); clock.clear() }
        scheduler.start()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)

        clock.now = clock.now.addingTimeInterval(1799)
        scheduler.handleApplicationActivation()
        scheduler.handleSystemWake()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)

        clock.now = clock.now.addingTimeInterval(1)
        scheduler.handleSystemWake()
        scheduler.handleApplicationActivation()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        clock.fire(8)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)

        clock.now = clock.now.addingTimeInterval(1800)
        clock.available = false
        scheduler.handleApplicationActivation()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)
        clock.available = true
        clock.enabled = false
        scheduler.handleApplicationActivation()
        scheduler.handleSystemWake()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)
        clock.enabled = true
        scheduler.handleApplicationActivation()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 3)
    }

    @MainActor
    func testSlowNativeStartupStillChecksOnceOnReadinessWithRecentPreviousProcessDate() async {
        let clock = Clock()
        clock.available = false
        clock.lastCheck = clock.now.addingTimeInterval(-15)
        let scheduler = clock.scheduler()
        defer { scheduler.stop(); clock.clear() }
        scheduler.start()
        await drainSchedulerTasks()
        for delay: TimeInterval in [1, 2, 4, 8] {
            clock.fire(delay, advancing: delay)
            await drainSchedulerTasks()
        }
        XCTAssertTrue(clock.checks.isEmpty)
        clock.available = true
        scheduler.handleAvailabilityChange()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        scheduler.handleAvailabilityChange()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
    }

    @MainActor
    func testOverdueBusyCheckRunsWhenTransportBecomesAvailableAndFailuresStayThrottled() async {
        let clock = Clock()
        let scheduler = clock.scheduler()
        defer { scheduler.stop(); clock.clear() }
        scheduler.start()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        clock.available = false
        clock.fire(1800, advancing: 1800)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 1)
        clock.available = true
        scheduler.handleAvailabilityChange()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)
        // Treat this probe as a temporary transport failure: there is no new
        // persisted date, but repeated readiness signals must not hammer the feed.
        scheduler.handleAvailabilityChange()
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 2)
        clock.fire(1800, advancing: 1800)
        await drainSchedulerTasks()
        XCTAssertEqual(clock.checks.count, 3)
    }

    @MainActor
    func testOptOutSkipsStartupAndAutomaticChecks() async {
        let clock = Clock()
        clock.enabled = false
        let scheduler = clock.scheduler()
        defer { scheduler.stop(); clock.clear() }
        scheduler.start()
        await drainSchedulerTasks()
        clock.fire(1800, advancing: 1800)
        scheduler.handleApplicationActivation()
        scheduler.handleSystemWake()
        await drainSchedulerTasks()
        XCTAssertTrue(clock.checks.isEmpty)
    }
}
