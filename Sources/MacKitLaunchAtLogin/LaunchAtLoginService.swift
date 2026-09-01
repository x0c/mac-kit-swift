import MacKitCore
import ServiceManagement

/// 开机自启动：只封装系统登录项三态，不提供开关视图或默认文案。
@MainActor
public final class LaunchAtLoginService {
    public private(set) var status: LaunchAtLoginStatus
    public private(set) var lastError: Error?

    private let service: SMAppService

    public init(service: SMAppService = .mainApp) {
        self.service = service
        status = LaunchAtLoginStatusMapper.map(Self.registration(of: service))
    }

    public var isEffectivelyEnabled: Bool { status.isEffectivelyEnabled }

    public var needsApproval: Bool { status == .needsApproval }

    public func refresh() {
        status = LaunchAtLoginStatusMapper.map(Self.registration(of: service))
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Result<LaunchAtLoginStatus, Error> {
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else if service.status != .notRegistered {
                try service.unregister()
            }
            lastError = nil
            refresh()
            return .success(status)
        } catch {
            refresh()
            lastError = error
            return .failure(error)
        }
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static func registration(of service: SMAppService) -> SystemLaunchRegistration {
        switch service.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered:
            return .notRegistered
        case .notFound:
            return .notFound
        @unknown default:
            return .unknown
        }
    }
}
