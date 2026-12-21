import AppKit
import SwiftUI

/// Ensures SwiftUI buttons inside the in-window card trigger on the first click and keeps
/// the hosting layer transparent so the card surface samples the window content behind it.
final class UpdatePromptHostingView<Content: View>: NSHostingView<Content> {
    var onWindowLost: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureTransparentLayer()
        if window == nil {
            onWindowLost?()
        }
    }

    override func layout() {
        super.layout()
        configureTransparentLayer()
    }

    private func configureTransparentLayer() {
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

@MainActor
public protocol UpdatePromptPresenting: AnyObject {
    var isVisible: Bool { get }
    func present(
        _ info: UpdatePromptInfo,
        deferDuringFullScreen: Bool,
        onUpdate: @escaping @MainActor () -> Void,
        onDismiss: @escaping @MainActor () -> Void
    )
    func dismiss(animated: Bool)
}

/// Pure window eligibility and sizing rules for the in-window update card.
@MainActor
enum UpdatePromptWindowEligibility {
    static let edgeInset: CGFloat = 8
    static let minimumWindowWidth: CGFloat =
        UpdatePromptCardView.cardWidth + 2 * UpdatePromptCardView.shadowMargin + edgeInset * 2
    static let minimumWindowHeight: CGFloat = 180

    /// Normal app windows are titled, non-panel, non-sheet, non-child windows at the normal
    /// window level. Auxiliary surfaces such as Settings/Preferences windows are excluded.
    static func isStandardMainWindow(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel) else { return false }
        guard window.level == .normal else { return false }
        guard window.parent == nil, !window.isSheet, window.attachedSheet == nil else { return false }
        guard window.canBecomeKey, window.canBecomeMain else { return false }
        let style = window.styleMask
        guard style.contains(.titled),
              !style.contains(.utilityWindow),
              !style.contains(.nonactivatingPanel)
        else {
            return false
        }
        let behavior = window.collectionBehavior
        guard !behavior.contains(.auxiliary), !behavior.contains(.transient) else {
            return false
        }
        if let identifier = window.identifier?.rawValue.lowercased(),
           isAuxiliaryIdentifier(identifier) {
            return false
        }
        return true
    }

    static func canShow(
        applicationActive: Bool,
        windowIsStandardMainWindow: Bool,
        windowIsVisible: Bool,
        windowOcclusionVisible: Bool,
        windowIsMiniaturized: Bool,
        windowHasSheet: Bool,
        windowIsKey: Bool,
        windowIsMain: Bool
    ) -> Bool {
        applicationActive
            && windowIsStandardMainWindow
            && windowIsVisible
            && windowOcclusionVisible
            && !windowIsMiniaturized
            && !windowHasSheet
            && windowIsKey
            && windowIsMain
    }

    static func canShow(window: NSWindow, applicationActive: Bool) -> Bool {
        canShow(
            applicationActive: applicationActive,
            windowIsStandardMainWindow: isStandardMainWindow(window),
            windowIsVisible: window.isVisible,
            windowOcclusionVisible: window.occlusionState.contains(.visible),
            windowIsMiniaturized: window.isMiniaturized,
            windowHasSheet: window.isSheet || window.attachedSheet != nil,
            windowIsKey: window.isKeyWindow,
            windowIsMain: window.isMainWindow
        )
    }

    private static func isAuxiliaryIdentifier(_ identifier: String) -> Bool {
        let tokens = identifier
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        return tokens.contains("settings") || tokens.contains("preferences")
    }
}

/// Manages the persistent bottom-right update prompt inside the eligible active app main
/// window's content view. It never creates a window or falls back to screen/desktop placement.
@MainActor
public final class UpdatePromptPanelController: UpdatePromptPresenting {
    private struct PendingRequest {
        let generation: UInt64
        let info: UpdatePromptInfo
        let deferDuringFullScreen: Bool
        let onUpdate: @MainActor () -> Void
        let onDismiss: @MainActor () -> Void
    }

    // Retained for source compatibility with existing call sites. The in-window path
    // does not anchor to screen geometry or acquire desktop slots.
    private let slotRegistry: UpdateToastSlotRegistry
    private let fullScreenDetector: any FullScreenDetecting
    private let bundleIdentifier: String
    private let appIconProvider: @MainActor () -> NSImage
    private let primaryVisibleFrameProvider: @MainActor () -> CGRect
    private let reduceMotionProvider: @MainActor () -> Bool

    private let applicationActiveProvider: @MainActor () -> Bool
    private let windowCandidatesProvider: @MainActor () -> [NSWindow]
    private let windowEligibilityOverride: (@MainActor (NSWindow) -> Bool)?

    private var currentRequest: PendingRequest?
    private var nextGeneration: UInt64 = 0
    private var nextMountToken: UInt64 = 0
    private var activeMountToken: UInt64?
    private var hostingView: UpdatePromptHostingView<UpdatePromptCardView>?
    private var attachedWindow: NSWindow?
    private weak var attachedContentView: NSView?
    private var attachedGeneration: UInt64?
    private var mountedHostSize: CGSize = .zero
    private var contentFrameObserver: NSObjectProtocol?
    private var visibilityObservation: NSKeyValueObservation?
    private var contentViewObservation: NSKeyValueObservation?
    private weak var windowObservationTarget: NSWindow?
    private var retryTask: Task<Void, Never>?
    private var isRefreshing = false
    private var windowObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    public var isVisible: Bool {
        guard let hostingView, let attachedWindow else { return false }
        return hostingView.superview != nil && hostingView.window === attachedWindow
    }

    public convenience init(
        slotRegistry: UpdateToastSlotRegistry = UpdateToastSlotRegistry(),
        fullScreenDetector: any FullScreenDetecting = SystemFullScreenDetector(),
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "app.mackit.updater",
        appIconProvider: @escaping @MainActor () -> NSImage = {
            NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        },
        primaryVisibleFrameProvider: @escaping @MainActor () -> CGRect = {
            NSScreen.screens.first?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        },
        reduceMotionProvider: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    ) {
        self.init(
            applicationActiveProvider: { NSApp?.isActive == true && NSApp?.isHidden != true },
            windowCandidatesProvider: { NSApp?.windows ?? [] },
            windowEligibilityOverride: nil,
            slotRegistry: slotRegistry,
            fullScreenDetector: fullScreenDetector,
            bundleIdentifier: bundleIdentifier,
            appIconProvider: appIconProvider,
            primaryVisibleFrameProvider: primaryVisibleFrameProvider,
            reduceMotionProvider: reduceMotionProvider
        )
    }

    init(
        applicationActiveProvider: @escaping @MainActor () -> Bool,
        windowCandidatesProvider: @escaping @MainActor () -> [NSWindow],
        windowEligibilityOverride: (@MainActor (NSWindow) -> Bool)? = nil,
        slotRegistry: UpdateToastSlotRegistry = UpdateToastSlotRegistry(),
        fullScreenDetector: any FullScreenDetecting = SystemFullScreenDetector(),
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "app.mackit.updater",
        appIconProvider: @escaping @MainActor () -> NSImage = {
            NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        },
        primaryVisibleFrameProvider: @escaping @MainActor () -> CGRect = {
            NSScreen.screens.first?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        },
        reduceMotionProvider: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    ) {
        self.slotRegistry = slotRegistry
        self.fullScreenDetector = fullScreenDetector
        self.bundleIdentifier = bundleIdentifier
        self.appIconProvider = appIconProvider
        self.primaryVisibleFrameProvider = primaryVisibleFrameProvider
        self.reduceMotionProvider = reduceMotionProvider
        self.applicationActiveProvider = applicationActiveProvider
        self.windowCandidatesProvider = windowCandidatesProvider
        self.windowEligibilityOverride = windowEligibilityOverride
        installObservers()
    }

    isolated deinit {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        retryTask?.cancel()
        clearWindowObservations()
        detachHostingView()
    }

    public func present(
        _ info: UpdatePromptInfo,
        deferDuringFullScreen: Bool = true,
        onUpdate: @escaping @MainActor () -> Void,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        if isVisible, currentRequest?.info == info {
            return
        }

        nextGeneration &+= 1
        currentRequest = PendingRequest(
            generation: nextGeneration,
            info: info,
            deferDuringFullScreen: deferDuringFullScreen,
            onUpdate: onUpdate,
            onDismiss: onDismiss
        )
        detachHostingView()
        attemptPresentation()
    }

    public func dismiss(animated: Bool = true) {
        nextGeneration &+= 1
        currentRequest = nil
        cancelDeferredRetry()
        clearWindowObservations()
        detachHostingView()
    }

    private func handleCardAction(mountToken: UInt64, update: Bool) {
        guard activeMountToken == mountToken, let request = currentRequest else { return }
        dismiss(animated: false)
        if update {
            request.onUpdate()
        } else {
            request.onDismiss()
        }
    }

    private func attemptPresentation(skippingWindowID: ObjectIdentifier? = nil) {
        guard let request = currentRequest else {
            detachHostingView()
            return
        }

        if request.deferDuringFullScreen, fullScreenDetector.isPrimaryDisplayInFullScreen() {
            detachHostingView()
            scheduleDeferredRetry()
            return
        }

        guard let targetWindow = eligibleWindow(skippingWindowID: skippingWindowID),
              let contentView = targetWindow.contentView,
              contentView.bounds.width >= UpdatePromptWindowEligibility.minimumWindowWidth,
              contentView.bounds.height >= UpdatePromptWindowEligibility.minimumWindowHeight
        else {
            detachHostingView()
            scheduleDeferredRetry()
            return
        }

        let overlaySuperview = Self.overlaySuperview(for: contentView)
        if let hostingView,
           attachedWindow === targetWindow,
           attachedContentView === contentView,
           attachedGeneration == request.generation,
           hostingView.superview === overlaySuperview,
           hostingView.window === targetWindow {
            guard Self.fits(mountedHostSize, in: contentView.bounds.size) else {
                detachHostingView()
                scheduleDeferredRetry()
                return
            }
            layoutHostingView(
                hostingView,
                in: contentView,
                overlaySuperview: overlaySuperview,
                size: mountedHostSize
            )
            cancelDeferredRetry()
            return
        }

        mount(request, in: targetWindow, contentView: contentView)
    }

    private func eligibleWindow(skippingWindowID: ObjectIdentifier? = nil) -> NSWindow? {
        guard applicationActiveProvider() else { return nil }
        let candidates = windowCandidatesProvider().filter { ObjectIdentifier($0) != skippingWindowID }
        let eligible = candidates.filter { window in
            if let windowEligibilityOverride {
                return windowEligibilityOverride(window)
            }
            return UpdatePromptWindowEligibility.canShow(window: window, applicationActive: true)
        }
        guard !eligible.isEmpty else { return nil }
        if let mainWindow = NSApp?.mainWindow, eligible.contains(where: { $0 === mainWindow }) {
            return mainWindow
        }
        if let keyWindow = NSApp?.keyWindow, eligible.contains(where: { $0 === keyWindow }) {
            return keyWindow
        }
        return eligible.first
    }

    private func mount(_ request: PendingRequest, in window: NSWindow, contentView: NSView) {
        detachHostingView()

        let generation = request.generation
        nextMountToken &+= 1
        let mountToken = nextMountToken
        let cardView = UpdatePromptCardView(
            info: request.info,
            appIcon: appIconProvider(),
            onUpdate: { [weak self] in
                self?.handleCardAction(mountToken: mountToken, update: true)
            },
            onLater: { [weak self] in
                self?.handleCardAction(mountToken: mountToken, update: false)
            },
            onClose: { [weak self] in
                self?.handleCardAction(mountToken: mountToken, update: false)
            }
        )
        let host = UpdatePromptHostingView(rootView: cardView)
        host.translatesAutoresizingMaskIntoConstraints = true
        host.onWindowLost = { [weak self] in
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.refreshAttachment()
            }
        }

        let fitting = host.fittingSize
        let margin = UpdatePromptCardView.shadowMargin
        let size = CGSize(
            width: max(UpdatePromptCardView.cardWidth + margin * 2, fitting.width),
            height: max(96 + margin * 2, fitting.height)
        )
        guard Self.fits(size, in: contentView.bounds.size) else {
            scheduleDeferredRetry()
            return
        }
        let overlaySuperview = Self.overlaySuperview(for: contentView)
        host.autoresizingMask = overlaySuperview.isFlipped
            ? [.minXMargin, .minYMargin]
            : [.minXMargin, .maxYMargin]
        layoutHostingView(host, in: contentView, overlaySuperview: overlaySuperview, size: size)
        if overlaySuperview === contentView {
            contentView.addSubview(host, positioned: .above, relativeTo: nil)
        } else {
            // SwiftUI's NSHostingView does not support foreign AppKit subviews; add the
            // overlay to the common superview directly above the hosting content view.
            overlaySuperview.addSubview(host, positioned: .above, relativeTo: contentView)
        }

        hostingView = host
        attachedWindow = window
        attachedContentView = contentView
        attachedGeneration = generation
        mountedHostSize = size
        activeMountToken = mountToken
        installContentFrameObserver(for: contentView)
        installWindowObservationsIfNeeded(for: window)
        cancelDeferredRetry()
    }

    static func fits(_ card: CGSize, in content: CGSize) -> Bool {
        let inset = UpdatePromptWindowEligibility.edgeInset
        return card.width + inset <= content.width && card.height + inset <= content.height
    }

    private static func isSwiftUIHostingView(_ view: NSView) -> Bool {
        let viewClass: AnyClass? = object_getClass(view)
        let hostingPrefix = "NSHostingView"
        var current: AnyClass? = viewClass
        while let candidate = current {
            let name = NSStringFromClass(candidate)
            if name.contains(hostingPrefix) {
                return true
            }
            current = class_getSuperclass(candidate)
        }
        return false
    }

    private static func overlaySuperview(for contentView: NSView) -> NSView {
        guard isSwiftUIHostingView(contentView) else { return contentView }
        var candidate = contentView.superview
        while let view = candidate, isSwiftUIHostingView(view) {
            candidate = view.superview
        }
        return candidate ?? contentView
    }

    private func layoutHostingView(
        _ host: NSView,
        in contentView: NSView,
        overlaySuperview: NSView,
        size: CGSize
    ) {
        let inset = UpdatePromptWindowEligibility.edgeInset
        let contentRect = overlaySuperview === contentView
            ? contentView.bounds
            : contentView.convert(contentView.bounds, to: overlaySuperview)
        let originX = contentRect.maxX - inset - size.width
        let originY = overlaySuperview.isFlipped
            ? contentRect.maxY - inset - size.height
            : contentRect.minY + inset
        host.frame = NSRect(
            x: originX,
            y: originY,
            width: size.width,
            height: size.height
        )
    }

    private func installContentFrameObserver(for contentView: NSView) {
        clearContentFrameObserver()
        contentFrameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshAttachment()
            }
        }
    }

    private func clearContentFrameObserver() {
        if let contentFrameObserver {
            NotificationCenter.default.removeObserver(contentFrameObserver)
            self.contentFrameObserver = nil
        }
    }

    private func installWindowObservationsIfNeeded(for window: NSWindow) {
        if windowObservationTarget === window,
           visibilityObservation != nil,
           contentViewObservation != nil {
            return
        }
        clearWindowObservations()
        windowObservationTarget = window
        visibilityObservation = window.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.refreshAttachment()
            }
        }
        contentViewObservation = window.observe(\.contentView, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.refreshAttachment()
            }
        }
    }

    private func clearWindowObservations() {
        visibilityObservation?.invalidate()
        visibilityObservation = nil
        contentViewObservation?.invalidate()
        contentViewObservation = nil
        windowObservationTarget = nil
    }

    private func detachHostingView() {
        clearContentFrameObserver()
        if let hostingView {
            hostingView.onWindowLost = nil
            if hostingView.superview != nil {
                hostingView.removeFromSuperview()
            }
        }
        hostingView = nil
        attachedWindow = nil
        attachedContentView = nil
        attachedGeneration = nil
        mountedHostSize = .zero
        activeMountToken = nil
    }

    private func refreshAttachment(skippingWindowID: ObjectIdentifier? = nil) {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if let skippingWindowID,
           windowObservationTarget.map(ObjectIdentifier.init) == skippingWindowID {
            clearWindowObservations()
        }
        guard currentRequest != nil else {
            detachHostingView()
            return
        }
        attemptPresentation(skippingWindowID: skippingWindowID)
    }

    private func handleApplicationInactive() {
        detachHostingView()
        clearWindowObservations()
        if currentRequest != nil {
            scheduleDeferredRetry()
        }
    }

    private func scheduleDeferredRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.retryTask = nil
            self?.refreshAttachment()
        }
    }

    private func cancelDeferredRetry() {
        retryTask?.cancel()
        retryTask = nil
    }

    private func installObservers() {
        let notificationNames: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didResignMainNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willBeginSheetNotification,
            NSWindow.didEndSheetNotification,
            NSWindow.didResizeNotification
        ]
        for name in notificationNames {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let name = note.name
                let skippingWindowID: ObjectIdentifier?
                if Self.windowSkipsAttachmentOnNotification(name),
                   let object = note.object as AnyObject? {
                    skippingWindowID = ObjectIdentifier(object)
                } else {
                    skippingWindowID = nil
                }
                let isApplicationInactive = name == NSApplication.didResignActiveNotification
                    || name == NSApplication.didHideNotification
                MainActor.assumeIsolated {
                    if isApplicationInactive {
                        self?.handleApplicationInactive()
                    } else {
                        self?.refreshAttachment(skippingWindowID: skippingWindowID)
                    }
                }
            }
            windowObservers.append(observer)
        }

        let spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshAttachment()
            }
        }
        workspaceObservers.append(spaceObserver)
    }

    private nonisolated static func windowSkipsAttachmentOnNotification(_ name: Notification.Name) -> Bool {
        name == NSWindow.willCloseNotification
            || name == NSWindow.willBeginSheetNotification
            || name == NSWindow.didResignKeyNotification
            || name == NSWindow.didResignMainNotification
            || name == NSWindow.didMiniaturizeNotification
    }
}
