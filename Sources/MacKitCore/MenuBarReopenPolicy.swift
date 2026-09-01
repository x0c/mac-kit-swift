/// 图标隐藏后的唤回策略。库只判定要不要出示恢复面，不创建窗口。
public enum RecoveryPresentation: Equatable, Sendable {
    case none
    case showRecoveryWindow
}

public enum MenuBarReopenPolicy {
    /// 图标可见时，再次打开由应用自己决定（常见是切换既有浮层）。
    /// 图标已隐藏时，启动或再次打开都必须出示恢复窗口，不能无反应。
    public static func presentation(iconVisible: Bool, isReopenOrLaunch: Bool) -> RecoveryPresentation {
        if iconVisible { return .none }
        return isReopenOrLaunch ? .showRecoveryWindow : .none
    }

    public static func shouldShowRecoveryWindow(iconVisible: Bool) -> Bool {
        !iconVisible
    }
}
