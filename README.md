**Languages:** English | [简体中文](README.zh-CN.md)

# MacKit

Shared **behavior** building blocks for native macOS apps: launch at login (three real system states), menu bar lifecycle, hide-icon recovery policy, outside-click dismiss, clear glass hooks, and optional Sparkle checking.

This is not a UI kit. Colors, corner radii, buttons, and empty states stay in each app. Every capability is a separate SwiftPM product — depend on only what you use. The library never inserts menu items, settings pages, or Dock entries.

## Install

Add the package in Xcode or `Package.swift`:

```swift
.package(url: "https://github.com/x0c/mac-kit-swift", from: "0.1.0")
```

Then link one or more products, for example `MacKitLaunchAtLogin` and `MacKitLifecycle`. Do not link the whole set “just in case”.

## Products

| Product | Use when |
|---|---|
| `MacKitCore` | You need the pure rules (outside-click, menu-bar anchor, concentric corners, reopen policy) |
| `MacKitLaunchAtLogin` | Login item with on / off / needs-approval |
| `MacKitLifecycle` | Quit guard, AutoFill crash workaround, accessory ↔ regular activation |
| `MacKitStatusItem` | Left-click action, right-click menu, icon visibility |
| `MacKitOverlay` | Outside-click monitor for invoke-and-dismiss panels |
| `MacKitSettingsWindow` | Accessory apps that open a settings window |
| `MacKitUpdater` | Sparkle “Check for Updates…”. Skip this product if you have no public feed |
| `MacKitGlass` | Clear liquid glass appearance hook (no colors bundled) |

Architecture and what must not go into this package: see the in-tree [AGENTS.md](AGENTS.md). Cross-product design lives with SharedPlatform docs on the maintainer machine.

## License

MIT
