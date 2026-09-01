# MacKit（macOS 应用基础包）

本仓库是跨 macOS 应用的行为机制包。公开 Remote：`https://github.com/x0c/mac-kit-swift`。下游只依赖 GitHub tag，禁止用本地路径作为发布形态。

## 硬约束

- 一项能力一个 product；未引用的不进产物。
- 库不自动加菜单项、设置页、快捷键或程序坞入口。
- 不内置用户可见默认文案。
- 不抽配色、圆角数值、成品按钮。
- 待系统批准的开机自启不能显示成已开启。
- 没有公开更新源的应用不要依赖 `MacKitUpdater`；检查结果用 `PersonalBuildUpdateChecker` 得到「没有公开更新源」，由应用自己写说明。
- 藏图标必须另有恢复窗口；点外面就关的浮层不能当恢复面。

## 文档导航

- [README.md](README.md) / [README.zh-CN.md](README.zh-CN.md)：安装与产物表。改安装说明或产物边界前必读。
- [docs/MAC_ACCEPTANCE.md](docs/MAC_ACCEPTANCE.md)：本机无法用 Xcode 编译时，回 Mac 验收前必读。不读会把「源码已推」说成「已在本机验证」。
