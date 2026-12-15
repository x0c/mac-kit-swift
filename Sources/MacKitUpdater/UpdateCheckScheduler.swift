import AppKit
import Foundation
import MacKitLifecycle

/// Coordinates asynchronous update checks on launch, after system wake, and when the configured interval elapses.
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
    private var wakeTask: Task<Void, Never>?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    private var started = false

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
    }

    public func start() {
        guard !started else { return }
        started = true

        if policy.checkOnLaunch {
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

        let probeInterval = min(policy.scheduledCheckInterval, 3600)
        periodicTask = Task { [weak self] in
            await self?.runPeriodicLoop(probeInterval: probeInterval)
        }
    }

    public func stop() {
        started = false
        launchTask?.cancel()
        launchTask = nil
        periodicTask?.cancel()
        periodicTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    /// Exposed internally for deterministic wake-handling tests.
    func handleSystemWake() {
        guard started, policy.checkOnWake else { return }
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            guard let self else { return }
            await self.sleep(self.policy.wakeCheckDelay)
            guard !Task.isCancelled, self.started else { return }
            self.triggerBackgroundCheckIfDue(minimumElapsed: self.policy.scheduledCheckInterval)
        }
    }

    @discardableResult
    func triggerBackgroundCheckIfDue(minimumElapsed: TimeInterval) -> Bool {
        guard isAutomaticChecksEnabled(), canCheckNow() else {
            return false
        }
        if let last = lastCheckDate() {
            let elapsed = now().timeIntervalSince(last)
            if elapsed < minimumElapsed {
                return false
            }
        }
        performBackgroundCheck()
        return true
    }

    private func runLaunchCheck(delay: TimeInterval) async {
        if delay > 0 {
            await sleep(delay)
        }
        guard !Task.isCancelled, started else { return }
        _ = triggerBackgroundCheckIfDue(minimumElapsed: policy.launchCheckThrottleInterval)
    }

    private func runPeriodicLoop(probeInterval: TimeInterval) async {
        while !Task.isCancelled && started {
            await sleep(probeInterval)
            guard !Task.isCancelled, started else { break }
            _ = triggerBackgroundCheckIfDue(minimumElapsed: policy.scheduledCheckInterval)
        }
    }

    public static func defaultSleep(_ seconds: TimeInterval) async {
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }
}
