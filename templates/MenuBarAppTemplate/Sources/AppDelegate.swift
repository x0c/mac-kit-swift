import AppKit
import MacKitCore
import MacKitLaunchAtLogin
import MacKitLifecycle
import MacKitStatusItem
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) static weak var shared: AppDelegate?

    let launchAtLogin = LaunchAtLoginService()
    let iconVisibilityStore = UserDefaultsMenuBarIconVisibilityStore()
    private let activationSession = AccessoryActivationSession()
    private(set) var host: StandardMenuBarAppHost?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self

        let spec = StandardStatusMenuSpec(
            openMainWindowTitle: "Open Main Window",
            openMainWindow: { [weak self] in
                self?.showMainWindow()
            },
            launchAtLogin: .enabled(
                title: "Launch at Login",
                action: { [weak self] in
                    guard let self else { return }
                    _ = self.launchAtLogin.setEnabled(!self.launchAtLogin.isEffectivelyEnabled)
                },
                state: { [weak self] in
                    guard let self else { return .off }
                    self.launchAtLogin.refresh()
                    return self.launchAtLogin.status.menuState.controlState
                }
            ),
            iconVisibility: .hideable(
                hideTitle: "Hide Menu Bar Icon",
                eligibility: .backgroundAutomaticUtility,
                hiddenPrompt: HiddenIconPrompt(
                    title: "Menu Bar Icon Hidden",
                    message: "You can reopen MyMenuBarApp from Applications or Spotlight to open its window and turn the menu bar icon back on.",
                    confirmTitle: "OK"
                ),
                store: iconVisibilityStore
            ),
            updates: .enabled(
                title: "Check for Updates…",
                action: { [weak self] in
                    self?.checkForUpdates()
                }
            ),
            quitTitle: "Quit",
            quit: { [weak self] in
                self?.requestTermination()
            }
        )

        let host = StandardMenuBarAppHost(
            spec: spec,
            menubarIsPrimaryEntry: true,
            onPrimaryAction: { [weak self] in
                self?.showMainWindow()
            }
        )
        if let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "MyMenuBarApp") {
            host.statusItemController.setTemplateImage(symbol, accessibilityLabel: "MyMenuBarApp")
        }
        self.host = host
        host.handleDidFinishLaunching()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        host?.handleReopen()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        host?.shouldTerminate() ?? .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func showMainWindow() {
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: hosting)
            window.title = "MyMenuBarApp"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        if let settingsWindow {
            activationSession.bringWindowToFront(settingsWindow)
        }
    }

    func checkForUpdates() {
        let alert = NSAlert()
        alert.messageText = "Personal Build"
        alert.informativeText = "This build has no public update channel."
        alert.runModal()
    }

    func requestTermination() {
        host?.requestTermination()
    }
}
