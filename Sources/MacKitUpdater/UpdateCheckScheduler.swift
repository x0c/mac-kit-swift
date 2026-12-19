import AppKit
import Foundation
import MacKitLifecycle

/// Coordinates asynchronous update checks on launch, after system wake or activation, and when the configured interval elapses.
/// Never writes `UserDefaults` or mutates Sparkle's persisted preferences.
@MainActor
public final class UpdateCheckScheduler {
    public typealias SleepClosure = @MainActor (TimeInterval) async -> Void

    private let policy: UpdateReminderPolicy
    private let isAutomaticChecksEnabled: @MainActor () -> Bool
    private let canCheckNow: @MainActor () -> Bool
    private let lastCheckDate: @MainActor () -> Date?
    private let isLoginLaunch: @MainActor () -> Bool
    private let now: @MainActor () -> Date
    private let sleep: SleepClosure
    private let performBackgroundCheck: @MainActor () -> Void

    private var launchTask: Task<Void, Never>?
    private var periodicTask: Task<Void, Never>?
    private var catchUpTask: Task<Void, Never>?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activationObserver: NSObjectProtocol?
    private var started = false
    private var launchCheckPending = false
    private var launchCheckCompleted = false
    private var previousProcessCheckDate: Date?
    private var lastAttempt: Date?

    public init(
        policy: UpdateReminderPolicy,
        isAutomaticChecksEnabled: @escaping @MainActor () -> Bool,
        canCheckNow: @escaping @MainActor () -> Bool,
        lastCheckDate: @escaping @MainActor () -> Date?,
        isLoginLaunch: @escaping @MainActor () -> Bool = { LoginLaunchDetector.isLaunchedAsLoginItem },
        now: @escaping @MainActor () -> Date = Date.init,
        sleep: @escaping SleepClosure = UpdateCheckScheduler.defaultSleep,
        performBackgroundCheck: @escaping @MainActor () -> Void
    ) {
        self.policy = policy
        self.isAutomaticChecksEnabled = isAutomaticChecksEnabled
        self.canCheckNow = canCheckNow
        self.lastCheckDate = lastCheckDate
        self.isLoginLaunch = isLoginLaunch
        self.now = now
        self.sleep = sleep
        self.performBackgroundCheck = performBackgroundCheck
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    public func start() {
        guard !started else { return }
        started = true

        if policy.checkOnLaunch && !launchCheckCompleted {
            launchCheckPending = true
            previousProcessCheckDate = lastCheckDate()
            let delay = isLoginLaunch() ? policy.loginLaunchCheckDelay : policy.launchCheckDelay
            launchTask = Task { [weak self] in
                await self?.runLaunchCheck(delay: delay)
            }
        }

        if policy.checkOnWake {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemWake()
                }
            }
        }

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleApplicationActivation() }
        }

        let interval = policy.scheduledCheckInterval
        periodicTask = Task { [weak self, sleep] in
            var delay = interval
            while !Task.isCancelled {
                await sleep(delay)
                guard !Task.isCancelled, let scheduler = self, scheduler.started else { break }
                delay = scheduler.probeAndDelayUntilNextCheck()
            }
        }
    }

    public func stop() {
        started = false
        launchTask?.cancel()
        launchTask = nil
        periodicTask?.cancel()
        periodicTask = nil
        catchUpTask?.cancel()
        catchUpTask = nil
        launchCheckPending = false
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    /// Exposed internally for deterministic wake-handling tests.
    func handleSystemWake() {
        guard policy.checkOnWake else { return }
        scheduleCatchUp(after: policy.wakeCheckDelay)
    }

    func handleApplicationActivation() {
        scheduleCatchUp(after: 0)
    }

    /// If a due check was blocked by a native update session, recover when
    /// Sparkle becomes idle instead of waiting for the next periodic probe.
    func handleAvailabilityChange() {
        guard started, canCheckNow() else { return }
        if policy.checkOnLaunch, !launchCheckPending, !launchCheckCompleted,
           finishLaunchCheckIfPossible() {
            return
        }
        scheduleCatchUp(after: 0)
    }

    private func scheduleCatchUp(after delay: TimeInterval) {
        let interval = policy.scheduledCheckInterval
        guard started, !launchCheckPending, catchUpTask == nil,
              isAutomaticChecksEnabled(), remainingTime(until: interval) <= 0 else { return }
        catchUpTask = Task { [weak self, sleep] in
            if delay > 0 { await sleep(delay) }
            guard !Task.isCancelled, let self, self.started else { return }
            self.catchUpTask = nil
            _ = self.triggerBackgroundCheckIfDue(minimumElapsed: interval)
        }
    }

    @discardableResult
    func triggerBackgroundCheckIfDue(minimumElapsed: TimeInterval) -> Bool {
        guard !launchCheckPending, isAutomaticChecksEnabled(), canCheckNow(),
              remainingTime(until: minimumElapsed) <= 0 else { return false }
        performCheck()
        return true
    }

    private func performCheck() {
        // Some transports do not update the date until completion. Deduplicate
        // activation/wake/periodic triggers even when that callback is delayed.
        lastAttempt = now()
        performBackgroundCheck()
    }

    private func remainingTime(until minimumElapsed: TimeInterval) -> TimeInterval {
        let current = now()
        // A system clock correction must not suppress checks until a future date.
        let latest = [lastCheckDate(), lastAttempt].compactMap { $0 }.filter { $0 <= current }.max()
        guard let latest else { return 0 }
        return max(0, minimumElapsed - current.timeIntervalSince(latest))
    }

    private func runLaunchCheck(delay: TimeInterval) async {
        defer { if !Task.isCancelled { launchCheckPending = false } }
        if delay > 0 { await sleep(delay) }
        for step in 0...4 {
            guard !Task.isCancelled, started else { return }
            if finishLaunchCheckIfPossible() { return }
            if step < 4 { await sleep(Double(1 << step)) }
        }
        // No long-running retry timer: wait for Sparkle's readiness observation
        // to finish the check when a slower native startup session clears.
    }

    private func finishLaunchCheckIfPossible() -> Bool {
        guard isAutomaticChecksEnabled() else {
            launchCheckCompleted = true
            return true
        }
        // A changed date or local request since starting the scheduler counts as
        // this launch's check, even if a native session is still finishing.
        if lastAttempt != nil || (lastCheckDate().map { $0 != previousProcessCheckDate } ?? false) {
            launchCheckCompleted = true
            return true
        }
        guard canCheckNow() else { return false }
        launchCheckCompleted = true
        performCheck()
        return true
    }

    private func probeAndDelayUntilNextCheck() -> TimeInterval {
        let interval = policy.scheduledCheckInterval
        if triggerBackgroundCheckIfDue(minimumElapsed: interval) { return interval }
        let remaining = remainingTime(until: interval)
        // An early timer wake should try again at the deadline, not wait a
        // second full interval. Disabled/busy/no-date cases don't spin.
        return remaining > 0 ? max(0.1, remaining) : interval
    }

    public static func defaultSleep(_ seconds: TimeInterval) async {
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }
}
