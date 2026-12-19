import Foundation
import Sparkle
import XCTest
@testable import MacKitUpdater

final class SparkleMirrorTests: XCTestCase {
    private var info: [String: Any] {
        [
            "SUFeedURL": "https://updates-primary.example.org/appcast.xml",
            "MacKitFallbackFeedURL": "https://backup.example.net/appcast.xml",
            "SUPublicEDKey": Data(repeating: 1, count: 32).base64EncodedString(),
            "SURequireSignedFeed": true,
            "SUVerifyUpdateBeforeExtraction": true,
            "SUSignedFeedFailureExpirationInterval": 0
        ]
    }

    func testOptInRequiresIndependentStrictSignedHTTPS() {
        XCTAssertNotNil(SparkleMirrorConfiguration(info: info, bundleIdentifier: "test.updater"))
        for key in info.keys {
            var missing = info
            missing.removeValue(forKey: key)
            XCTAssertNil(SparkleMirrorConfiguration(info: missing, bundleIdentifier: "test.updater"), key)
        }
        for mirror in ["http://backup.example.net/feed", "https://backup.local/feed",
                       "https://127.0.0.1/feed", "https://backup.example.net/feed?token=x",
                       "https://updates-primary.example.org/other.xml"] {
            var malformed = info
            malformed["MacKitFallbackFeedURL"] = mirror
            XCTAssertNil(SparkleMirrorConfiguration(info: malformed, bundleIdentifier: "test.updater"))
        }
    }

    private func unavailable(_ url: URL, status: Int) -> NSError {
        NSError(domain: SUSparkleErrorDomain, code: 2001, userInfo: [
            NSLocalizedDescriptionKey: "A network error occurred while downloading \(url.absoluteString). Status (\(status))"
        ])
    }

    func testTransportRecognizesPinnedHTTPFormatWithoutMatchingSecurityErrors() {
        let url = URL(string: "https://updates-primary.example.org/appcast.xml")!
        XCTAssertTrue(SparkleMirrorTransport.isUnavailable(unavailable(url, status: 404), requestedURL: url))
        XCTAssertTrue(SparkleMirrorTransport.isUnavailable(unavailable(url, status: 503), requestedURL: url))
        XCTAssertFalse(SparkleMirrorTransport.isUnavailable(unavailable(url, status: 403), requestedURL: url))
        XCTAssertFalse(SparkleMirrorTransport.isUnavailable(unavailable(url.appendingPathComponent("different"), status: 404), requestedURL: url))
        for code in [NSURLErrorServerCertificateUntrusted, NSURLErrorCancelled, NSURLErrorUserAuthenticationRequired] {
            let error = NSError(domain: NSURLErrorDomain, code: code)
            XCTAssertFalse(SparkleMirrorTransport.isUnavailable(error, requestedURL: url))
        }
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertTrue(SparkleMirrorTransport.isUnavailable(timeout, requestedURL: url))
        let tamper = NSError(domain: SUSparkleErrorDomain, code: 3001, userInfo: [NSUnderlyingErrorKey: timeout])
        XCTAssertFalse(SparkleMirrorTransport.isUnavailable(tamper, requestedURL: url))
    }

    @MainActor
    func testRetryOnceAndNeverOnNoUpdateOrDecline() {
        let configuration = SparkleMirrorConfiguration(info: info, bundleIdentifier: "test.updater")!
        let cycle = SparkleMirrorCycle(configuration: configuration)
        let failure = unavailable(configuration.primary, status: 404)
        XCTAssertNil(cycle.finish(error: nil))
        XCTAssertNil(cycle.finish(error: NSError(domain: SUSparkleErrorDomain, code: 1001)))
        cycle.didLoadAppcast()
        XCTAssertNil(cycle.finish(error: failure))
        let retry = cycle.finish(error: failure)
        XCTAssertNotNil(retry)
        cycle.retry(retry!)
        XCTAssertEqual(cycle.feed, configuration.mirror.absoluteString)
        XCTAssertNil(cycle.finish(error: unavailable(configuration.mirror, status: 503)))
        XCTAssertNil(cycle.feed)
    }
}
