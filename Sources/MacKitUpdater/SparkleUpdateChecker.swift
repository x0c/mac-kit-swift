import MacKitCore
import Sparkle

/// Sparkle 适配。没有公开更新源的应用不要依赖本单元，改用 `PersonalBuildUpdateChecker`。
@MainActor
public final class SparkleUpdateChecker: NSObject {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    public override init() {
        super.init()
        _ = controller
    }

    public var updater: SPUUpdater {
        controller.updater
    }

    public var isSessionInProgress: Bool {
        updater.sessionInProgress
    }

    @objc
    public func checkForUpdates(_ sender: Any?) {
        updater.checkForUpdates()
    }
}
