import Foundation
import MacKitCore
import Sparkle

/// Sparkle 适配。没有公开更新源的应用不要依赖本单元，改用 `PersonalBuildUpdateChecker`。
///
/// 默认无参初始化与历史行为一致：立即 `startingUpdater`，两委托为 nil。
/// 菜单栏与混合应用可通过 `gentleReminderMode` 启用温和更新提醒（系统通知 + 可观察版本状态）；
/// 缺 feed+key 时不要启动的产品打开 `requiresFeedConfiguration`。
@MainActor
public final class SparkleUpdateChecker: NSObject {
    public let availability: UpdateAvailabilityState
    public let gentleReminder: GentleUpdateReminderCoordinator?
    private let controller: SPUStandardUpdaterController?

    /// - Parameters:
    ///   - startingUpdater: 是否在创建控制器时立即启动 Sparkle（默认 true）。
    ///   - updaterDelegate: 可选 `SPUUpdaterDelegate`（如安装前收尾）；库不实现具体收尾。
    ///   - userDriverDelegate: 可选自定义 `SPUStandardUserDriverDelegate`；传入后会覆盖 `gentleReminderMode`。
    ///   - requiresFeedConfiguration: 为 true 时仅当 Info.plist 同时具备非空 `SUFeedURL` 与 `SUPublicEDKey` 才创建控制器，否则 `controller` 为 nil，避免启动失败弹窗。
    ///   - gentleReminderMode: 当未提供自定义 `userDriverDelegate` 时，启用内置温和更新提醒协调器（系统通知 + `availability`）。
    ///   - availability: 外部传入的可观察版本状态容器，默认新建独立实例。
    public init(
        startingUpdater: Bool = true,
        updaterDelegate: (any SPUUpdaterDelegate)? = nil,
        userDriverDelegate: (any SPUStandardUserDriverDelegate)? = nil,
        requiresFeedConfiguration: Bool = false,
        gentleReminderMode: GentleUpdatePresentationMode? = nil,
        availability: UpdateAvailabilityState = UpdateAvailabilityState()
    ) {
        self.availability = availability
        if requiresFeedConfiguration, !Self.hasUsableSparkleConfiguration() {
            self.gentleReminder = nil
            self.controller = nil
            super.init()
            return
        }

        let coordinator: GentleUpdateReminderCoordinator?
        let resolvedUserDriverDelegate: (any SPUStandardUserDriverDelegate)?
        if let userDriverDelegate {
            coordinator = nil
            resolvedUserDriverDelegate = userDriverDelegate
        } else if let gentleReminderMode {
            let reminder = GentleUpdateReminderCoordinator(
                mode: gentleReminderMode,
                availability: availability
            )
            coordinator = reminder
            resolvedUserDriverDelegate = reminder
        } else {
            coordinator = nil
            resolvedUserDriverDelegate = nil
        }

        self.gentleReminder = coordinator
        self.controller = SPUStandardUpdaterController(
            startingUpdater: startingUpdater,
            updaterDelegate: updaterDelegate,
            userDriverDelegate: resolvedUserDriverDelegate
        )
        super.init()

        coordinator?.onActivateUpdate = { [weak self] in
            self?.checkForUpdates(nil)
        }
    }

    public var availableVersion: String? {
        availability.availableVersion
    }

    public var onAvailableVersionChange: (@MainActor (String?) -> Void)? {
        get { gentleReminder?.onAvailableVersionChange }
        set { gentleReminder?.onAvailableVersionChange = newValue }
    }

    /// 是否已创建并持有 Sparkle 控制器（门控未通过时为 false）。
    public var isUpdaterAvailable: Bool {
        controller != nil
    }

    /// Sparkle 更新器。门控未通过时 precondition 失败；产品应先查 `isUpdaterAvailable`。
    public var updater: SPUUpdater {
        guard let controller else {
            preconditionFailure(
                "Sparkle 未启动：缺少可用 SUFeedURL/SUPublicEDKey，或 requiresFeedConfiguration 为 true 且配置不全。请先查 isUpdaterAvailable / hasUsableSparkleConfiguration。"
            )
        }
        return controller.updater
    }

    /// 当前是否有更新安装会话进行中；无控制器时视为 false。
    public var isSessionInProgress: Bool {
        controller?.updater.sessionInProgress ?? false
    }

    @objc
    public func checkForUpdates(_ sender: Any?) {
        controller?.updater.checkForUpdates()
    }

    /// 判定 Bundle 的 Info.plist 是否同时具备非空的 `SUFeedURL` 与 `SUPublicEDKey`。
    /// 缺配置时的用户文案 / NSAlert 由产品自行展示。
    nonisolated public static func hasUsableSparkleConfiguration(in bundle: Bundle = .main) -> Bool {
        hasUsableSparkleConfiguration(
            feedURL: bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            publicEDKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        )
    }

    /// 纯字符串门控，便于单测与产品侧预检；空白视为未配置。
    nonisolated public static func hasUsableSparkleConfiguration(
        feedURL: String?,
        publicEDKey: String?
    ) -> Bool {
        let feed = feedURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = publicEDKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !feed.isEmpty && !key.isEmpty
    }
}
