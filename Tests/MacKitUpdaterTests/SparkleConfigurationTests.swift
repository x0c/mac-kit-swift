import XCTest
@testable import MacKitUpdater

/// 只测 feed/key 门控探测，不创建 Sparkle UI / 不启动更新器。
final class SparkleConfigurationTests: XCTestCase {
    func testBothPresentIsUsable() {
        XCTAssertTrue(
            SparkleUpdateChecker.hasUsableSparkleConfiguration(
                feedURL: "https://example.com/appcast.xml",
                publicEDKey: "abc123"
            )
        )
    }

    func testMissingFeedIsNotUsable() {
        XCTAssertFalse(
            SparkleUpdateChecker.hasUsableSparkleConfiguration(
                feedURL: nil,
                publicEDKey: "abc123"
            )
        )
        XCTAssertFalse(
            SparkleUpdateChecker.hasUsableSparkleConfiguration(
                feedURL: "   ",
                publicEDKey: "abc123"
            )
        )
    }

    func testMissingKeyIsNotUsable() {
        XCTAssertFalse(
            SparkleUpdateChecker.hasUsableSparkleConfiguration(
                feedURL: "https://example.com/appcast.xml",
                publicEDKey: nil
            )
        )
        XCTAssertFalse(
            SparkleUpdateChecker.hasUsableSparkleConfiguration(
                feedURL: "https://example.com/appcast.xml",
                publicEDKey: "\t"
            )
        )
    }

    func testBothMissingIsNotUsable() {
        XCTAssertFalse(
            SparkleUpdateChecker.hasUsableSparkleConfiguration(
                feedURL: nil,
                publicEDKey: nil
            )
        )
    }

    func testBundleInfoDictionaryProbe() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacKitUpdaterConfig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let info: [String: Any] = [
            "CFBundleIdentifier": "test.mackit.updater",
            "SUFeedURL": "https://example.com/appcast.xml",
            "SUPublicEDKey": "edKeyValue"
        ]
        let plistURL = dir.appendingPathComponent("Info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: plistURL)

        guard let bundle = Bundle(path: dir.path) else {
            XCTFail("无法从临时目录构造 Bundle")
            return
        }
        XCTAssertTrue(SparkleUpdateChecker.hasUsableSparkleConfiguration(in: bundle))
    }

    func testBundleWithoutKeysIsNotUsable() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacKitUpdaterEmpty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let info: [String: Any] = ["CFBundleIdentifier": "test.mackit.updater.empty"]
        let plistURL = dir.appendingPathComponent("Info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: plistURL)

        guard let bundle = Bundle(path: dir.path) else {
            XCTFail("无法从临时目录构造 Bundle")
            return
        }
        XCTAssertFalse(SparkleUpdateChecker.hasUsableSparkleConfiguration(in: bundle))
    }
}
