import Foundation

/// An invalid configuration for an action gate.
public enum ActionGateConfigurationError: Error, Equatable, Sendable {
    case negativeRepeatInterval
}

/// The known outcome of a claimed action.
public enum ActionOutcome: Sendable {
    /// The action has settled successfully or was durably accepted.
    case succeeded
    /// The action failed without a side effect and may be retried.
    case failed
    /// The action was cancelled without a side effect and may be retried.
    case cancelled
}

/// Prevents accidental repeated activation of the same user intent.
///
/// One gate can protect independent actions by giving each intent its own key.
/// Use the same key for all activation routes of an intent, and a new key for
/// a new draft or other distinct intent. Do not use message contents as keys.
/// Claim synchronously, before creating a task; finish only once the result is
/// known. The gate does not send, retry, cancel, or schedule work itself.
///
/// This is UI-side protection, not an exactly-once delivery guarantee. If a
/// remote outcome is uncertain, keep its delivery/retry policy in the caller.
@MainActor
public final class ActionGate<Key: Hashable> {
    /// An opaque claim for a single accepted activation.
    public struct Claim {
        fileprivate let key: Key
        fileprivate let id: UUID
    }

    private struct Entry {
        let id: UUID
        let acceptedAt: ContinuousClock.Instant
        var inFlight: Bool
    }

    /// The default minimum interval between repeated activations: 400 ms.
    public static var defaultRepeatInterval: Duration { .milliseconds(400) }

    private let repeatInterval: Duration
    private let now: @MainActor () -> ContinuousClock.Instant
    private var entries: [Key: Entry] = [:]

    /// Creates a gate with the default 400 ms repeat interval.
    public convenience init() {
        let clock = ContinuousClock()
        self.init(validatedInterval: Self.defaultRepeatInterval, now: { clock.now })
    }

    /// Creates a gate with a configurable repeat interval.
    ///
    /// A zero interval disables the time window but retains in-flight exclusion.
    /// - Throws: `ActionGateConfigurationError.negativeRepeatInterval` for a
    ///   negative interval.
    public convenience init(repeatInterval: Duration) throws {
        guard repeatInterval >= .zero else {
            throw ActionGateConfigurationError.negativeRepeatInterval
        }
        let clock = ContinuousClock()
        self.init(validatedInterval: repeatInterval, now: { clock.now })
    }

    // Internal clock injection makes boundary and race tests deterministic.
    convenience init(
        repeatInterval: Duration,
        now: @escaping @MainActor () -> ContinuousClock.Instant
    ) throws {
        guard repeatInterval >= .zero else {
            throw ActionGateConfigurationError.negativeRepeatInterval
        }
        self.init(validatedInterval: repeatInterval, now: now)
    }

    private init(
        validatedInterval: Duration,
        now: @escaping @MainActor () -> ContinuousClock.Instant
    ) {
        self.repeatInterval = validatedInterval
        self.now = now
    }

    /// Immediately claims an intent, or returns nil for a repeated activation.
    ///
    /// A claim remains in flight until finished or reset, even if the interval
    /// has elapsed. Rejected activations never extend the repeat interval.
    public func begin(_ key: Key) -> Claim? {
        let instant = now()
        discardExpiredEntries(at: instant)
        guard entries[key] == nil else { return nil }
        let claim = Claim(key: key, id: UUID())
        entries[key] = Entry(id: claim.id, acceptedAt: instant, inFlight: true)
        return claim
    }

    /// Completes a claim. A stale or already-finished claim has no effect.
    ///
    /// Successful actions remain guarded until the interval measured from
    /// acceptance expires. A confirmed no-effect failure or cancellation can be
    /// retried immediately. Do not mark an uncertain remote outcome as failed.
    public func finish(_ claim: Claim, outcome: ActionOutcome) {
        guard var entry = entries[claim.key], entry.id == claim.id, entry.inFlight else {
            return
        }
        switch outcome {
        case .succeeded:
            entry.inFlight = false
            if now() >= entry.acceptedAt.advanced(by: repeatInterval) {
                entries.removeValue(forKey: claim.key)
            } else {
                entries[claim.key] = entry
            }
        case .failed, .cancelled:
            entries.removeValue(forKey: claim.key)
        }
    }

    /// Forgets one intent without cancelling its underlying work.
    ///
    /// Use only when the caller is retiring that intent; old claims cannot
    /// complete or release a later claim for the same key.
    public func reset(_ key: Key) {
        entries.removeValue(forKey: key)
    }

    /// Forgets all intents without cancelling their underlying work.
    public func resetAll() {
        entries.removeAll()
    }

    /// Runs a synchronous action immediately if its intent can be claimed.
    ///
    /// Thrown errors are propagated and release the claim; use this overload
    /// only when a thrown error guarantees no side effect. For asynchronous
    /// or uncertain-outcome work, call `begin` before starting the work and
    /// finish only after its outcome is known.
    @discardableResult
    public func perform(_ key: Key, _ action: () throws -> Void) rethrows -> Bool {
        guard let claim = begin(key) else { return false }
        do {
            try action()
            finish(claim, outcome: .succeeded)
            return true
        } catch {
            finish(claim, outcome: .failed)
            throw error
        }
    }

    private func discardExpiredEntries(at instant: ContinuousClock.Instant) {
        entries = entries.filter { _, entry in
            entry.inFlight || instant < entry.acceptedAt.advanced(by: repeatInterval)
        }
    }
}
