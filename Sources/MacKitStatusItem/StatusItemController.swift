import AppKit
import MacKitCore

extension MenuTriState {
    public var controlState: NSControl.StateValue {
        switch self {
        case .on: return .on
        case .off: return .off
        case .mixed: return .mixed
        }
    }
}

/// 一条由应用注入的右键菜单命令。库不预置「设置 / 检查更新 / 退出」。
@MainActor
public struct StatusItemCommand {
    public var title: String
    public var keyEquivalent: String
    public var isSeparator: Bool
    public var standardSlot: StandardMenuSlot?
    public var action: () -> Void
    public var state: () -> NSControl.StateValue

    public init(
        title: String,
        keyEquivalent: String = "",
        standardSlot: StandardMenuSlot? = nil,
        action: @escaping () -> Void,
        state: @escaping () -> NSControl.StateValue = { .off }
    ) {
        self.title = title
        self.keyEquivalent = keyEquivalent
        self.isSeparator = false
        self.standardSlot = standardSlot
        self.action = action
        self.state = state
    }

    public static func separator() -> StatusItemCommand {
        StatusItemCommand(
            title: "",
            keyEquivalent: "",
            isSeparator: true,
            standardSlot: nil,
            action: {},
            state: { .off }
        )
    }

    private init(
        title: String,
        keyEquivalent: String,
        isSeparator: Bool,
        standardSlot: StandardMenuSlot?,
        action: @escaping () -> Void,
        state: @escaping () -> NSControl.StateValue
    ) {
        self.title = title
        self.keyEquivalent = keyEquivalent
        self.isSeparator = isSeparator
        self.standardSlot = standardSlot
        self.action = action
        self.state = state
    }
}

/// 状态项外壳：左键做事、右键出菜单。禁止把菜单赋给左键。
@MainActor
public final class StatusItemController: NSObject {
    public let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var commands: [StatusItemCommand]
    private let onPrimaryAction: () -> Void
    /// When `true` (default), clicking the status item in a `.regular` app suppresses
    /// automatic app activation / main-window ordering so opening a nonactivating menu bar
    /// panel or right-click menu does not drag the app's background main window to the front.
    public var preventsAppActivationOnClick: Bool
    nonisolated(unsafe) private var mouseDownMonitor: Any?

    public var isIconVisible: Bool {
        get { statusItem.isVisible }
        set { statusItem.isVisible = newValue }
    }

    public init(
        commands: [StatusItemCommand],
        preventsAppActivationOnClick: Bool = true,
        onPrimaryAction: @escaping () -> Void
    ) {
        self.commands = commands
        self.preventsAppActivationOnClick = preventsAppActivationOnClick
        self.onPrimaryAction = onPrimaryAction
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        rebuildMenu()
        configureButton()
        installMouseDownMonitor()
    }

    deinit {
        if let monitor = mouseDownMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    public func setCommands(_ commands: [StatusItemCommand]) {
        self.commands = commands
        rebuildMenu()
    }

    public func menuSnapshot() -> StandardMenuSnapshot {
        var slots: Set<StandardMenuSlot> = []
        var titles: [StandardMenuSlot: String] = [:]
        var customCount = 0

        for command in commands where !command.isSeparator {
            if let slot = command.standardSlot {
                slots.insert(slot)
                titles[slot] = command.title
            } else {
                customCount += 1
            }
        }

        return StandardMenuSnapshot(
            presentSlots: slots,
            titles: titles,
            customCommandCount: customCount
        )
    }

    public func setTemplateImage(_ image: NSImage, accessibilityLabel: String) {
        guard let button = statusItem.button else { return }
        image.isTemplate = true
        button.image = image
        button.image?.isTemplate = true
        button.setAccessibilityLabel(accessibilityLabel)
    }

    public func buttonScreenFrame() -> NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let kit = KitRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
        let screens = NSScreen.screens.map { KitRect(x: $0.frame.minX, y: $0.frame.minY, width: $0.frame.width, height: $0.frame.height) }
        guard MenuBarAnchorPolicy.isMenuBarAnchor(kit, screens: screens) else { return nil }
        return frame
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.imageScaling = .scaleProportionallyDown
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.focusRingType = .none
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        for (index, command) in commands.enumerated() {
            if command.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: command.title, action: #selector(runCommand(_:)), keyEquivalent: command.keyEquivalent)
            item.target = self
            item.tag = index
            item.state = command.state()
            menu.addItem(item)
        }
    }

    private func installMouseDownMonitor() {
        mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if self.shouldPreventWindowOrdering(for: event) {
                NSApp.preventWindowOrdering()
            }
            return event
        }
    }

    internal func shouldPreventWindowOrdering(for event: NSEvent) -> Bool {
        guard preventsAppActivationOnClick,
              NSApp.activationPolicy() == .regular,
              let buttonWindow = statusItem.button?.window,
              event.window === buttonWindow else {
            return false
        }
        return true
    }

    @objc
    private func handleClick(_ sender: Any?) {
        if preventsAppActivationOnClick && NSApp.activationPolicy() == .regular {
            NSApp.preventWindowOrdering()
        }
        guard let event = NSApp.currentEvent else {
            onPrimaryAction()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            rebuildMenu()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            onPrimaryAction()
        }
    }

    @objc
    private func runCommand(_ sender: NSMenuItem) {
        let index = sender.tag
        guard commands.indices.contains(index), !commands[index].isSeparator else { return }
        commands[index].action()
    }
}
