import XCTest
@testable import MacKitTiming

/// A deterministic clock driven by the test.
///
/// `ContinuousClock.Instant` has no public initializer, so the fake starts from
/// a real instant and is moved forward explicitly. Tests never sleep, which
/// keeps boundary assertions exact and fast.
private final class ManualClock {
    private(set) var instant: ContinuousClock.Instant

    init() {
        instant = ContinuousClock().now
    }

    func advance(by duration: Duration) {
        instant = instant.advanced(by: duration)
    }
}

/// Distinct user intents that share one gate instance.
private enum Intent: Hashable {
    case save
    case delete
    case dismiss
}

/// A failure used to check that `perform` propagates thrown errors unchanged.
private enum SampleError: Error, Equatable {
    case boom
}

@MainActor
final class ActionGateTests: XCTestCase {
    private func makeGate(
        repeatInterval: Duration = .milliseconds(400)
    ) throws -> (gate: ActionGate<Intent>, clock: ManualClock) {
        let clock = ManualClock()
        let gate = try ActionGate<Intent>(repeatInterval: repeatInterval, now: { clock.instant })
        return (gate, clock)
    }

    private func assertConfigurationError(
        _ makeGate: () throws -> ActionGate<Intent>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try makeGate(), file: file, line: line) { error in
            guard let configurationError = error as? ActionGateConfigurationError else {
                return XCTFail(
                    "Expected ActionGateConfigurationError, got \(error)",
                    file: file,
                    line: line
                )
            }
            guard case .negativeRepeatInterval = configurationError else {
                return XCTFail(
                    "Expected .negativeRepeatInterval, got \(configurationError)",
                    file: file,
                    line: line
                )
            }
        }
    }

    // MARK: - In-flight exclusion

    func testBeginAcceptsTheFirstClaimAndRejectsConcurrentOnes() throws {
        let (gate, _) = try makeGate()

        let claim = try XCTUnwrap(gate.begin(.save))
        XCTAssertNil(gate.begin(.save), "A second claim while the first is active must be rejected.")
        XCTAssertNil(gate.begin(.save), "Repeated rejections must keep rejecting.")

        gate.finish(claim, outcome: .succeeded)
    }

    func testInFlightClaimStillBlocksAfterTheWindowElapses() throws {
        let (gate, clock) = try makeGate(repeatInterval: .milliseconds(100))
        _ = try XCTUnwrap(gate.begin(.save))

        clock.advance(by: .seconds(5))
        XCTAssertNil(gate.begin(.save), "In-flight exclusion outlives the repeat interval.")
    }

    // MARK: - Repeat window after success

    func testSuccessfulOutcomeBlocksRepeatsInsideTheWindowAndAllowsTheBoundary() throws {
        let (gate, clock) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        gate.finish(claim, outcome: .succeeded)

        clock.advance(by: .milliseconds(399))
        XCTAssertNil(gate.begin(.save), "A repeat inside the window must be rejected.")

        clock.advance(by: .milliseconds(1))
        XCTAssertNotNil(gate.begin(.save), "The window boundary itself must be allowed.")
    }

    func testWindowStartsAtAcceptanceNotAtCompletion() throws {
        let (gate, clock) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))

        clock.advance(by: .milliseconds(350))
        gate.finish(claim, outcome: .succeeded)

        clock.advance(by: .milliseconds(49))
        XCTAssertNil(gate.begin(.save), "The window is measured from the accepted activation.")

        clock.advance(by: .milliseconds(1))
        XCTAssertNotNil(gate.begin(.save), "The window ends 400 ms after acceptance.")
    }

    func testRejectedActivationsDoNotExtendTheWindow() throws {
        let (gate, clock) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        gate.finish(claim, outcome: .succeeded)

        clock.advance(by: .milliseconds(300))
        XCTAssertNil(gate.begin(.save))
        clock.advance(by: .milliseconds(99))
        XCTAssertNil(gate.begin(.save))

        clock.advance(by: .milliseconds(1))
        XCTAssertNotNil(gate.begin(.save), "Rejections must not restart or extend the window.")
    }

    func testRejectedPerformDoesNotExtendTheWindow() throws {
        let (gate, clock) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        gate.finish(claim, outcome: .succeeded)

        clock.advance(by: .milliseconds(350))
        XCTAssertFalse(gate.perform(.save) {})

        clock.advance(by: .milliseconds(50))
        XCTAssertTrue(gate.perform(.save) {}, "A rejected perform must not delay the next accepted one.")
    }

    // MARK: - Retryable outcomes

    func testFailedOutcomeAllowsAnImmediateRetry() throws {
        let (gate, _) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        gate.finish(claim, outcome: .failed)

        XCTAssertNotNil(gate.begin(.save), "A failure without a side effect may be retried immediately.")
    }

    func testCancelledOutcomeAllowsAnImmediateRetry() throws {
        let (gate, _) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        gate.finish(claim, outcome: .cancelled)

        XCTAssertNotNil(gate.begin(.save), "A cancellation without a side effect may be retried immediately.")
    }

    // MARK: - Key independence

    func testKeysAreGuardedIndependently() throws {
        let (gate, clock) = try makeGate()
        let saveClaim = try XCTUnwrap(gate.begin(.save))
        let deleteClaim = try XCTUnwrap(gate.begin(.delete))

        XCTAssertNil(gate.begin(.save))
        XCTAssertNil(gate.begin(.delete))
        XCTAssertNotNil(gate.begin(.dismiss), "An untouched key is always allowed.")

        gate.finish(deleteClaim, outcome: .succeeded)
        XCTAssertNil(gate.begin(.delete), "A finished key keeps its own window.")
        XCTAssertNil(gate.begin(.save), "The other key stays in flight.")

        clock.advance(by: .milliseconds(400))
        XCTAssertNotNil(gate.begin(.delete), "Each key keeps its own window start.")
        XCTAssertNil(gate.begin(.save), "Advancing time must not release an in-flight key.")

        gate.finish(saveClaim, outcome: .cancelled)
    }

    // MARK: - Zero and negative intervals

    func testZeroIntervalStillExcludesConcurrentClaims() throws {
        let (gate, _) = try makeGate(repeatInterval: .zero)
        let claim = try XCTUnwrap(gate.begin(.save))

        XCTAssertNil(gate.begin(.save), "A zero interval keeps in-flight exclusion.")

        gate.finish(claim, outcome: .succeeded)
        XCTAssertNotNil(gate.begin(.save), "A zero interval keeps no window after success.")
    }

    func testNegativeRepeatIntervalThrowsConfigurationError() {
        let clock = ManualClock()

        assertConfigurationError {
            try ActionGate<Intent>(repeatInterval: .milliseconds(-1))
        }
        assertConfigurationError {
            try ActionGate<Intent>(repeatInterval: .seconds(-3), now: { clock.instant })
        }
    }

    // MARK: - Reset

    func testResetAllowsAnImmediateRetry() throws {
        let (gate, _) = try makeGate()
        _ = try XCTUnwrap(gate.begin(.save))

        gate.reset(.save)
        XCTAssertNotNil(gate.begin(.save), "Reset forgets the intent together with its claim.")
    }

    func testResetAllForgetsEveryKey() throws {
        let (gate, _) = try makeGate()
        _ = try XCTUnwrap(gate.begin(.save))
        _ = try XCTUnwrap(gate.begin(.delete))

        gate.resetAll()
        XCTAssertNotNil(gate.begin(.save))
        XCTAssertNotNil(gate.begin(.delete))
    }

    func testFinishAfterResetStartsNoWindow() throws {
        let (gate, _) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        gate.reset(.save)

        gate.finish(claim, outcome: .succeeded)
        XCTAssertNotNil(gate.begin(.save), "A claim finished after reset must not start a window.")
    }

    func testStaleClaimCannotCompleteOrReleaseANewerClaim() throws {
        let (gate, _) = try makeGate()
        let staleClaim = try XCTUnwrap(gate.begin(.save))
        gate.reset(.save)
        let freshClaim = try XCTUnwrap(gate.begin(.save))

        gate.finish(staleClaim, outcome: .succeeded)
        XCTAssertNil(gate.begin(.save), "The stale claim's success must not release the newer claim.")

        gate.finish(freshClaim, outcome: .failed)
        XCTAssertNotNil(
            gate.begin(.save),
            "The stale claim's success must not start a window for the newer claim."
        )
    }

    // MARK: - Default configuration

    func testDefaultInitializerGuardsRepeatsToo() throws {
        let gate = ActionGate<Intent>()
        let claim = try XCTUnwrap(gate.begin(.save))

        XCTAssertNil(gate.begin(.save), "The default configuration excludes concurrent claims.")

        gate.finish(claim, outcome: .succeeded)
        XCTAssertNil(gate.begin(.save), "The default 400 ms window rejects an immediate repeat.")
    }

    // MARK: - perform

    func testPerformRunsTheActionOnceAndReportsAcceptance() throws {
        let (gate, _) = try makeGate()
        var executions = 0

        let accepted = gate.perform(.save) { executions += 1 }

        XCTAssertTrue(accepted)
        XCTAssertEqual(executions, 1)
        XCTAssertNil(gate.begin(.save), "A successful perform leaves the key in its repeat window.")
    }

    func testPerformIsRejectedWhileTheKeyIsActive() throws {
        let (gate, _) = try makeGate()
        let claim = try XCTUnwrap(gate.begin(.save))
        var executions = 0

        let accepted = gate.perform(.save) { executions += 1 }

        XCTAssertFalse(accepted)
        XCTAssertEqual(executions, 0, "A rejected perform must not run the action.")

        gate.finish(claim, outcome: .cancelled)
        XCTAssertTrue(gate.perform(.save) { executions += 1 })
        XCTAssertEqual(executions, 1)
    }

    func testPerformPropagatesErrorsAndReleasesTheKey() throws {
        let (gate, _) = try makeGate()
        var executions = 0

        XCTAssertThrowsError(
            try gate.perform(.save) {
                executions += 1
                throw SampleError.boom
            }
        ) { error in
            XCTAssertEqual(error as? SampleError, .boom, "The original error must propagate unchanged.")
        }

        XCTAssertEqual(executions, 1)
        XCTAssertTrue(
            gate.perform(.save) { executions += 1 },
            "A thrown error must release the key for an immediate retry."
        )
        XCTAssertEqual(executions, 2)
    }

    func testPerformInsidePerformIsRejected() throws {
        let (gate, _) = try makeGate()
        var nestedAcceptance: Bool?

        let accepted = gate.perform(.save) {
            nestedAcceptance = gate.perform(.save) {}
        }

        XCTAssertTrue(accepted)
        XCTAssertEqual(
            nestedAcceptance,
            false,
            "The key stays claimed while its action runs synchronously."
        )
    }
}
