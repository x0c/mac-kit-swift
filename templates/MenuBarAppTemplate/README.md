# MenuBarAppTemplate

Starter skeleton for a standard macOS menu bar utility built on `MacKit`.

## What is wired by default

- `MacScrollerPreference.install()` at process entry (`AppEntry.swift`) plus `.nativeOverlayScrollers()` for scrollable SwiftUI `ScrollView`/`Form` content.
- `StandardMenuBarAppHost` + `StandardStatusMenuSpec` (compile-time required standard menu capabilities: Open Main Window, Launch at Login, Hide/Show Menu Bar Icon, Check for Updates, Quit).
- Silent login launch (`LoginLaunchDetector.isSilentLoginLaunch`), hidden-icon reopen recovery (`MenuBarReopenPolicy`), and accidental-termination protection (`TerminationGuard`).
- Grouped native SwiftUI `Form` settings view with settings-window parity for every standard right-click menu action.
- Automated `StandardMenuCompliance` unit test verifying all required menu slots and settings-window parity.

## Usage

1. Copy `templates/MenuBarAppTemplate/` into your new app repository.
2. Replace `MyMenuBarApp` and `com.example.MyMenuBarApp` with your product name and bundle identifier.
3. Run `xcodegen generate` and build/test with `xcodebuild`.
