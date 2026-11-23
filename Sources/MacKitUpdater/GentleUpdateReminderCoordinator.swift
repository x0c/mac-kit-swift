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

/// 后台定时检查发现新版本时的提醒呈现策略。
public enum GentleUpdatePresentationMode: Sendable, Equatable {
    /// 纯菜单栏应用（`LSUIElement = true`）：仅在获得即时焦点时直接弹窗；后台发现时走系统通知 + 菜单入口。
    case menuBarOnly
    /// 带 Dock 图标但默认抑制启动窗口的混合应用：始终交由 Sparkle 在激活时弹窗，后台未激活时同步发系统通知 + 更新菜单文案。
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
/// 2. 发出可点击的 macOS 本地通知，用户点击后将 Sparkle 更新窗带到前台；
/// 3. 用户处理或会话结束时清理待更新版本与已投递通知。
@MainActor
public final class GentleUpdateReminderCoordinator: NSObject, @preconcurrency SPUStandardUserDriverDelegate, UNUserNotificationCenterDelegate {
    nonisolated public let notificationIdentifier: String
    public let availability: UpdateAvailabilityState
    public var onAvailableVersionChange: (@MainActor (String?) -> Void)?
    public var onActivateUpdate: (@MainActor () -> Void)?

    private let mode: GentleUpdatePresentationMode
    private let notificationDriver: any UpdateNotificationDriver
    private let appDisplayName: String
    private let isAppActive: @MainActor () -> Bool
    private let isChinesePreferred: () -> Bool

    public convenience init(
        mode: GentleUpdatePresentationMode,
        availability: UpdateAvailabilityState = UpdateAvailabilityState(),
        notificationIdentifier: String? = nil,
        appDisplayName: String? = nil
    ) {
        let resolvedBundleID = Bundle.main.bundleIdentifier ?? "app.mackit.updater"
        let resolvedName = appDisplayName
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? ProcessInfo.processInfo.processName
        self.init(
            mode: mode,
            availability: availability,
            notificationIdentifier: notificationIdentifier ?? "\(resolvedBundleID).sparkle.gentle-update-reminder",
            appDisplayName: resolvedName,
            notificationDriver: SystemUpdateNotificationDriver(),
            isAppActive: { NSApp.isActive },
            isChinesePreferred: { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
        )
    }

    init(
        mode: GentleUpdatePresentationMode,
        availability: UpdateAvailabilityState = UpdateAvailabilityState(),
        notificationIdentifier: String,
        appDisplayName: String,
        notificationDriver: any UpdateNotificationDriver,
        isAppActive: @escaping @MainActor () -> Bool,
        isChinesePreferred: @escaping () -> Bool
    ) {
        self.mode = mode
        self.availability = availability
        self.notificationIdentifier = notificationIdentifier
        self.appDisplayName = appDisplayName
        self.notificationDriver = notificationDriver
        self.isAppActive = isAppActive
        self.isChinesePreferred = isChinesePreferred
        super.init()
        notificationDriver.installDelegateIfNeeded(self)
    }

    public var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    public func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        switch mode {
        case .menuBarOnly:
            return immediateFocus
        case .dockWithMenuBar:
            return true
        }
    }

    public func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        processShowingUpdate(
            handleShowingUpdate,
            displayVersion: update.displayVersionString,
            userInitiated: state.userInitiated
        )
    }

    public func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        clearReminder()
    }

    public func standardUserDriverWillFinishUpdateSession() {
        clearReminder()
    }

    func processShowingUpdate(
        _ handleShowingUpdate: Bool,
        displayVersion: String,
        userInitiated: Bool
    ) {
        let shouldRemindGently: Bool
        switch mode {
        case .menuBarOnly:
            shouldRemindGently = !handleShowingUpdate
        case .dockWithMenuBar:
            shouldRemindGently = !userInitiated && !isAppActive()
        }

        if shouldRemindGently {
            setAvailableVersion(displayVersion)
            let copy = notificationCopy(for: displayVersion)
            notificationDriver.postUpdateNotification(
                identifier: notificationIdentifier,
                title: copy.title,
                body: copy.body
            )
        } else {
            clearReminder()
        }
    }

    func clearReminder() {
        setAvailableVersion(nil)
        notificationDriver.removeDeliveredNotification(identifier: notificationIdentifier)
    }

    func handleNotificationClick() {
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
