/// 图标隐藏后的唤回、以及「菜单栏即主入口」二次启动防呆。库只判定要不要出示配置/恢复面，不创建窗口。
public enum RecoveryPresentation: Equatable, Sendable {
    case none
    case showRecoveryWindow
}

public enum MenuBarReopenPolicy {
    /// 「菜单栏即主入口」应用：后台就绪后，时间窗内再次打开须出窗的默认秒数。
    public static let defaultSecondLaunchWindowSeconds: Double = 60

    /// - Parameters:
    ///   - iconVisible: 菜单栏图标当前是否显示。
    ///   - isReopenOrLaunch: 是否用户主动启动或再次打开（典型：`applicationShouldHandleReopen`）。
    ///   - isLoginLaunch: 登录项拉起 → 一律静默。
    ///   - menubarIsPrimaryEntry: 核心能力以菜单栏为入口、默认首次启动不出窗。
    ///   - secondsSinceReady: 自后台就绪起经过的秒数；二次启动防呆需要。首次 `didFinishLaunching` 不要把本次启动当成二次打开。
    ///   - secondLaunchWindowSeconds: 防呆时间窗，默认 60 秒。
    public static func presentation(
        iconVisible: Bool,
        isReopenOrLaunch: Bool,
        isLoginLaunch: Bool = false,
        menubarIsPrimaryEntry: Bool = false,
        secondsSinceReady: Double? = nil,
        secondLaunchWindowSeconds: Double = defaultSecondLaunchWindowSeconds
    ) -> RecoveryPresentation {
        if isLoginLaunch { return .none }
        guard isReopenOrLaunch else { return .none }
        if !iconVisible { return .showRecoveryWindow }
        if menubarIsPrimaryEntry,
           let elapsed = secondsSinceReady,
           elapsed >= 0,
           elapsed <= secondLaunchWindowSeconds {
            return .showRecoveryWindow
        }
        return .none
    }

    /// 用户主动冷启动且图标已隐藏时出示恢复窗。登录项拉起时返回 `false`。
    /// 「菜单栏即主入口」时间窗内二次打开请走 `presentation(..., menubarIsPrimaryEntry:true, secondsSinceReady:)`，不要用本方法代替。
    public static func shouldShowRecoveryWindow(
        iconVisible: Bool,
        isLoginLaunch: Bool = false
    ) -> Bool {
        if isLoginLaunch { return false }
        return !iconVisible
    }
}
