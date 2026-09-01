/// 检查更新的结果。没有公开更新源时必须走 `noPublicChannel`，禁止假装已是最新。
public enum UpdateCheckOutcome: Equatable, Sendable {
    case checking
    case upToDate
    case updateAvailable
    case networkFailed
    case noPublicChannel
}

/// 没有公开更新源时的检查实现。应用拿到 `.noPublicChannel` 后自己写说明文案。
public struct PersonalBuildUpdateChecker: Sendable {
    public init() {}

    public func check() -> UpdateCheckOutcome {
        .noPublicChannel
    }
}
