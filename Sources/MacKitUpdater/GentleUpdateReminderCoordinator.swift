import AppKit
import Foundation
import Observation
import Sparkle
@preconcurrency import UserNotifications

/// 跨菜单栏与设置界面的可观察更新版本状态。
///
/// 仅在版本号实际变化时写入，避免 SwiftUI `MenuBarExtra` 菜单合成循环。
@MainActor
@Observable
public final class UpdateAvailabilityState {
    public private(set) var availableVersion: String?

    public init(availableVersion: String? = nil) {
        self.availableVersion = availableVersion
    }

    public func setAvailableVersion(_ version: String?) {
        guard availableVersion != version else { return }
        availableVersion = version
    }
}

/// 兼容旧接入方的提醒呈现模式；自 v0.8.0 起两种模式均默认升级为主窗口内右下角更新提醒。
public enum GentleUpdatePresentationMode: Sendable, Equatable {
    /// 纯菜单栏应用（`LSUIElement = true`）
    case menuBarOnly
    /// 带 Dock 图标的应用
    case dockWithMenuBar
}

@MainActor
protocol UpdateNotificationDriver {
    func installDelegateIfNeeded(_ delegate: any UNUserNotificationCenterDelegate)
    func postUpdateNotification(identifier: String, title: String, body: String)
    func removeDeliveredNotification(identifier: String)
}

@MainActor
final class SystemUpdateNotificationDriver: UpdateNotificationDriver {
    private static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func installDelegateIfNeeded(_ delegate: any UNUserNotificationCenterDelegate) {
        guard Self.isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = delegate
        }
    }

    func postUpdateNotification(identifier: String, title: String, body: String) {
        guard Self.isBundledApp else { return }
        Self.enqueueNotification(identifier: identifier, title: title, body: body)
    }

    func removeDeliveredNotification(identifier: String) {
        guard Self.isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    nonisolated private static func enqueueNotification(
        identifier: String,
        title: String,
        body: String
    ) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                addRequest(identifier: identifier, title: title, body: body)
            case .notDetermined:
                // 仅在真正发现新版本时按需申请权限，避免冷启动或登录拉起时弹窗打扰。
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted {
                        addRequest(identifier: identifier, title: title, body: body)
                    }
                }
            default:
                break
            }
        }
    }

    nonisolated private static func addRequest(
        identifier: String,
        title: String,
        body: String
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// 统一的 Sparkle 温和更新提醒协调器。
///
/// 在后台定时检查发现新版本时：
/// 1. 写入 `UpdateAvailabilityState.availableVersion`，供菜单栏与设置页切换为「安装更新」入口；
/// 2. 默认在应用合格主窗口内右下角显示更新卡片（或按策略发系统通知），不抢焦点；
/// 3. 用户点击「立即更新」后唤起 Sparkle 标准详情与安装流；点击「稍后」/关闭则对同 build 冷却 24 小时但保留菜单/设置入口；
/// 4. 会话结束或用户已聚焦 Sparkle 窗口时自动清理浮窗与待更新状态。
@MainActor
public final class GentleUpdateReminderCoordinator: NSObject, @preconcurrency SPUStandardUserDriverDelegate, UNUserNotificationCenterDelegate {
    nonisolated public let notificationIdentifier: String
    public let availability: UpdateAvailabilityState
    public let policy: UpdateReminderPolicy
    public var onAvailableVersionChange: (@MainActor (String?) -> Void)?
    public var onActivateUpdate: (@MainActor () -> Void)?

    /// True while Sparkle's update session is only paused waiting for the user to respond to a gentle reminder.
    /// Used by `SparkleUpdateChecker.isSessionInProgress` so `TerminationGuard` does not mistakenly allow
    /// accidental quits before the user actually starts installing.
    public private(set) var isAwaitingUserAttention = false

    private let legacyMode: GentleUpdatePresentationMode?
    private let notificationDriver: any UpdateNotificationDriver
    private let promptPresenter: any UpdatePromptPresenting
    private let snoozeStore: UpdateSnoozeStore
    private let appDisplayName: String
    private let currentVersion: String?
    private let isAppActive: @MainActor () -> Bool
    private let now: @MainActor () -> Date
    private let isChinesePreferred: () -> Bool

    public convenience init(
        policy: UpdateReminderPolicy = .floatingToast(),
        availability: UpdateAvailabilityState = UpdateAvailabilityState(),
        notificationIdentifier: String? = nil,
        appDisplayName: String? = nil,
        currentVersion: String? = nil,
        snoozeStore: UpdateSnoozeStore = UpdateSnoozeStore()
    ) {
        let resolvedBundleID = Bundle.main.bundleIdentifier ?? "app.mackit.updater"
        let resolvedName = appDisplayName
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? ProcessInfo.processInfo.processName
        let resolvedCurrentVersion = currentVersion
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        self.init(
            policy: policy,
            legacyMode: nil,
            availability: availability,
            notificationIdentifier: notificationIdentifier ?? "\(resolvedBundleID).sparkle.gentle-update-reminder",
            appDisplayName: resolvedName,
            currentVersion: resolvedCurrentVersion,
            notificationDriver: SystemUpdateNotificationDriver(),
            promptPresenter: UpdatePromptPanelController(bundleIdentifier: resolvedBundleID),
            snoozeStore: snoozeStore,
            isAppActive: { NSApp.isActive },
            now: Date.init,
            isChinesePreferred: { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
        )
    }

    public convenience init(
        mode: GentleUpdatePresentationMode,
        availability: UpdateAvailabilityState = UpdateAvailabilityState(),
        notificationIdentifier: String? = nil,
        appDisplayName: String? = nil,
        presentation: UpdateReminderPresentation = .floatingToast
    ) {
        let resolvedBundleID = Bundle.main.bundleIdentifier ?? "app.mackit.updater"
        let resolvedName = appDisplayName
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? ProcessInfo.processInfo.processName
        let resolvedCurrentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let resolvedPolicy = UpdateReminderPolicy(presentation: presentation)
        self.init(
            policy: resolvedPolicy,
            legacyMode: mode,
            availability: availability,
            notificationIdentifier: notificationIdentifier ?? "\(resolvedBundleID).sparkle.gentle-update-reminder",
            appDisplayName: resolvedName,
            currentVersion: resolvedCurrentVersion,
            notificationDriver: SystemUpdateNotificationDriver(),
            promptPresenter: UpdatePromptPanelController(bundleIdentifier: resolvedBundleID),
            snoozeStore: UpdateSnoozeStore(),
            isAppActive: { NSApp.isActive },
            now: Date.init,
            isChinesePreferred: { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
        )
    }

    init(
        policy: UpdateReminderPolicy = .floatingToast(),
        legacyMode: GentleUpdatePresentationMode? = nil,
        availability: UpdateAvailabilityState = UpdateAvailabilityState(),
        notificationIdentifier: String,
        appDisplayName: String,
        currentVersion: String? = nil,
        notificationDriver: any UpdateNotificationDriver,
        promptPresenter: any UpdatePromptPresenting,
        snoozeStore: UpdateSnoozeStore = UpdateSnoozeStore(),
        isAppActive: @escaping @MainActor () -> Bool,
        now: @escaping @MainActor () -> Date = Date.init,
        isChinesePreferred: @escaping () -> Bool
    ) {
        self.policy = policy
        self.legacyMode = legacyMode
        self.availability = availability
        self.notificationIdentifier = notificationIdentifier
        self.appDisplayName = appDisplayName
        self.currentVersion = currentVersion
        self.notificationDriver = notificationDriver
        self.promptPresenter = promptPresenter
        self.snoozeStore = snoozeStore
        self.isAppActive = isAppActive
        self.now = now
        self.isChinesePreferred = isChinesePreferred
        super.init()
        if policy.presentation == .systemNotification {
            notificationDriver.installDelegateIfNeeded(self)
        }
    }

    public var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    public func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        switch policy.presentation {
        case .floatingToast, .silentStateOnly:
            // Background scheduled checks always use our calm bottom-right in-window prompt
            // (or silent state) instead of popping Sparkle's large dialog over the user's work.
            return false
        case .systemNotification:
            switch legacyMode ?? .menuBarOnly {
            case .menuBarOnly:
                return immediateFocus
            case .dockWithMenuBar:
                return true
            }
        }
    }

    public func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        let isDownloaded = state.stage == .downloaded || state.stage == .installing
        let summary = UpdatePromptSummaryExtractor.extract(from: update.itemDescription)
        processShowingUpdate(
            handleShowingUpdate,
            displayVersion: update.displayVersionString,
            buildVersion: update.versionString,
            summary: summary,
            userInitiated: state.userInitiated,
            isDownloadedReadyToInstall: isDownloaded
        )
    }

    public func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        isAwaitingUserAttention = false
        clearReminder()
    }

    public func standardUserDriverWillFinishUpdateSession() {
        isAwaitingUserAttention = false
        clearReminder()
    }

    /// Surfaces an automatically downloaded update that Sparkle prepared silently via
    /// `SPUAutomaticUpdateDriver` (which skips `SPUStandardUserDriverDelegate`).
    public func handleAutomaticUpdateReadyToInstall(_ update: SUAppcastItem) {
        let summary = UpdatePromptSummaryExtractor.extract(from: update.itemDescription)
        processAutomaticUpdateReadyToInstall(
            displayVersion: update.displayVersionString,
            buildVersion: update.versionString,
            summary: summary
        )
    }

    func processAutomaticUpdateReadyToInstall(
        displayVersion: String,
        buildVersion: String? = nil,
        summary: String? = nil
    ) {
        processShowingUpdate(
            false,
            displayVersion: displayVersion,
            buildVersion: buildVersion,
            summary: summary,
            userInitiated: false,
            isDownloadedReadyToInstall: true
        )
    }

    func processShowingUpdate(
        _ handleShowingUpdate: Bool,
        displayVersion: String,
        buildVersion: String? = nil,
        summary: String? = nil,
        userInitiated: Bool,
        isDownloadedReadyToInstall: Bool = false
    ) {
        let resolvedBuild = buildVersion?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? buildVersion!
            : displayVersion

        let shouldRemindGently: Bool
        switch policy.presentation {
        case .floatingToast, .silentStateOnly:
            shouldRemindGently = !handleShowingUpdate && !userInitiated
        case .systemNotification:
            switch legacyMode ?? .menuBarOnly {
            case .menuBarOnly:
                shouldRemindGently = !handleShowingUpdate
            case .dockWithMenuBar:
                shouldRemindGently = !userInitiated && !isAppActive()
            }
        }

        guard shouldRemindGently else {
            isAwaitingUserAttention = false
            clearReminder()
            return
        }

        isAwaitingUserAttention = true
        setAvailableVersion(displayVersion)

        switch policy.presentation {
        case .floatingToast:
            if snoozeStore.shouldSuppressPrompt(forBuildVersion: resolvedBuild, now: now()) {
                return
            }
            let info = UpdatePromptInfo(
                appDisplayName: appDisplayName,
                currentVersion: currentVersion,
                targetDisplayVersion: displayVersion,
                targetBuildVersion: resolvedBuild,
                summary: summary,
                isDownloadedReadyToInstall: isDownloadedReadyToInstall
            )
            promptPresenter.present(
                info,
                deferDuringFullScreen: policy.deferDuringFullScreen,
                onUpdate: { [weak self] in
                    self?.handleUserClickedUpdate()
                },
                onDismiss: { [weak self] in
                    self?.handleUserDismissedPrompt(buildVersion: resolvedBuild)
                }
            )
        case .systemNotification:
            let copy = notificationCopy(for: displayVersion)
            notificationDriver.postUpdateNotification(
                identifier: notificationIdentifier,
                title: copy.title,
                body: copy.body
            )
        case .silentStateOnly:
            break
        }
    }

    func clearReminder() {
        setAvailableVersion(nil)
        promptPresenter.dismiss(animated: true)
        notificationDriver.removeDeliveredNotification(identifier: notificationIdentifier)
    }

    func handleUserClickedUpdate() {
        isAwaitingUserAttention = false
        snoozeStore.clear()
        onActivateUpdate?()
    }

    func handleUserDismissedPrompt(buildVersion: String) {
        snoozeStore.recordSnooze(
            forBuildVersion: buildVersion,
            duration: policy.snoozeDuration,
            now: now()
        )
        // Intentionally keep `availability.availableVersion` intact so menu bar & Settings
        // retain the "Install Update (vX.Y.Z)…" affordance during the snooze window.
    }

    func handleNotificationClick() {
        isAwaitingUserAttention = false
        onActivateUpdate?()
    }

    private func setAvailableVersion(_ version: String?) {
        guard availability.availableVersion != version else { return }
        availability.setAvailableVersion(version)
        onAvailableVersionChange?(version)
    }

    private func notificationCopy(for version: String) -> (title: String, body: String) {
        if isChinesePreferred() {
            return (
                title: "\(appDisplayName) 有新版本可用",
                body: "版本 \(version) 已发布，点击查看更新详情。"
            )
        }
        return (
            title: "\(appDisplayName) Update Available",
            body: "Version \(version) is available. Click to view update details."
        )
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if notification.request.identifier == notificationIdentifier {
            completionHandler([.banner, .list, .sound])
        } else {
            completionHandler([])
        }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.identifier == notificationIdentifier,
           response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            Task { @MainActor [weak self] in
                self?.handleNotificationClick()
            }
        }
        completionHandler()
    }
}
