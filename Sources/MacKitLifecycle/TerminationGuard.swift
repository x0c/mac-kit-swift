#if os(macOS)
import AppKit

/// 菜单栏应用的退出守卫：拦住系统顺手关掉；用户主动退出或更新安装进行中才放行。
@MainActor
public final class TerminationGuard {
    public var allowTermination = false
    public var isUpdateSessionInProgress: () -> Bool = { false }

    public init() {}

    public func shouldTerminate() -> Bool {
        if allowTermination { return true }
        if isUpdateSessionInProgress() { return true }
        return false
    }

    public func requestTermination() {
        allowTermination = true
        NSApp.terminate(nil)
    }
}
#endif
