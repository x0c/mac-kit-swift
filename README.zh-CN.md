**语言：** [English](README.md) | 简体中文

# MacKit

给原生 macOS 应用用的**行为**积木：开机自启三态、菜单栏生命周期、藏图标后的找回判定、点外面关、通透玻璃挂法，以及可选的 Sparkle 检查更新。

这不是界面组件库。配色、圆角数值、按钮和空态留在各应用。每一项能力都是独立的 Swift 包产物——只用到的才引用。库不会自己往菜单、设置或程序坞加任何入口。

## 安装

在 Xcode 或 `Package.swift` 里加入：

```swift
.package(url: "https://github.com/x0c/mac-kit-swift", from: "0.1.0")
```

然后只链接需要的产物，例如 `MacKitLaunchAtLogin` 和 `MacKitLifecycle`。不要「以防万一」整包都接上。

## 产物

| 产物 | 什么时候用 |
|---|---|
| `MacKitCore` | 只要纯规则（点外面关、菜单栏锚点、同心圆角、再次打开时要不要出示恢复窗） |
| `MacKitLaunchAtLogin` | 开机自启：开 / 关 / 等系统批准 |
| `MacKitLifecycle` | 退出守卫、输入框误杀规避、附件与普通激活切换 |
| `MacKitStatusItem` | 左键做事、右键菜单、图标显隐 |
| `MacKitOverlay` | 唤出即关浮层的点外关闭监听与延迟显示恢复 |
| `MacKitSettingsWindow` | 无程序坞图标的应用打开设置窗 |
| `MacKitUpdater` | Sparkle「检查更新」。没有公开更新源就不要引用这一项 |
| `MacKitGlass` | 通透玻璃外观挂法（不带任何颜色） |
| `MacKitPermissions` | 系统权限检查和授权引导 |
| `MacKitTiming` | 防止操作被意外重复触发，首次操作立即执行 |

## 尚未发布的源码变更

当前源码通过 `ClearLiquidGlass.apply(toGlass:)` 配置应用明确持有的 `NSGlassEffectView`。SwiftUI 应用直接使用 `glassEffect(.clear, in:)`；旧的 `apply(in:)` 视图层级遍历已移除。已有发布标签不受影响。

macOS 没有通用的本地网络授权状态查询。引导不会把 `.unknown` 当成已授权；应用可通过 `LocalNetworkRecovery` 提供自身实际连接的已验证状态和重试原操作的回调。重试会关闭引导，但不会调用 `onAllGranted`。没有提供重试回调时，用户可关闭引导并回到应用重试。这些 API 尚未包含在已发布标签中。

## 浮层没有显示时恢复

`PanelVisibilityGuard` 在 `show` 后延迟检查窗口是否出现，取消过期检查，并允许调用方重建一次。面板内容、锚点、激活策略和 `NSWindow.windowNumbers(options: .allSpaces)` 判定留在应用侧；用户关闭面板或打开其他窗口时调用 `cancel()`。

## 防止重复操作

`MacKitTiming` 从 `v0.5.0` 起包含在发布中。应用只链接实际使用的产物。

链接 `MacKitTiming`，在负责操作的模型中持有一个 `ActionGate`。同一草稿或其他操作意图的回车、按钮和辅助功能入口共用一个稳定的标识；新意图使用新标识，即使正文相同也不例外。发送后清空输入框时保留原标识，用户开始新草稿时再换标识。

```swift
import Foundation
import MacKitTiming

@MainActor
final class Sender {
    private let gate = ActionGate<UUID>()

    func send(intent: UUID, deliver: @escaping @MainActor () async -> ActionOutcome) {
        // 创建任务前先占用意图，避免多个输入入口竞争。
        guard let claim = gate.begin(intent) else { return }
        Task {
            let result = await deliver()
            gate.finish(claim, outcome: result)
        }
    }
}
```

首次操作立即执行；同一标识在执行期间，以及从首次接受起 400 毫秒内不会重复执行。不同标识互不影响。可用 `ActionGate(repeatInterval:)` 设置非负间隔，设为零时仅防止执行中的重复操作。只有**确认没有产生副作用**时才使用 `.failed` 或 `.cancelled`，这两种结果会立即允许重试；网络结果不确定时，按原操作的恢复和幂等机制处理。该能力不保证网络请求恰好执行一次，也不会自动拦截控件或改变键盘和输入法行为。

同步操作可用 `gate.perform(intent) { ... }` 包住；抛出错误会释放占用，因此仅在错误能保证没有副作用时使用。若闭包只是启动异步任务，应按上例使用 `begin` 和 `finish`，让保护覆盖实际执行过程。

架构与禁止纳入的范围见 [AGENTS.md](AGENTS.md)。

## 许可证

MIT
