import AppKit

/// 判定本次进程启动是否由系统登录项拉起。
///
/// 只能在 `applicationDidFinishLaunching` 读取：AppKit 在 `applicationWillFinishLaunching`
/// 尚未送达启动 Apple Event，那里读到的恒为 nil，会误判成用户启动。
/// `SMAppService.mainApp` 的登录拉起还可能是没有 Apple Event 的变体；允许隐藏图标的应用
/// 须把 nil 也当作登录启动，不能在没有事件时直接套用用户冷启动的恢复窗。
/// 启动完成后 `currentAppleEvent` 可能已清空。不要用「是否登记了登录项」代替本判定。
public enum LoginLaunchDetector {
    /// `kAEOpenApplication`（'oapp'）
    private static let openApplicationEvent = AEEventID(0x6F61_7070)
    /// `keyAEPropData`（'prdt'）
    private static let propDataKeyword = AEKeyword(0x7072_6474)
    /// `keyAELaunchedAsLogInItem`（'lgit'）
    private static let launchedAsLoginItem = OSType(0x6C67_6974)

    /// 当前 Apple Event 表明进程由登录项打开时为 `true`。
    public static var isLaunchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return false
        }
        guard event.eventID == openApplicationEvent else {
            return false
        }
        return event.paramDescriptor(forKeyword: propDataKeyword)?
            .enumCodeValue == launchedAsLoginItem
    }
}
