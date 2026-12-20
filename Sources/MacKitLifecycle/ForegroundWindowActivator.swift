#if os(macOS)
import AppKit

/// Reliably activates the current app and brings a target window to the active Space
/// and top of normal window z-order.
///
/// Covers two common macOS pitfalls for regular apps (especially SwiftUI `WindowGroup`
/// apps implementing `NSApplicationDelegate.application(_:open:)`):
/// 1. Cold Finder / LaunchServices opens where `application(_:open:)` fires before the
///    first SwiftUI `NSWindow` has mounted: calling `requestForeground(windowProvider:)`
///    records a pending request, activates the app immediately, and completes window
///    foregrounding as soon as `windowDidBecomeAvailable(_:)` fires.
/// 2. Warm opens, reopen events, or explicit "Open Main Window" actions where the app is
///    behind another app, hidden, minimized, or on another Space: unhides the app, inserts
///    `.moveToActiveSpace`, deminiaturizes, orders front, and re-asserts once on the next
///    main run-loop turn so Finder / LaunchServices / NSMenu tracking cannot reclaim z-order.
@MainActor
public final class ForegroundWindowActivator {
    public private(set) var hasPendingForegroundRequest = false
    public private(set) var hasPendingSceneOpen = false
    private var openSceneHandler: (@MainActor () -> Void)?
    private let isSuppressed: @MainActor () -> Bool

    public init(isSuppressed: @escaping @MainActor () -> Bool = { false }) {
        self.isSuppressed = isSuppressed
    }

    /// Registers a SwiftUI `openWindow(id:)` closure (typically from a `CommandGroup(after: .appInfo)`
    /// bridge view). If a cold `application(_:open:)` or reopen already requested creating a missing
    /// `WindowGroup` scene before the bridge appeared, invokes `handler` immediately.
    public func registerSceneOpener(
        _ handler: @escaping @MainActor () -> Void,
        windowProvider: () -> NSWindow? = { nil }
    ) {
        openSceneHandler = handler
        if hasPendingSceneOpen && windowProvider() == nil {
            hasPendingSceneOpen = false
            handler()
        }
    }

    /// Requests bringing the app and its main window to the foreground.
    ///
    /// If `windowProvider()` returns a window immediately, brings it to front right away.
    /// Otherwise activates the app, latches `hasPendingForegroundRequest = true`, and when
    /// `createSceneIfMissing` is `true` invokes (or latches for) the registered SwiftUI scene
    /// opener — working around SwiftUI `WindowGroup` suppressing its initial window on cold
    /// `odoc` launches when `NSApplicationDelegate.application(_:open:)` is implemented.
    @discardableResult
    public func requestForeground(
        moveToActiveSpace: Bool = true,
        createSceneIfMissing: Bool = false,
        windowProvider: () -> NSWindow?
    ) -> Bool {
        guard !isSuppressed() else { return false }
        if let window = windowProvider() {
            hasPendingForegroundRequest = false
            hasPendingSceneOpen = false
            Self.bringWindowToFront(window, moveToActiveSpace: moveToActiveSpace)
            return true
        }
        hasPendingForegroundRequest = true
        Self.activateApplication()
        if createSceneIfMissing {
            if let openSceneHandler {
                hasPendingSceneOpen = false
                openSceneHandler()
            } else {
                hasPendingSceneOpen = true
            }
        }
        return false
    }

    /// Call from a window controller or `NSView.viewDidMoveToWindow()` when a main window
    /// finishes attaching. If a foreground request is pending (or `force` is `true`),
    /// brings the window to front and clears the pending flag.
    @discardableResult
    public func windowDidBecomeAvailable(
        _ window: NSWindow,
        force: Bool = false,
        moveToActiveSpace: Bool = true
    ) -> Bool {
        guard !isSuppressed() else {
            hasPendingForegroundRequest = false
            return false
        }
        guard hasPendingForegroundRequest || force else { return false }
        hasPendingForegroundRequest = false
        Self.bringWindowToFront(window, moveToActiveSpace: moveToActiveSpace)
        return true
    }

    /// Clears any pending foreground request without activating.
    public func cancelPendingRequest() {
        hasPendingForegroundRequest = false
    }

    /// Unhides the app if hidden and activates it across all windows.
    public static func activateApplication() {
        guard let app = NSApp else { return }
        if app.isHidden {
            app.unhide(nil)
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        app.activate(ignoringOtherApps: true)
    }

    /// Brings `window` to the active Space and top of normal window z-order, re-asserting
    /// on the next main run-loop turn so Finder / LaunchServices / NSMenu tracking cannot
    /// reclaim z-order.
    public static func bringWindowToFront(
        _ window: NSWindow,
        moveToActiveSpace: Bool = true
    ) {
        if moveToActiveSpace {
            window.collectionBehavior.insert(.moveToActiveSpace)
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        activateApplication()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible else { return }
            activateApplication()
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }

        // MenuBarExtra / NSStatusItem NSMenu teardown takes ~50-100ms; re-assert once more
        // after menu tracking settles so the previously frontmost app cannot reclaim z-order.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak window] in
            guard let window, window.isVisible else { return }
            activateApplication()
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }
}
#endif
