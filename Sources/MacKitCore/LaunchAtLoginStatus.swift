/// 开机自启动对外三态。待批准不能当成已经开启。
public enum LaunchAtLoginStatus: Equatable, Sendable {
    case on
    case off
    case needsApproval

    /// 系统会在登录时真正拉起应用，才算开。
    public var isEffectivelyEnabled: Bool { self == .on }

    public var menuTriState: MenuTriState {
        switch self {
        case .on: return .on
        case .needsApproval: return .mixed
        case .off: return .off
        }
    }
}

/// 菜单勾选三态，对应系统 `on` / `off` / `mixed`。
public enum MenuTriState: Equatable, Sendable {
    case on
    case off
    case mixed
}

/// 系统登录项登记的原始状态，由适配层填入后再映射。
public enum SystemLaunchRegistration: Equatable, Sendable {
    case enabled
    case requiresApproval
    case notRegistered
    case notFound
    case unknown
}

public enum LaunchAtLoginStatusMapper {
    public static func map(_ registration: SystemLaunchRegistration) -> LaunchAtLoginStatus {
        switch registration {
        case .enabled:
            return .on
        case .requiresApproval:
            return .needsApproval
        case .notRegistered, .notFound, .unknown:
            return .off
        }
    }
}
