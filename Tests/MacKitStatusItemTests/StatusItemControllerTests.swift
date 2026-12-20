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
        if #available(macOS 27.0, *) {
            #expect(controller.statusItem.expandedInterfaceDelegate != nil)
            #expect(controller.statusItem.button?.action == nil)
            #expect(controller.statusItem.button?.target == nil)
        }
    }

    @Test("Allows opting out of activation prevention")
    func allowsOptingOut() {
        _ = NSApplication.shared
        let controller = StatusItemController(commands: [], preventsAppActivationOnClick: false) {}
        #expect(controller.preventsAppActivationOnClick == false)
        #expect(controller.statusItem.button?.action != nil)
        if #available(macOS 27.0, *) {
            #expect(controller.statusItem.expandedInterfaceDelegate == nil)
        }
    }

    @Test("Supports custom status item length")
    func supportsCustomLength() {
        _ = NSApplication.shared
        let controller = StatusItemController(commands: [], length: NSStatusItem.squareLength) {}
        #expect(controller.statusItem.length == NSStatusItem.squareLength)
    }

    @Test("Detects secondary click from right mouse, pressed buttons, or control modifier")
    func secondaryClickMatrix() {
        #expect(StatusItemController.isSecondaryClick(eventType: .rightMouseDown, modifierFlags: [], pressedMouseButtons: 0) == true)
        #expect(StatusItemController.isSecondaryClick(eventType: .rightMouseUp, modifierFlags: [], pressedMouseButtons: 0) == true)
        #expect(StatusItemController.isSecondaryClick(eventType: .leftMouseDown, modifierFlags: [], pressedMouseButtons: 1 << 1) == true)
        #expect(StatusItemController.isSecondaryClick(eventType: .leftMouseDown, modifierFlags: [.control], pressedMouseButtons: 0) == true)
        #expect(StatusItemController.isSecondaryClick(eventType: .leftMouseUp, modifierFlags: [], pressedMouseButtons: 1) == false)
        #expect(StatusItemController.isSecondaryClick(eventType: nil, modifierFlags: [], pressedMouseButtons: 0) == false)
    }

    @Test("Dynamic commandsProvider refreshes commands on demand")
    func commandsProviderHook() {
        _ = NSApplication.shared
        let controller = StatusItemController(commands: []) {}
        var called = false
        controller.commandsProvider = {
            called = true
            return [StatusItemCommand(title: "Dynamic", action: {})]
        }
        #expect(controller.commandsProvider?().count == 1)
        #expect(called == true)
    }
}
