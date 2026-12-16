import AppKit
import MacKitLifecycle
import SwiftUI

/// Pure visible-frame clamping for native macOS Settings windows.
public enum SettingsWindowFrameClamping {
    public static func clampedFrame(_ frame: NSRect, within visibleFrame: NSRect) -> NSRect {
        var clamped = frame
        clamped.origin.x = min(
            max(frame.minX, visibleFrame.minX),
            max(visibleFrame.minX, visibleFrame.maxX - frame.width)
        )
        clamped.origin.y = min(
            max(frame.minY, visibleFrame.minY),
            max(visibleFrame.minY, visibleFrame.maxY - frame.height)
        )
        return clamped
    }
}

/// Coordinates activation, visible-screen clamping, frame autosave, and accessory
/// policy restoration for a native SwiftUI `Settings` scene window.
@MainActor
public final class NativeSettingsWindowCoordinator {
    public var present: (() -> Void)?

    private let title: String
    private let frameAutosaveName: NSWindow.FrameAutosaveName
    private let activationSession: AccessoryActivationSession
    private let notificationCenter: NotificationCenter
    private let activateApp: @MainActor () -> Void
    private let visibleFrameProvider: @MainActor (NSWindow) -> NSRect?

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []

    public init(
        title: String,
        frameAutosaveName: NSWindow.FrameAutosaveName,
        activationSession: AccessoryActivationSession = AccessoryActivationSession(),
        notificationCenter: NotificationCenter = .default,
        activateApp: @escaping @MainActor () -> Void = { ForegroundWindowActivator.activateApplication() },
        visibleFrameProvider: @escaping @MainActor (NSWindow) -> NSRect? = {
            ($0.screen ?? NSScreen.main)?.visibleFrame
        }
    ) {
        self.title = title
        self.frameAutosaveName = frameAutosaveName
        self.activationSession = activationSession
        self.notificationCenter = notificationCenter
        self.activateApp = activateApp
        self.visibleFrameProvider = visibleFrameProvider
    }

    public func show() {
        activationSession.beginIfAccessory()
        if let window {
            activationSession.bringWindowToFront(window)
            activateApp()
        } else {
            present?()
            activateApp()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, let window = self.window else { return }
                self.activationSession.bringWindowToFront(window)
            }
        }
    }

    public func close() {
        window?.performClose(nil)
    }

    public func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        detach()
        self.window = window
        window.title = title
        window.setFrameAutosaveName(frameAutosaveName)

        observers = [
            notificationCenter.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.activationSession.beginIfAccessory()
                    self.clampToVisibleScreen()
                }
            },
            notificationCenter.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.clampToVisibleScreen()
                }
            },
            notificationCenter.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.activationSession.endIfNeeded()
                }
            }
        ]

        if window.isKeyWindow {
            activationSession.beginIfAccessory()
        }
        DispatchQueue.main.async { [weak self] in
            self?.clampToVisibleScreen()
        }
    }

    public func detach() {
        observers.forEach(notificationCenter.removeObserver)
        observers.removeAll()
        window = nil
    }

    public func clampToVisibleScreen() {
        guard let window, let visible = visibleFrameProvider(window) else { return }
        let clamped = SettingsWindowFrameClamping.clampedFrame(window.frame, within: visible)
        if clamped.origin != window.frame.origin {
            window.setFrame(clamped, display: true)
        }
    }
}

/// Attaches the hosting native SwiftUI `Settings` window to a coordinator.
public struct NativeSettingsWindowObserver: NSViewRepresentable {
    private let coordinator: NativeSettingsWindowCoordinator

    public init(coordinator: NativeSettingsWindowCoordinator) {
        self.coordinator = coordinator
    }

    public func makeNSView(context: Context) -> WindowView {
        WindowView(coordinator: coordinator)
    }

    public func updateNSView(_ nsView: WindowView, context: Context) {
        nsView.coordinator = coordinator
    }

    public final class WindowView: NSView {
        var coordinator: NativeSettingsWindowCoordinator

        init(coordinator: NativeSettingsWindowCoordinator) {
            self.coordinator = coordinator
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                coordinator.attach(window)
            }
        }
    }
}

/// Captures SwiftUI's native `openSettings` action so menu-bar and app-menu
/// entry points open the same Settings window on the active Space.
public struct NativeSettingsPresenterCommands: Commands {
    @Environment(\.openSettings) private var openSettings
    private let coordinator: NativeSettingsWindowCoordinator

    public init(coordinator: NativeSettingsWindowCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some Commands {
        CommandGroup(after: .appSettings) {
            Color.clear
                .frame(width: 0, height: 0)
                .onAppear {
                    coordinator.present = { openSettings() }
                }
        }
    }
}
