import Foundation

/// 关掉系统 AutoFill 启发式，避免菜单栏加输入框时被远程视图断言杀掉。
///
/// 使用 `register` 而非 `set`：不写入用户偏好，手动「编辑 › 自动填充」不受影响。
public enum AutofillHeuristicGuard {
    public static let defaultsKey = "NSAutoFillHeuristicControllerEnabled"
    public static let defaultEnabled = false

    public static func registeredDefaults() -> [String: Bool] {
        [defaultsKey: defaultEnabled]
    }

    public static func install(defaults: UserDefaults = .standard) {
        defaults.register(defaults: registeredDefaults())
    }
}
