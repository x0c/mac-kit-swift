import AppKit
import Foundation
import MacKitCore
import Observation
import Sparkle

private final class WeakUpdaterDelegateBox: @unchecked Sendable {
    weak var value: (any SPUUpdaterDelegate)?

    init(_ value: (any SPUUpdaterDelegate)?) {
        self.value = value
    }
}

/// Internal forwarding delegate proxy so built-in mirror fallback, install lifecycle,
/// and silent automatic-download ready reminders stay active even when the host supplies
/// its own `SPUUpdaterDelegate`.
@MainActor
final class SparkleUpdaterDelegateProxy: NSObject, SPUUpdaterDelegate {
    private let externalDelegateBox: WeakUpdaterDelegateBox
    var onWillInstallUpdate: (@MainActor () -> Void)?
    var onAutomaticUpdateReadyToInstall: (@MainActor (SUAppcastItem) -> Void)?
    var mirror: SparkleMirrorCycle?
    private(set) var pendingSilentInstallItem: SUAppcastItem?

    private var externalDelegate: (any SPUUpdaterDelegate)? {
        externalDelegateBox.value
    }

    init(externalDelegate: (any SPUUpdaterDelegate)?) {
        self.externalDelegateBox = WeakUpdaterDelegateBox(externalDelegate)
        super.init()
    }

    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) {
            return true
        }
        return externalDelegateBox.value?.responds(to: aSelector) == true
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let external = externalDelegateBox.value, external.responds(to: aSelector) {
            return external
        }
        return super.forwardingTarget(for: aSelector)
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        if let external = externalDelegate,
           external.responds(to: #selector(SPUUpdaterDelegate.feedURLString(for:))) {
            return external.feedURLString?(for: updater)
        }
        return mirror?.feed
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        mirror?.didLoadAppcast()
        externalDelegate?.updater?(updater, didFinishLoading: appcast)
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        try mirror?.validate(updateItem)
        guard let external = externalDelegate else { return }
        let selector = #selector(SPUUpdaterDelegate.updater(_:shouldProceedWithUpdate:updateCheck:))
        guard external.responds(to: selector),
              let obj = external as? NSObject,
              let imp = obj.method(for: selector)
        else { return }
        // Avoid Swift 6.4.4 IRGen crash on optional-chaining an Obj-C NSError** protocol method.
        typealias ShouldProceedIMP = @convention(c) (
            AnyObject,
            Selector,
            SPUUpdater,
            SUAppcastItem,
            SPUUpdateCheck,
            AutoreleasingUnsafeMutablePointer<NSError?>?
        ) -> ObjCBool
        let call = unsafeBitCast(imp, to: ShouldProceedIMP.self)
        var outError: NSError?
        let proceed = call(obj, selector, updater, updateItem, updateCheck, &outError)
        if !proceed.boolValue {
            throw outError ?? NSError(
                domain: SUSparkleErrorDomain,
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "Update prevented by updater delegate."]
            )
        }
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        mirror?.failedDownload(item, error: error)
        externalDelegate?.updater?(updater, failedToDownloadUpdate: item, error: error)
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        handleAbort(error: error)
        externalDelegate?.updater?(updater, didAbortWithError: error)
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        let externalHandled: Bool
        if let external = externalDelegate,
           external.responds(to: #selector(SPUUpdaterDelegate.updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:))) {
            externalHandled = external.updater?(
                updater,
                willInstallUpdateOnQuit: item,
                immediateInstallationBlock: immediateInstallHandler
            ) == true
        } else {
            externalHandled = false
        }
        return handleWillInstallUpdateOnQuit(item, externalHandled: externalHandled)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        let readyItem = takePendingSilentInstallItem()
        externalDelegate?.updater?(updater, didFinishUpdateCycleFor: updateCheck, error: error)
        if error == nil, let readyItem {
            onAutomaticUpdateReadyToInstall?(readyItem)
            return
        }
        guard let mirror, let retry = mirror.finish(error: error), updateCheck != .updateInformation,
              updater.canCheckForUpdates, !updater.sessionInProgress else { return }
        if updateCheck == .updatesInBackground {
            guard updater.automaticallyChecksForUpdates, !updater.automaticallyDownloadsUpdates else { return }
            if case .download = retry { return }
        }
        mirror.retry(retry)
        if updateCheck == .updates {
            updater.checkForUpdates()
        } else {
            updater.checkForUpdatesInBackground()
        }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        onWillInstallUpdate?()
        externalDelegate?.updater?(updater, willInstallUpdate: item)
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        onWillInstallUpdate?()
        externalDelegate?.updaterWillRelaunchApplication?(updater)
    }

    // Internal pure state helpers so unit tests can verify proxy lifecycle without a live SPUUpdater.
    func handleWillInstallUpdateOnQuit(_ item: SUAppcastItem, externalHandled: Bool) -> Bool {
        if externalHandled {
            pendingSilentInstallItem = nil
            return true
        }
        pendingSilentInstallItem = item
        return false
    }

    func handleAbort(error: Error) {
        _ = error
        pendingSilentInstallItem = nil
    }

    func takePendingSilentInstallItem() -> SUAppcastItem? {
        defer { pendingSilentInstallItem = nil }
        return pendingSilentInstallItem
    }

    func completeUpdateCycleForTesting(updateCheck: SPUUpdateCheck, error: Error?) {
        let readyItem = takePendingSilentInstallItem()
        if error == nil, let readyItem {
            onAutomaticUpdateReadyToInstall?(readyItem)
        }
        _ = updateCheck
    }
}

/// Sparkle 适配。没有公开更新源的应用不要依赖本单元，改用 `PersonalBuildUpdateChecker`。
///
/// v0.8.0 起默认启用统一主动更新策略：
/// - 每次启动异步探测 + 30 分钟后台定检 + 唤醒/切回时仅在已到期才补检；
/// - 后台发现新版本时在应用合格主窗口内右下角显示更新卡片，同时维护可观察 `availability` 与 KVO 桥接设置属性；
/// - 用户点击「立即更新」后激活应用并拉起 Sparkle 标准详情与安装流。
@MainActor
@Observable
public final class SparkleUpdateChecker: NSObject {
    public let availability: UpdateAvailabilityState
    @ObservationIgnored public let gentleReminder: GentleUpdateReminderCoordinator?

    public private(set) var canCheckForUpdates = false
    public private(set) var automaticallyChecksForUpdates = true
    public private(set) var automaticallyDownloadsUpdates = false
    public private(set) var allowsAutomaticUpdates = true

    /// Optional install/relaunch cleanup hook used when no custom `updaterDelegate` is supplied.
    @ObservationIgnored
    public var onWillInstallUpdate: (@MainActor () -> Void)? {
        get { installDelegate?.onWillInstallUpdate }
        set { installDelegate?.onWillInstallUpdate = newValue }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private let installDelegate: SparkleUpdaterDelegateProxy?
    @ObservationIgnored private var scheduler: UpdateCheckScheduler?
    @ObservationIgnored private var kvoObservations: [NSKeyValueObservation] = []

    /// Primary initializer using the unified `UpdateReminderPolicy` (default: bottom-right in-window prompt + async checks).
    public init(
        startingUpdater: Bool = true,
        updaterDelegate: (any SPUUpdaterDelegate)? = nil,
        userDriverDelegate: (any SPUStandardUserDriverDelegate)? = nil,
        requiresFeedConfiguration: Bool = false,
        reminderPolicy: UpdateReminderPolicy? = .floatingToast(),
        availability: UpdateAvailabilityState = UpdateAvailabilityState(),
        onWillInstallUpdate: (@MainActor () -> Void)? = nil
    ) {
        self.availability = availability
        if requiresFeedConfiguration, !Self.hasUsableSparkleConfiguration() {
            self.gentleReminder = nil
            self.controller = nil
            self.installDelegate = nil
            super.init()
            return
        }

        let coordinator: GentleUpdateReminderCoordinator?
        let resolvedUserDriverDelegate: (any SPUStandardUserDriverDelegate)?
        if let userDriverDelegate {
            coordinator = nil
            resolvedUserDriverDelegate = userDriverDelegate
        } else if let reminderPolicy {
            let reminder = GentleUpdateReminderCoordinator(
                policy: reminderPolicy,
                availability: availability
            )
            coordinator = reminder
            resolvedUserDriverDelegate = reminder
        } else {
            coordinator = nil
            resolvedUserDriverDelegate = nil
        }

        let proxy = SparkleUpdaterDelegateProxy(externalDelegate: updaterDelegate)
        proxy.onWillInstallUpdate = onWillInstallUpdate
        let externalProvidesFeedURL = updaterDelegate?.responds(
            to: #selector(SPUUpdaterDelegate.feedURLString(for:))
        ) == true
        if !externalProvidesFeedURL,
           let configuration = SparkleMirrorConfiguration(
               info: Bundle.main.infoDictionary ?? [:],
               bundleIdentifier: Bundle.main.bundleIdentifier
           ) {
            proxy.mirror = SparkleMirrorCycle(configuration: configuration)
        }

        self.gentleReminder = coordinator
        self.installDelegate = proxy
        self.controller = SPUStandardUpdaterController(
            startingUpdater: startingUpdater,
            updaterDelegate: proxy,
            userDriverDelegate: resolvedUserDriverDelegate
        )
        super.init()

        configureAfterInit(
            coordinator: coordinator,
            reminderPolicy: reminderPolicy,
            startingUpdater: startingUpdater
        )
    }

    /// Legacy initializer kept source-compatible for existing `MacKitUpdater` consumers.
    /// Automatically upgrades both `.menuBarOnly` and `.dockWithMenuBar` to the floating toast + async check policy.
    public convenience init(
        startingUpdater: Bool = true,
        updaterDelegate: (any SPUUpdaterDelegate)? = nil,
        userDriverDelegate: (any SPUStandardUserDriverDelegate)? = nil,
        requiresFeedConfiguration: Bool = false,
        gentleReminderMode: GentleUpdatePresentationMode?,
        availability: UpdateAvailabilityState = UpdateAvailabilityState()
    ) {
        let mappedPolicy: UpdateReminderPolicy? = gentleReminderMode != nil ? .floatingToast() : nil
        self.init(
            startingUpdater: startingUpdater,
            updaterDelegate: updaterDelegate,
            userDriverDelegate: userDriverDelegate,
            requiresFeedConfiguration: requiresFeedConfiguration,
            reminderPolicy: mappedPolicy,
            availability: availability
        )
    }

    private func configureAfterInit(
        coordinator: GentleUpdateReminderCoordinator?,
        reminderPolicy: UpdateReminderPolicy?,
        startingUpdater: Bool
    ) {
        coordinator?.onActivateUpdate = { [weak self] in
            self?.activateAndCheckForUpdates()
        }
        if let coordinator {
            installDelegate?.onAutomaticUpdateReadyToInstall = { [weak coordinator] item in
                coordinator?.handleAutomaticUpdateReadyToInstall(item)
            }
        } else {
            installDelegate?.onAutomaticUpdateReadyToInstall = nil
        }

        guard let controller else { return }

        installKVOObservations(on: controller.updater)
        refreshObservedProperties()

        if startingUpdater, let reminderPolicy, Self.isBundledApp {
            let createdScheduler = UpdateCheckScheduler(
                policy: reminderPolicy,
                isAutomaticChecksEnabled: { [weak self] in
                    self?.controller?.updater.automaticallyChecksForUpdates ?? false
                },
                canCheckNow: { [weak self] in
                    guard let updater = self?.controller?.updater else { return false }
                    return updater.canCheckForUpdates && !updater.sessionInProgress
                },
                lastCheckDate: { [weak self] in
                    self?.controller?.updater.lastUpdateCheckDate
                },
                performBackgroundCheck: { [weak self] in
                    self?.controller?.updater.checkForUpdatesInBackground()
                }
            )
            self.scheduler = createdScheduler
            createdScheduler.start()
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

    /// 当前是否有真实更新安装/交互会话进行中；仅处于后台温和提醒待点态时返回 false，避免误放行菜单栏退出守卫。
    public var isSessionInProgress: Bool {
        guard let controller else { return false }
        if gentleReminder?.isAwaitingUserAttention == true {
            return false
        }
        return controller.updater.sessionInProgress
    }

    @objc
    public func checkForUpdates(_ sender: Any?) {
        guard let controller else { return }
        if gentleReminder?.isAwaitingUserAttention == true {
            activateAndCheckForUpdates()
            return
        }
        controller.updater.checkForUpdates()
    }

    public func checkForUpdatesInBackground() {
        controller?.updater.checkForUpdatesInBackground()
    }

    public func setAutomaticChecks(_ enabled: Bool) {
        guard let controller else { return }
        controller.updater.automaticallyChecksForUpdates = enabled
        refreshObservedProperties()
    }

    public func setAutomaticDownloads(_ enabled: Bool) {
        guard let controller else { return }
        controller.updater.automaticallyDownloadsUpdates = enabled
        refreshObservedProperties()
    }

    private func activateAndCheckForUpdates() {
        guard let controller else { return }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        controller.updater.checkForUpdates()
    }

    private func installKVOObservations(on updater: SPUUpdater) {
        let keyPaths: [KeyPath<SPUUpdater, Bool>] = [
            \.canCheckForUpdates,
            \.automaticallyChecksForUpdates,
            \.automaticallyDownloadsUpdates,
            \.allowsAutomaticUpdates
        ]
        for keyPath in keyPaths {
            kvoObservations.append(
                updater.observe(keyPath, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor [weak self] in
                        self?.refreshObservedProperties()
                    }
                }
            )
        }
    }

    private func refreshObservedProperties() {
        guard let updater = controller?.updater else { return }
        let becameEligible = (!canCheckForUpdates && updater.canCheckForUpdates)
            || (!automaticallyChecksForUpdates && updater.automaticallyChecksForUpdates)
        if canCheckForUpdates != updater.canCheckForUpdates {
            canCheckForUpdates = updater.canCheckForUpdates
        }
        if automaticallyChecksForUpdates != updater.automaticallyChecksForUpdates {
            automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        }
        if automaticallyDownloadsUpdates != updater.automaticallyDownloadsUpdates {
            automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        }
        if allowsAutomaticUpdates != updater.allowsAutomaticUpdates {
            allowsAutomaticUpdates = updater.allowsAutomaticUpdates
        }
        if becameEligible {
            scheduler?.handleAvailabilityChange()
        }
    }

    private static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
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
