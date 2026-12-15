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
    func testSchedulerLaunchDelayThrottleAndWakeChecks() async {
        @MainActor
        final class TestState {
            var now = Date(timeIntervalSince1970: 1_700_000_000)
            var lastCheck: Date?
            var autoChecksEnabled = true
            var canCheck = true
            var checkCount = 0
            var recordedDelays: [TimeInterval] = []

            init() {
                self.lastCheck = now.addingTimeInterval(-300) // 5 minutes ago (< 10 min throttle)
            }
        }

        let state = TestState()
        let policy = UpdateReminderPolicy(
            presentation: .floatingToast,
            checkOnLaunch: true,
            launchCheckDelay: 4,
            loginLaunchCheckDelay: 45,
            launchCheckThrottleInterval: 600,
            scheduledCheckInterval: 4 * 3600,
            checkOnWake: true,
            wakeCheckDelay: 8
        )

        let scheduler = UpdateCheckScheduler(
            policy: policy,
            isAutomaticChecksEnabled: { state.autoChecksEnabled },
            canCheckNow: { state.canCheck },
            lastCheckDate: { state.lastCheck },
            isLoginLaunch: { false },
            now: { state.now },
            sleep: { seconds in
                state.recordedDelays.append(seconds)
                if seconds >= 3600 {
                    // Park the periodic loop so it does not spin in tests.
                    try? await Task.sleep(for: .seconds(3600))
                }
            },
            performBackgroundCheck: {
                state.checkCount += 1
                state.lastCheck = state.now
            }
        )

        scheduler.start()
        await Task.yield()
        await Task.yield()

        // Launch ran after 4s delay, but 5-min-old lastCheck was within 10-min throttle -> skipped.
        XCTAssertTrue(state.recordedDelays.contains(4))
        XCTAssertEqual(state.checkCount, 0)

        // Advance past 4 hours and simulate system wake -> triggers check after 8s delay.
        state.now = state.now.addingTimeInterval(4 * 3600 + 10)
        scheduler.handleSystemWake()
        await Task.yield()
        await Task.yield()

        XCTAssertTrue(state.recordedDelays.contains(8))
        XCTAssertEqual(state.checkCount, 1)

        // Second wake immediately after -> skipped because lastCheck just updated.
        scheduler.handleSystemWake()
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(state.checkCount, 1)

        // When automatic checks are disabled, overdue check is skipped.
        state.autoChecksEnabled = false
        state.now = state.now.addingTimeInterval(5 * 3600)
        XCTAssertFalse(scheduler.triggerBackgroundCheckIfDue(minimumElapsed: policy.scheduledCheckInterval))
        XCTAssertEqual(state.checkCount, 1)

        // Re-enable automatic checks but session busy (`canCheck = false`) -> skipped.
        state.autoChecksEnabled = true
        state.canCheck = false
        XCTAssertFalse(scheduler.triggerBackgroundCheckIfDue(minimumElapsed: policy.scheduledCheckInterval))
        XCTAssertEqual(state.checkCount, 1)

        scheduler.stop()
    }

    @MainActor
    func testSchedulerUsesLongerDelayForLoginLaunch() async {
        @MainActor
        final class TestState {
            var recordedDelays: [TimeInterval] = []
            var checkCount = 0
        }

        let state = TestState()
        let policy = UpdateReminderPolicy(
            presentation: .floatingToast,
            checkOnLaunch: true,
            launchCheckDelay: 4,
            loginLaunchCheckDelay: 45,
            launchCheckThrottleInterval: 600,
            scheduledCheckInterval: 4 * 3600,
            checkOnWake: false
        )

        let scheduler = UpdateCheckScheduler(
            policy: policy,
            isAutomaticChecksEnabled: { true },
            canCheckNow: { true },
            lastCheckDate: { nil },
            isLoginLaunch: { true },
            sleep: { seconds in
                state.recordedDelays.append(seconds)
                if seconds >= 3600 {
                    try? await Task.sleep(for: .seconds(3600))
                }
            },
            performBackgroundCheck: { state.checkCount += 1 }
        )

        scheduler.start()
        await Task.yield()
        await Task.yield()

        XCTAssertTrue(state.recordedDelays.contains(45))
        XCTAssertEqual(state.checkCount, 1)
        scheduler.stop()
    }
}
