import AppKit
import Foundation
import SwiftUI
import UserNotifications
import XCTest
@testable import MacKitUpdater

@MainActor
private final class TestMainWindow: NSWindow {
    var simulatedKey = true
    var simulatedMain = true
    var simulatedOcclusionVisible = true
    var simulatedMiniaturized = false
    var simulatedAttachedSheet: NSWindow?

    override var isKeyWindow: Bool { simulatedKey }
    override var isMainWindow: Bool { simulatedMain }
    override var occlusionState: NSWindow.OcclusionState {
        simulatedOcclusionVisible ? [.visible] : []
    }
    override var isMiniaturized: Bool { simulatedMiniaturized }
    override var attachedSheet: NSWindow? { simulatedAttachedSheet }
}

@MainActor
private final class TestAuxiliaryWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { [.visible] }
}

@MainActor
private final class TestPanel: NSPanel {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { [.visible] }
}

@MainActor
private final class TestEligibilityState {
    var applicationActive = true
    var windows: [NSWindow] = []
}

@MainActor
private final class TestFullScreenDetector: FullScreenDetecting {
    var isFullScreen = false
    func isPrimaryDisplayInFullScreen() -> Bool { isFullScreen }
}

@MainActor
private final class TestNotificationDriver: UpdateNotificationDriver {
    func installDelegateIfNeeded(_ delegate: any UNUserNotificationCenterDelegate) {}
    func postUpdateNotification(identifier: String, title: String, body: String) {}
    func removeDeliveredNotification(identifier: String) {}
}

@MainActor
final class InWindowUpdatePromptTests: XCTestCase {
    private func prepareApplication() {
        let app = NSApplication.shared
        if app.activationPolicy() != .prohibited {
            app.setActivationPolicy(.prohibited)
        }
    }

    private func makeWindow(width: CGFloat = 710, height: CGFloat = 501) -> TestMainWindow {
        prepareApplication()
        let window = TestMainWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        window.orderFront(nil)
        return window
    }

    private func makeController(
        state: TestEligibilityState,
        fullScreenDetector: TestFullScreenDetector = TestFullScreenDetector()
    ) -> UpdatePromptPanelController {
        UpdatePromptPanelController(
            applicationActiveProvider: { state.applicationActive },
            windowCandidatesProvider: { state.windows },
            slotRegistry: UpdateToastSlotRegistry(
                directoryURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("MacKitInWindowTests-\(UUID().uuidString)", isDirectory: true)
            ),
            fullScreenDetector: fullScreenDetector,
            appIconProvider: { NSImage(size: NSSize(width: 42, height: 42)) },
            primaryVisibleFrameProvider: { CGRect(x: 0, y: 0, width: 1440, height: 900) },
            reduceMotionProvider: { true }
        )
    }

    private func hostingView(in window: NSWindow) -> UpdatePromptHostingView<UpdatePromptCardView>? {
        if let direct = window.contentView?.subviews
            .compactMap({ $0 as? UpdatePromptHostingView<UpdatePromptCardView> })
            .first {
            return direct
        }
        return window.contentView?.superview?.subviews
            .compactMap { $0 as? UpdatePromptHostingView<UpdatePromptCardView> }
            .first
    }

    private func info(_ version: String = "1.2.0", build: String = "49", summary: String? = "Bug fixes.") -> UpdatePromptInfo {
        UpdatePromptInfo(
            appDisplayName: "Sample",
            currentVersion: "1.1.0",
            targetDisplayVersion: version,
            targetBuildVersion: build,
            summary: summary
        )
    }

    private func post(_ name: Notification.Name, object: Any? = nil) {
        NotificationCenter.default.post(name: name, object: object)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private func assertBottomTrailing(
        _ window: NSWindow,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let content = window.contentView,
              let host = hostingView(in: window),
              let hostSuperview = host.superview
        else {
            XCTFail("Expected hosting view in window content", file: file, line: line)
            return
        }
        content.layoutSubtreeIfNeeded()
        let inset = UpdatePromptWindowEligibility.edgeInset
        let contentRect = hostSuperview === content
            ? content.bounds
            : content.convert(content.bounds, to: hostSuperview)
        XCTAssertTrue(
            hostSuperview === content || hostSuperview === content.superview,
            "Hosting view must live in the content view or its common superview",
            file: file,
            line: line
        )
        XCTAssertEqual(host.window, window, file: file, line: line)
        XCTAssertGreaterThanOrEqual(host.frame.minX, contentRect.minX - 1, file: file, line: line)
        XCTAssertGreaterThanOrEqual(host.frame.minY, contentRect.minY - 1, file: file, line: line)
        XCTAssertLessThanOrEqual(host.frame.maxX, contentRect.maxX + 1, file: file, line: line)
        XCTAssertLessThanOrEqual(host.frame.maxY, contentRect.maxY + 1, file: file, line: line)
        XCTAssertEqual(host.frame.maxX, contentRect.maxX - inset, accuracy: 1.5, file: file, line: line)
        if hostSuperview.isFlipped {
            XCTAssertEqual(host.frame.maxY, contentRect.maxY - inset, accuracy: 1.5, file: file, line: line)
        } else {
            XCTAssertEqual(host.frame.minY, contentRect.minY + inset, accuracy: 1.5, file: file, line: line)
        }
        XCTAssertLessThan(host.frame.width, contentRect.width, file: file, line: line)
    }

    private func assertNoHostingViews(in window: NSWindow, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(
            hostingView(in: window),
            "Unexpected hosting view in \(window)",
            file: file,
            line: line
        )
    }

    func testEligibilityRequiresActiveVisibleStandardMainWindowWithoutSheetOrMinimization() {
        let base: [Bool] = [true, true, true, true, false, false, true, true]
        func evaluate(_ values: [Bool]) -> Bool {
            UpdatePromptWindowEligibility.canShow(
                applicationActive: values[0],
                windowIsStandardMainWindow: values[1],
                windowIsVisible: values[2],
                windowOcclusionVisible: values[3],
                windowIsMiniaturized: values[4],
                windowHasSheet: values[5],
                windowIsKey: values[6],
                windowIsMain: values[7]
            )
        }
        XCTAssertTrue(evaluate(base))
        for index in base.indices {
            var values = base
            values[index].toggle()
            XCTAssertFalse(evaluate(values), "Failed index \(index)")
        }
        var mini = base
        mini[4] = true
        XCTAssertFalse(evaluate(mini))
        var sheet = base
        sheet[5] = true
        XCTAssertFalse(evaluate(sheet))

        prepareApplication()
        let window = makeWindow()
        defer { window.close() }
        XCTAssertTrue(UpdatePromptWindowEligibility.isStandardMainWindow(window))
        XCTAssertTrue(UpdatePromptWindowEligibility.canShow(window: window, applicationActive: true))
        XCTAssertFalse(UpdatePromptWindowEligibility.canShow(window: window, applicationActive: false))

        let borderless = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        borderless.isReleasedWhenClosed = false
        defer { borderless.close() }
        XCTAssertFalse(UpdatePromptWindowEligibility.isStandardMainWindow(borderless))

        let utility = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        utility.isReleasedWhenClosed = false
        defer { utility.close() }
        XCTAssertFalse(UpdatePromptWindowEligibility.isStandardMainWindow(utility))

        let panel = TestPanel(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        XCTAssertFalse(UpdatePromptWindowEligibility.isStandardMainWindow(panel))

        let settings = TestAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        settings.isReleasedWhenClosed = false
        settings.identifier = NSUserInterfaceItemIdentifier("settings-AppWindow-1")
        defer { settings.close() }
        XCTAssertFalse(UpdatePromptWindowEligibility.isStandardMainWindow(settings))

        let auxiliaryBehavior = TestAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        auxiliaryBehavior.isReleasedWhenClosed = false
        auxiliaryBehavior.collectionBehavior = [.auxiliary]
        defer { auxiliaryBehavior.close() }
        XCTAssertFalse(UpdatePromptWindowEligibility.isStandardMainWindow(auxiliaryBehavior))
    }

    func testMeasuredCardCannotOverflowEvenWhenHostMeetsMinimumSize() {
        let host = CGSize(width: 388, height: 180)
        XCTAssertTrue(UpdatePromptPanelController.fits(CGSize(width: 380, height: 172), in: host))
        XCTAssertFalse(UpdatePromptPanelController.fits(CGSize(width: 381, height: 172), in: host))
        XCTAssertFalse(UpdatePromptPanelController.fits(CGSize(width: 380, height: 173), in: host))
    }

    func testPresentsInsideWindowBottomTrailingAndHandlesResizeWithoutCreatingWindows() {
        let app = NSApplication.shared
        let window = makeWindow()
        defer { window.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }

        let windowsBefore = Set(app.windows.map(ObjectIdentifier.init))
        var updates = 0
        var dismissals = 0
        controller.present(
            info(summary: "Faster startup with lower memory use and several additional release note details that wrap onto a second line."),
            deferDuringFullScreen: true,
            onUpdate: { updates += 1 },
            onDismiss: { dismissals += 1 }
        )
        XCTAssertTrue(controller.isVisible)
        XCTAssertNotNil(hostingView(in: window))
        assertBottomTrailing(window)
        XCTAssertEqual(Set(app.windows.map(ObjectIdentifier.init)), windowsBefore)

        for (width, height) in [(388.0, 180.0), (520.0, 375.0), (1110.0, 722.0), (550.0, 393.0), (1280.0, 820.0), (710.0, 501.0)] {
            window.setContentSize(NSSize(width: width, height: height))
            post(NSWindow.didResizeNotification, object: window)
            XCTAssertTrue(controller.isVisible, "Expected card to remain visible at \(width)x\(height)")
            assertBottomTrailing(window)
            XCTAssertEqual(Set(app.windows.map(ObjectIdentifier.init)), windowsBefore)
        }

        window.setContentSize(NSSize(width: 330, height: 150))
        post(NSWindow.didResizeNotification, object: window)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        XCTAssertEqual(updates + dismissals, 0)

        window.setContentSize(NSSize(width: 710, height: 501))
        post(NSWindow.didResizeNotification, object: window)
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(window)
        XCTAssertEqual(updates + dismissals, 0)

        controller.dismiss(animated: false)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
    }

    func testDefersUntilEligibleAndNeverUsesAuxiliaryWindowsOrScreenFallback() {
        let app = NSApplication.shared
        let main = makeWindow()
        defer { main.close() }
        let auxiliary = TestAuxiliaryWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: 700, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        auxiliary.isReleasedWhenClosed = false
        auxiliary.identifier = NSUserInterfaceItemIdentifier("settings-AppWindow-1")
        defer { auxiliary.close() }

        let state = TestEligibilityState()
        state.applicationActive = false
        state.windows = [auxiliary, main]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }
        let windowsBefore = Set(app.windows.map(ObjectIdentifier.init))

        let request = info()
        controller.present(request, deferDuringFullScreen: true, onUpdate: {}, onDismiss: {})
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: main)
        assertNoHostingViews(in: auxiliary)
        XCTAssertEqual(Set(app.windows.map(ObjectIdentifier.init)), windowsBefore)

        // Even with the app active, an auxiliary Settings window must never be selected.
        state.applicationActive = true
        state.windows = [auxiliary]
        post(NSWindow.didBecomeKeyNotification, object: auxiliary)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: auxiliary)

        // The eligible normal main window receives the card once it becomes key/main and visible.
        state.windows = [auxiliary, main]
        post(NSWindow.didBecomeKeyNotification, object: main)
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(main)
        assertNoHostingViews(in: auxiliary)
        XCTAssertEqual(Set(app.windows.map(ObjectIdentifier.init)), windowsBefore)
    }

    func testDetachesOnResignMinimizeHideCloseAndReattachesWithPendingRequest() {
        let window = makeWindow()
        defer { window.close() }
        let secondWindow = makeWindow()
        defer { secondWindow.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }

        var updates = 0
        var dismissals = 0
        controller.present(
            info(),
            deferDuringFullScreen: true,
            onUpdate: { updates += 1 },
            onDismiss: { dismissals += 1 }
        )
        XCTAssertTrue(controller.isVisible)

        // Resign key/main.
        window.simulatedKey = false
        window.simulatedMain = false
        post(NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        XCTAssertEqual(updates + dismissals, 0)

        window.simulatedKey = true
        window.simulatedMain = true
        post(NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(controller.isVisible)

        // Minimize.
        window.simulatedMiniaturized = true
        post(NSWindow.didMiniaturizeNotification, object: window)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        window.simulatedMiniaturized = false
        post(NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertTrue(controller.isVisible)

        // Occluded/hidden window.
        window.simulatedOcclusionVisible = false
        post(NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        window.simulatedOcclusionVisible = true
        post(NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertTrue(controller.isVisible)

        // Sheet attached.
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        window.simulatedAttachedSheet = sheet
        post(NSWindow.willBeginSheetNotification, object: window)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        window.simulatedAttachedSheet = nil
        post(NSWindow.didEndSheetNotification, object: window)
        XCTAssertTrue(controller.isVisible)

        // App resigns active / hides.
        state.applicationActive = false
        post(NSApplication.didResignActiveNotification)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        state.applicationActive = true
        post(NSApplication.didBecomeActiveNotification)
        XCTAssertTrue(controller.isVisible)

        state.applicationActive = false
        post(NSApplication.didHideNotification)
        XCTAssertFalse(controller.isVisible)
        state.applicationActive = true
        post(NSApplication.didUnhideNotification)
        XCTAssertTrue(controller.isVisible)

        // Closing the owner detaches while preserving the pending request.
        window.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertFalse(window.isVisible, "window close should hide window")
        XCTAssertFalse(UpdatePromptWindowEligibility.canShow(window: window, applicationActive: true), "closed window should be ineligible")
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        XCTAssertEqual(updates + dismissals, 0)

        state.windows = [secondWindow]
        post(NSWindow.didBecomeKeyNotification, object: secondWindow)
        XCTAssertTrue(controller.isVisible)
        XCTAssertNotNil(hostingView(in: secondWindow))
        XCTAssertEqual(updates + dismissals, 0)

        // Hiding the window via orderOut publishes no NSWindow notification; KVO on
        // isVisible must still detach and reattach when shown again.
        secondWindow.orderOut(nil)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: secondWindow)
        secondWindow.orderFront(nil)
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(secondWindow)
        XCTAssertEqual(updates + dismissals, 0)
    }

    func testReplacedAndDismissedCardActionsCannotFireStaleCallbacks() {
        let window = makeWindow()
        defer { window.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }

        var oldUpdates = 0
        var oldDismissals = 0
        var newUpdates = 0
        var newDismissals = 0

        controller.present(
            info("1.2.0", build: "49"),
            deferDuringFullScreen: true,
            onUpdate: { oldUpdates += 1 },
            onDismiss: { oldDismissals += 1 }
        )
        guard let firstHost = hostingView(in: window) else {
            return XCTFail("Expected first hosting view")
        }
        let firstCard = firstHost.rootView

        controller.present(
            info("1.3.0", build: "50"),
            deferDuringFullScreen: true,
            onUpdate: { newUpdates += 1 },
            onDismiss: { newDismissals += 1 }
        )
        guard let secondHost = hostingView(in: window) else {
            return XCTFail("Expected second hosting view")
        }
        XCTAssertFalse(firstHost === secondHost)
        XCTAssertEqual(window.contentView?.subviews.filter { $0 is UpdatePromptHostingView<UpdatePromptCardView> }.count, 1)

        firstCard.onUpdate()
        firstCard.onLater()
        firstCard.onClose()
        XCTAssertEqual(oldUpdates + oldDismissals + newUpdates + newDismissals, 0)
        XCTAssertTrue(controller.isVisible)

        secondHost.rootView.onLater()
        XCTAssertEqual(newDismissals, 1)
        XCTAssertEqual(newUpdates, 0)
        XCTAssertEqual(oldUpdates + oldDismissals, 0)
        XCTAssertFalse(controller.isVisible)

        secondHost.rootView.onLater()
        firstCard.onUpdate()
        XCTAssertEqual(newDismissals, 1)

        controller.present(
            info("1.4.0", build: "51"),
            deferDuringFullScreen: true,
            onUpdate: { oldUpdates += 10 },
            onDismiss: { oldDismissals += 10 }
        )
        guard let thirdHost = hostingView(in: window) else {
            return XCTFail("Expected third hosting view")
        }
        secondHost.rootView.onUpdate()
        firstCard.onUpdate()
        XCTAssertEqual(oldUpdates + oldDismissals, 0)
        thirdHost.rootView.onUpdate()
        XCTAssertEqual(oldUpdates, 10)
        XCTAssertFalse(controller.isVisible)

        var detachUpdates = 0
        var detachDismissals = 0
        controller.present(
            info("1.5.0", build: "52"),
            deferDuringFullScreen: true,
            onUpdate: { detachUpdates += 1 },
            onDismiss: { detachDismissals += 1 }
        )
        guard let staleCard = hostingView(in: window)?.rootView else {
            return XCTFail("Expected mounted card before detach")
        }
        window.simulatedKey = false
        window.simulatedMain = false
        post(NSWindow.didResignKeyNotification, object: window)
        window.simulatedKey = true
        window.simulatedMain = true
        post(NSWindow.didBecomeKeyNotification, object: window)
        guard let freshCard = hostingView(in: window)?.rootView else {
            return XCTFail("Expected remounted card")
        }
        staleCard.onUpdate()
        XCTAssertEqual(detachUpdates, 0)
        XCTAssertTrue(controller.isVisible)
        freshCard.onLater()
        XCTAssertEqual(detachDismissals, 1)
        XCTAssertFalse(controller.isVisible)
    }

    func testPresentsInsideSwiftUIWindowContentView() {
        prepareApplication()
        let window = TestMainWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: 710, height: 501),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ZStack { Color.clear })
        window.orderFront(nil)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertNotNil(window.contentView?.bounds.width)

        let state = TestEligibilityState()
        state.windows = [window]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }
        let windowsBefore = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        controller.present(info(), deferDuringFullScreen: true, onUpdate: {}, onDismiss: {})
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(window)
        XCTAssertEqual(Set(NSApplication.shared.windows.map(ObjectIdentifier.init)), windowsBefore)
        XCTAssertEqual(
            window.contentView?.superview?.subviews.filter {
                $0 is UpdatePromptHostingView<UpdatePromptCardView>
            }.count,
            1
        )
        window.setContentSize(NSSize(width: 520, height: 375))
        post(NSWindow.didResizeNotification, object: window)
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(window)

        // Replacing the window's content view must move the card onto the new content root.
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 375))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(window)
        XCTAssertEqual(window.contentView?.subviews.filter { $0 is UpdatePromptHostingView<UpdatePromptCardView> }.count, 1)
    }

    func testDeinitRemovesMountedCardFromWindow() {
        let window = makeWindow()
        defer { window.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        weak var weakController: UpdatePromptPanelController?
        var controller: UpdatePromptPanelController? = makeController(state: state)
        weakController = controller
        controller?.present(info(), deferDuringFullScreen: true, onUpdate: {}, onDismiss: {})
        XCTAssertTrue(controller?.isVisible == true)
        controller = nil
        XCTAssertNil(weakController)
        assertNoHostingViews(in: window)
    }

    func testPublicInitializerRemainsSourceCompatibleAndDefersWithoutEligibleWindow() {
        let presenter: any UpdatePromptPresenting = UpdatePromptPanelController(
            slotRegistry: UpdateToastSlotRegistry(
                directoryURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("MacKitPublicInit-\(UUID().uuidString)", isDirectory: true)
            ),
            fullScreenDetector: TestFullScreenDetector(),
            bundleIdentifier: "test.in-window.public",
            appIconProvider: { NSImage(size: NSSize(width: 42, height: 42)) },
            primaryVisibleFrameProvider: { CGRect(x: 0, y: 0, width: 1440, height: 900) },
            reduceMotionProvider: { true }
        )
        presenter.present(info(), deferDuringFullScreen: true, onUpdate: {}, onDismiss: {})
        XCTAssertFalse(presenter.isVisible)
        presenter.dismiss(animated: false)
        XCTAssertFalse(presenter.isVisible)
    }

    func testCoordinatorRetainsPendingCardAcrossWindowResignAndSnoozesOnlyOnLater() {
        let window = makeWindow()
        defer { window.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }
        let suiteName = "MacKitInWindowCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let snoozeStore = UpdateSnoozeStore(defaults: defaults)
        let availability = UpdateAvailabilityState()
        let clock = Date(timeIntervalSince1970: 1_700_000_000)
        var activateCount = 0

        let coordinator = GentleUpdateReminderCoordinator(
            policy: .floatingToast(snoozeDuration: 3600, deferDuringFullScreen: false),
            availability: availability,
            notificationIdentifier: "test.in-window.update",
            appDisplayName: "Sample",
            currentVersion: "1.1.0",
            notificationDriver: TestNotificationDriver(),
            promptPresenter: controller,
            snoozeStore: snoozeStore,
            isAppActive: { state.applicationActive },
            now: { clock },
            isChinesePreferred: { false }
        )
        coordinator.onActivateUpdate = { activateCount += 1 }

        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.2.0",
            buildVersion: "49",
            summary: "Release notes.",
            userInitiated: false
        )
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(availability.availableVersion, "1.2.0")

        // Window resigning/unmounting does not snooze or clear the pending reminder.
        window.simulatedKey = false
        window.simulatedMain = false
        post(NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        XCTAssertEqual(availability.availableVersion, "1.2.0")
        XCTAssertFalse(snoozeStore.shouldSuppressPrompt(forBuildVersion: "49", now: clock))
        XCTAssertTrue(coordinator.isAwaitingUserAttention)

        window.simulatedKey = true
        window.simulatedMain = true
        post(NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(controller.isVisible)
        guard let card = hostingView(in: window)?.rootView else {
            return XCTFail("Expected mounted card")
        }
        card.onLater()
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)
        XCTAssertTrue(snoozeStore.shouldSuppressPrompt(forBuildVersion: "49", now: clock))
        XCTAssertEqual(availability.availableVersion, "1.2.0")

        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.2.0",
            buildVersion: "49",
            summary: "Release notes.",
            userInitiated: false
        )
        XCTAssertFalse(controller.isVisible)

        coordinator.processShowingUpdate(
            false,
            displayVersion: "1.2.1",
            buildVersion: "50",
            summary: "Next release.",
            userInitiated: false
        )
        XCTAssertTrue(controller.isVisible)
        hostingView(in: window)?.rootView.onUpdate()
        XCTAssertEqual(activateCount, 1)
        XCTAssertFalse(coordinator.isAwaitingUserAttention)
        XCTAssertFalse(controller.isVisible)
        coordinator.standardUserDriverWillFinishUpdateSession()
    }

    func testFullScreenDeferralReleasesWhenSpaceChanges() {
        let window = makeWindow()
        defer { window.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        let detector = TestFullScreenDetector()
        detector.isFullScreen = true
        let controller = makeController(state: state, fullScreenDetector: detector)
        defer { controller.dismiss(animated: false) }

        controller.present(info(), deferDuringFullScreen: true, onUpdate: {}, onDismiss: {})
        XCTAssertFalse(controller.isVisible)
        assertNoHostingViews(in: window)

        detector.isFullScreen = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(window)
    }

    func testAutomaticUpdateReadyMountsDownloadedCardInEligibleWindowWithoutNewWindow() {
        let window = makeWindow()
        defer { window.close() }
        let state = TestEligibilityState()
        state.windows = [window]
        let controller = makeController(state: state)
        defer { controller.dismiss(animated: false) }
        let suiteName = "MacKitInWindowAutoReadyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let snoozeStore = UpdateSnoozeStore(defaults: defaults)
        let availability = UpdateAvailabilityState()

        var activateCount = 0
        let coordinator = GentleUpdateReminderCoordinator(
            policy: .floatingToast(deferDuringFullScreen: false),
            availability: availability,
            notificationIdentifier: "test.inwindow.auto.ready",
            appDisplayName: "Corral",
            currentVersion: "1.1.3",
            notificationDriver: TestNotificationDriver(),
            promptPresenter: controller,
            snoozeStore: snoozeStore,
            isAppActive: { true },
            isChinesePreferred: { true }
        )
        coordinator.onActivateUpdate = { activateCount += 1 }

        let beforeWindows = Set((NSApp?.windows ?? []).map(ObjectIdentifier.init))
        coordinator.processAutomaticUpdateReadyToInstall(
            displayVersion: "1.1.4",
            buildVersion: "244",
            summary: "Auto-downloaded update ready."
        )
        let afterWindows = Set((NSApp?.windows ?? []).map(ObjectIdentifier.init))
        XCTAssertEqual(beforeWindows, afterWindows)
        XCTAssertTrue(controller.isVisible)
        assertBottomTrailing(window)
        guard let mounted = hostingView(in: window)?.rootView else {
            return XCTFail("Expected mounted UpdatePromptCardView")
        }
        XCTAssertEqual(mounted.info.isDownloadedReadyToInstall, true)
        XCTAssertEqual(mounted.info.targetDisplayVersion, "1.1.4")
        XCTAssertEqual(availability.availableVersion, "1.1.4")

        mounted.onUpdate()
        XCTAssertEqual(activateCount, 1)
        XCTAssertFalse(controller.isVisible)
        XCTAssertFalse(coordinator.isAwaitingUserAttention)
    }
}
