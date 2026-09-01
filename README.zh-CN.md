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
| `MacKitOverlay` | 唤出即关的浮层：点外面关的监听 |
| `MacKitSettingsWindow` | 无程序坞图标的应用打开设置窗 |
| `MacKitUpdater` | Sparkle「检查更新」。没有公开更新源就不要引用这一项 |
| `MacKitGlass` | 通透玻璃外观挂法（不带任何颜色） |

架构与禁止纳入的范围见 [AGENTS.md](AGENTS.md)。

## 许可证

MIT
