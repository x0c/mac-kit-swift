import AppKit
import Foundation
import MacKitCore
import MacKitLifecycle
import MacKitStatusItem
import Testing

@MainActor
private final class InMemoryVisibilityStore: MenuBarIconVisibilityStoring {
    var isMenuBarIconVisible: Bool

    init(isMenuBarIconVisible: Bool = true) {
        self.isMenuBarIconVisible = isMenuBarIconVisible
    }
}

@Suite("StandardMenuBarAppHost")
@MainActor
struct StandardMenuBarAppHostTests {
    private let samplePrompt = HiddenIconPrompt(
        title: "Menu Bar Icon Hidden",
        message: "Open the app from Applications to show its window and turn the menu bar icon back on.",
        confirmTitle: "OK"
    )

    @Test("Hiding icon persists false, shows recovery prompt without opening main window, and reopen restores main window")
    func hideAndReopenLifecycle() {
        let store = InMemoryVisibilityStore(isMenuBarIconVisible: true)
        var openCount = 0
        var visibilityEvents: [Bool] = []
        var presentedPrompts: [HiddenIconPrompt] = []

        let spec = StandardStatusMenuSpec(
            openMainWindowTitle: "Open Main Window",
            openMainWindow: { openCount += 1 },
            launchAtLogin: .enabled(title: "Launch at Login", action: {}, state: { .off }),
            iconVisibility: .hideable(
                hideTitle: "Hide Menu Bar Icon",
                eligibility: .backgroundAutomaticUtility,
                hiddenPrompt: samplePrompt,
                store: store,
                onVisibilityChanged: { visibilityEvents.append($0) }
            ),
            updates: .enabled(title: "Check for Updates…", action: {}),
            quitTitle: "Quit",
            quit: {}
        )

        let host = StandardMenuBarAppHost(
            spec: spec,
            presentHiddenPrompt: { presentedPrompts.append($0) },
            onPrimaryAction: {}
        )

        let violations = host.complianceViolations(
            settingsWindowSlots: [.launchAtLogin, .hideMenuBarIcon, .checkForUpdates, .quit]
        )
        #expect(violations.isEmpty)

        // Login launch with visible icon: silent
        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(host.handleDidFinishLaunching(isSilentLoginLaunch: true, now: t0) == .none)
        #expect(openCount == 0)
        #expect(presentedPrompts.isEmpty)

        // Hide icon: shows recovery prompt once, does NOT open main window
        host.setIconVisible(false)
        #expect(store.isMenuBarIconVisible == false)
        #expect(host.isIconVisible == false)
        #expect(visibilityEvents == [false])
        #expect(presentedPrompts == [samplePrompt])
        #expect(openCount == 0)

        // Calling setIconVisible(false) again while already hidden does not re-show the prompt
        host.setIconVisible(false)
        #expect(presentedPrompts.count == 1)

        // Reopen even well past the 60s second-launch window while hidden: must open main window
        let later = t0.addingTimeInterval(600)
        #expect(host.handleReopen(now: later) == .showRecoveryWindow)
        #expect(openCount == 1)

        // Restore icon from settings: does not show hidden prompt
        host.setIconVisible(true)
        #expect(store.isMenuBarIconVisible == true)
        #expect(host.isIconVisible == true)
        #expect(visibilityEvents == [false, false, true])
        #expect(presentedPrompts.count == 1)
    }

    @Test("Hidden icon stays silent on login launch, opens on user cold launch")
    func hiddenIconLoginVsUserLaunch() {
        let store = InMemoryVisibilityStore(isMenuBarIconVisible: false)
        var openCount = 0

        let spec = StandardStatusMenuSpec(
            openMainWindowTitle: "Open Main Window",
            openMainWindow: { openCount += 1 },
            launchAtLogin: .enabled(title: "Launch at Login", action: {}, state: { .on }),
            iconVisibility: .hideable(
                hideTitle: "Hide Menu Bar Icon",
                eligibility: .backgroundAutomaticUtility,
                hiddenPrompt: samplePrompt,
                store: store
            ),
            updates: .enabled(title: "Check for Updates…", action: {}),
            quitTitle: "Quit",
            quit: {}
        )

        let host = StandardMenuBarAppHost(
            spec: spec,
            presentHiddenPrompt: { _ in },
            onPrimaryAction: {}
        )

        // Silent login launch: zero windows
        #expect(host.handleDidFinishLaunching(isSilentLoginLaunch: true) == .none)
        #expect(openCount == 0)

        // Explicit user cold launch: recovery window opens
        #expect(host.handleDidFinishLaunching(isSilentLoginLaunch: false) == .showRecoveryWindow)
        #expect(openCount == 1)
    }

    @Test("Termination guard cancels accidental termination until explicitly requested")
    func terminationGuardBlocksUntilRequested() {
        var didTerminate = false
        let spec = StandardStatusMenuSpec(
            openMainWindowTitle: "Open Main Window",
            openMainWindow: {},
            launchAtLogin: .enabled(title: "Launch at Login", action: {}, state: { .off }),
            iconVisibility: .alwaysVisible(reason: .clickOnlyWithoutBackgroundWork),
            updates: .enabled(title: "Check for Updates…", action: {}),
            quitTitle: "Quit",
            quit: {}
        )

        let host = StandardMenuBarAppHost(spec: spec, onPrimaryAction: {})
        #expect(host.shouldTerminate() == .terminateCancel)

        host.requestTermination {
            didTerminate = true
        }
        #expect(didTerminate == true)
        #expect(host.shouldTerminate() == .terminateNow)
    }
}
