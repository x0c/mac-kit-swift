import AppKit
@testable import MacKitStatusItem
import Testing

@Suite("StatusItemController")
@MainActor
struct StatusItemControllerTests {
    @Test("Defaults to preventing app activation on status item click")
    func defaultsToPreventingActivation() {
        _ = NSApplication.shared
        let controller = StatusItemController(commands: []) {}
        #expect(controller.preventsAppActivationOnClick == true)
    }

    @Test("Allows opting out of activation prevention")
    func allowsOptingOut() {
        _ = NSApplication.shared
        let controller = StatusItemController(commands: [], preventsAppActivationOnClick: false) {}
        #expect(controller.preventsAppActivationOnClick == false)
    }
}
