**Languages:** English | [简体中文](README.zh-CN.md)

# MacKit

<!-- no-claude-badge:start -->
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-dc2626.svg)](./LICENSE) [![Anthropic Claude: Prohibited](https://img.shields.io/badge/Anthropic_Claude-Prohibited-dc2626.svg)](./LICENSE)
<!-- no-claude-badge:end -->

Shared **behavior** building blocks for native macOS apps: launch at login (three real system states), menu bar lifecycle, hide-icon recovery policy, outside-click dismiss, clear glass hooks, and optional Sparkle checking.

This is not a product UI kit. Product styling, buttons, and empty states stay in each app. `MacKitPermissions` includes an opt-in, localized permission guide; it does not open unless the host requests it. Every capability is a separate SwiftPM product — depend on only what you use. The library never inserts menu items, settings pages, or Dock entries.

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
| `MacKitOverlay` | Outside-click monitoring and delayed visibility recovery for invoke-and-dismiss panels |
| `MacKitSettingsWindow` | Accessory apps that open a settings window |
| `MacKitUpdater` | Sparkle “Check for Updates…”. Skip this product if you have no public feed |
| `MacKitGlass` | Clear liquid glass appearance hook (no colors bundled) |
| `MacKitPermissions` | System permission checks and onboarding |
| `MacKitTiming` | Prevent accidental repeated actions without delaying the first activation |

## Unreleased source changes

As of 2026-12-03, the latest published tag is `v0.6.0`. The microphone first-request sequencing fix and the Local Network recovery API below are in newer source only; applications using a released tag do not yet receive them.

For Local Network, macOS has no general authorization-status query. The guide does not treat `.unknown` as granted. A host can provide `LocalNetworkRecovery` with its own verified connection status and a callback to retry the real operation; retry dismisses the guide without invoking `onAllGranted`. Without a retry callback, the person can close the guide and retry in the app. These APIs are not yet in a released tag.

## Recover a panel that did not appear

`PanelVisibilityGuard` checks visibility after `show`, cancels stale checks, and permits one caller-owned replacement attempt. Keep panel content, anchor, activation, and `NSWindow.windowNumbers(options: .allSpaces)` policy in the app. Call `cancel()` when the user dismisses the panel or another surface opens.

## Prevent repeated actions

`MacKitTiming` is included starting with `v0.5.0`. Link only the products used by the app.

Link `MacKitTiming` and keep one `ActionGate` in the model that owns the action. A draft or other intent needs a stable key shared by its Return, button, and accessibility routes; a new intent gets a new key, even if the text is identical. Keep the old key when clearing the editor after submission, and replace it only when the user starts a new draft.

```swift
import Foundation
import MacKitTiming

@MainActor
final class Sender {
    private let gate = ActionGate<UUID>()

    func send(intent: UUID, deliver: @escaping @MainActor () async -> ActionOutcome) {
        // Claim before creating the task so two input routes cannot race.
        guard let claim = gate.begin(intent) else { return }
        Task {
            let result = await deliver()
            gate.finish(claim, outcome: result)
        }
    }
}
```

The first call is immediate. The same key is blocked while its action is in flight and for 400 ms from acceptance; a different key remains independent. Create `ActionGate(repeatInterval:)` to set another nonnegative interval, or use zero for in-flight exclusion alone. `.failed` and `.cancelled` release the claim immediately **only when the action is known to have had no side effect**; handle uncertain network results with the operation's existing recovery and idempotency policy. The gate does not provide exactly-once delivery, automatically intercept controls, or change keyboard and IME behavior.

For a synchronous operation, `gate.perform(intent) { ... }` claims and finishes around the closure. A thrown error releases the claim, so use this convenience only when an error guarantees no side effect. Do not use it for a closure that merely starts a task; use `begin` and `finish` as above so the claim covers the actual asynchronous work.

Architecture and what must not go into this package: see the in-tree [AGENTS.md](AGENTS.md). Cross-product design lives with SharedPlatform docs on the maintainer machine.

## License

MITNC-1.0
