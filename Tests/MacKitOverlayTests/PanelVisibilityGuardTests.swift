import XCTest
@testable import MacKitOverlay

@MainActor
final class PanelVisibilityGuardTests: XCTestCase {
    func testVisiblePanelDoesNotRetryOrFail() async {
        let visibilityGuard = PanelVisibilityGuard(delay: .milliseconds(5))
        var dismissCount = 0
        var retryCount = 0
        var failureCount = 0

        visibilityGuard.verify(
            isPresented: { true },
            dismiss: { dismissCount += 1 },
            retry: { retryCount += 1 },
            onFailure: { failureCount += 1 }
        )
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(dismissCount, 0)
        XCTAssertEqual(retryCount, 0)
        XCTAssertEqual(failureCount, 0)
    }

    func testMissingPanelRetriesOnceThenReportsFailure() async {
        let visibilityGuard = PanelVisibilityGuard(delay: .milliseconds(5))
        var dismissCount = 0
        var retryCount = 0
        var failureCount = 0

        func verify(retry: (() -> Void)? = nil) {
            visibilityGuard.verify(
                isPresented: { false },
                dismiss: { dismissCount += 1 },
                retry: retry,
                onFailure: { failureCount += 1 }
            )
        }
        verify(retry: {
            retryCount += 1
            verify()
        })
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(dismissCount, 2)
        XCTAssertEqual(retryCount, 1)
        XCTAssertEqual(failureCount, 1)
    }

    func testCancelPreventsDismissAndRetry() async {
        let visibilityGuard = PanelVisibilityGuard(delay: .milliseconds(30))
        var dismissCount = 0
        var retryCount = 0

        visibilityGuard.verify(
            isPresented: { false },
            dismiss: { dismissCount += 1 },
            retry: { retryCount += 1 }
        )
        visibilityGuard.cancel()
        try? await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(dismissCount, 0)
        XCTAssertEqual(retryCount, 0)
    }

    func testNewVerificationInvalidatesPreviousCheck() async {
        let visibilityGuard = PanelVisibilityGuard(delay: .milliseconds(20))
        var oldDismissCount = 0
        var newRetryCount = 0

        visibilityGuard.verify(
            isPresented: { false },
            dismiss: { oldDismissCount += 1 }
        )
        visibilityGuard.verify(
            isPresented: { true },
            dismiss: { oldDismissCount += 1 },
            retry: { newRetryCount += 1 }
        )
        try? await Task.sleep(for: .milliseconds(45))

        XCTAssertEqual(oldDismissCount, 0)
        XCTAssertEqual(newRetryCount, 0)
    }
}
