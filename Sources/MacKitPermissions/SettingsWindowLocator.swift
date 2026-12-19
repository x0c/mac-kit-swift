import AppKit
import CoreGraphics
import Foundation

/// Vertical alignment of the floating permission guide relative to its anchor window.
public enum PermissionGuideVerticalAlignment: Sendable, Equatable {
    /// Aligns the top edge of the guide with the top edge of the anchor window.
    case top
    /// Vertically centers the guide along the anchor window.
    case center
}

/// Pure geometry helper for placing the floating permission guide window beside System Settings.
public enum PermissionGuidePlacement: Sendable {
    public static let defaultGap: CGFloat = 16

    /// Computes the AppKit frame (bottom-left origin) for the floating guide panel.
    ///
    /// Placement strategy:
    /// 1. When `settingsFrame` is absent or empty, centers the guide inside `visibleFrame`.
    /// 2. Places the guide to the right of `settingsFrame` with `gap` spacing if it fits within `visibleFrame`.
    /// 3. Falls back to the left of `settingsFrame` with `gap` spacing if it fits within `visibleFrame`.
    /// 4. If neither side fits cleanly, chooses the side with more horizontal room and clamps inside `visibleFrame`.
    public static func frame(
        guideSize: CGSize,
        settingsFrame: CGRect?,
        visibleFrame: CGRect,
        gap: CGFloat = defaultGap,
        verticalAlignment: PermissionGuideVerticalAlignment = .top
    ) -> CGRect {
        let size = CGSize(
            width: max(1, guideSize.width),
            height: max(1, guideSize.height)
        )

        guard let settingsFrame, settingsFrame.width > 0, settingsFrame.height > 0 else {
            let centeredOrigin = CGPoint(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.midY - size.height / 2
            )
            return clamp(
                origin: centeredOrigin,
                size: size,
                visibleFrame: visibleFrame
            )
        }

        let rightX = settingsFrame.maxX + gap
        let leftX = settingsFrame.minX - gap - size.width

        let chosenX: CGFloat
        if rightX + size.width <= visibleFrame.maxX {
            chosenX = rightX
        } else if leftX >= visibleFrame.minX {
            chosenX = leftX
        } else {
            let rightSpace = visibleFrame.maxX - settingsFrame.maxX
            let leftSpace = settingsFrame.minX - visibleFrame.minX
            chosenX = rightSpace >= leftSpace ? rightX : leftX
        }

        let preferredY: CGFloat
        switch verticalAlignment {
        case .top:
            // Align the top of the guide with the top of System Settings (AppKit coordinates grow upward).
            preferredY = settingsFrame.maxY - size.height
        case .center:
            preferredY = settingsFrame.midY - size.height / 2
        }

        return clamp(
            origin: CGPoint(x: chosenX, y: preferredY),
            size: size,
            visibleFrame: visibleFrame
        )
    }

    private static func clamp(origin: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGRect {
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - size.width)
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - size.height)
        let x = min(max(origin.x, visibleFrame.minX), maxX)
        let y = min(max(origin.y, visibleFrame.minY), maxY)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

/// Active window state detected for macOS System Settings and its child authorization/file-picker dialogs.
public enum SystemSettingsWindowKind: Sendable, Equatable {
    case none
    case mainSettings
    case settingsSheet
    case authenticationPrompt
    case filePicker
}

/// Snapshot of the currently visible System Settings window hierarchy in AppKit screen coordinates.
public struct SystemSettingsWindowSnapshot: Sendable, Equatable {
    public let kind: SystemSettingsWindowKind
    public let settingsFrame: CGRect?
    public let sheetFrame: CGRect?
    public let filePickerFrame: CGRect?
    public let isAuthPromptVisible: Bool
    public let isSystemSettingsRunning: Bool

    public init(
        kind: SystemSettingsWindowKind,
        settingsFrame: CGRect?,
        sheetFrame: CGRect? = nil,
        filePickerFrame: CGRect?,
        isAuthPromptVisible: Bool,
        isSystemSettingsRunning: Bool
    ) {
        self.kind = kind
        self.settingsFrame = settingsFrame
        self.sheetFrame = sheetFrame
        self.filePickerFrame = filePickerFrame
        self.isAuthPromptVisible = isAuthPromptVisible
        self.isSystemSettingsRunning = isSystemSettingsRunning
    }

    /// Preferred anchor window frame for docking the floating permission guide.
    /// Follows the open-file picker or modal sheet when active, falling back to the main System Settings window.
    public var anchorFrame: CGRect? {
        filePickerFrame ?? sheetFrame ?? settingsFrame
    }

    public static let empty = SystemSettingsWindowSnapshot(
        kind: .none,
        settingsFrame: nil,
        filePickerFrame: nil,
        isAuthPromptVisible: false,
        isSystemSettingsRunning: false
    )
}

/// Normalized window-server entry extracted from `CGWindowListCopyWindowInfo` for deterministic analysis & testing.
public struct WindowServerEntry: Sendable, Equatable {
    public let ownerPID: Int32
    public let ownerName: String?
    public let windowName: String?
    public let layer: Int
    public let cgBounds: CGRect

    public init(
        ownerPID: Int32,
        ownerName: String?,
        windowName: String? = nil,
        layer: Int,
        cgBounds: CGRect
    ) {
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.windowName = windowName
        self.layer = layer
        self.cgBounds = cgBounds
    }
}

/// Locates the active macOS System Settings window and its child dialogs in AppKit screen coordinates.
public struct SettingsWindowLocator: Sendable {
    public static let systemSettingsBundleIdentifier = "com.apple.systempreferences"
    public static let openAndSavePanelBundleIdentifier = "com.apple.appkit.xpc.openAndSavePanelService"
    public static let authAgentBundleIdentifiers: Set<String> = [
        "com.apple.SecurityAgent",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.coreservices.uiagent"
    ]

    private static let fallbackOwnerNames: Set<String> = [
        "System Settings",
        "System Preferences",
        "系统设置",
        "系统偏好设置"
    ]

    private static let openPanelOwnerHints: [String] = [
        "openAndSavePanelService",
        "Open and Save Panel"
    ]

    private static let authOwnerHints: [String] = [
        "SecurityAgent",
        "LocalAuthentication",
        "CoreServicesUIAgent"
    ]

    public init() {}

    /// Converts a CoreGraphics global display rect (top-left origin on primary display)
    /// into an AppKit global screen rect (bottom-left origin on primary display).
    public static func convertCGToAppKit(_ cgRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: cgRect.origin.x,
            y: primaryScreenHeight - cgRect.origin.y - cgRect.size.height,
            width: cgRect.size.width,
            height: cgRect.size.height
        )
    }

    /// Pure analyzer converting window-server entries into a `SystemSettingsWindowSnapshot`.
    public static func analyze(
        entries: [WindowServerEntry],
        settingsPIDs: Set<Int32>,
        openPanelPIDs: Set<Int32>,
        authPIDs: Set<Int32>,
        primaryScreenHeight: CGFloat
    ) -> SystemSettingsWindowSnapshot {
        var settingsWindows: [CGRect] = []
        var filePickerFrame: CGRect?
        var isAuthPromptVisible = false

        for entry in entries {
            let bounds = entry.cgBounds
            guard bounds.width >= 160, bounds.height >= 80 else { continue }

            let ownerName = entry.ownerName ?? ""
            let isAuthProcess = authPIDs.contains(entry.ownerPID)
                || authOwnerHints.contains(where: { ownerName.localizedCaseInsensitiveContains($0) })
            if isAuthProcess, entry.layer >= 0, bounds.width >= 200, bounds.height >= 100 {
                isAuthPromptVisible = true
                continue
            }

            let isOpenPanelProcess = openPanelPIDs.contains(entry.ownerPID)
                || openPanelOwnerHints.contains(where: { ownerName.localizedCaseInsensitiveContains($0) })
            if isOpenPanelProcess, entry.layer >= 0, entry.layer <= 10, bounds.width >= 300, bounds.height >= 240 {
                if filePickerFrame == nil {
                    filePickerFrame = convertCGToAppKit(bounds, primaryScreenHeight: primaryScreenHeight)
                }
                continue
            }

            guard entry.layer == 0, bounds.width >= 200, bounds.height >= 200 else {
                continue
            }

            let matchesPID = settingsPIDs.contains(entry.ownerPID)
            let matchesName = fallbackOwnerNames.contains(ownerName)
            if matchesPID || matchesName {
                let appKitRect = convertCGToAppKit(bounds, primaryScreenHeight: primaryScreenHeight)
                settingsWindows.append(appKitRect)
            }
        }

        // When System Settings presents a modal confirmation sheet (e.g. macOS 27.3+ "Override System Protections"
        // sheet) under its own owner name, two layer-0 windows exist (frontmost is the sheet, next is Settings).
        let primarySettingsFrame: CGRect?
        var sheetFrame: CGRect?
        if settingsWindows.count >= 2, filePickerFrame == nil {
            let first = settingsWindows[0]
            let second = settingsWindows[1]
            let sizeDiffers = abs(first.width - second.width) > 24 || abs(first.height - second.height) > 24
            if sizeDiffers, first.width >= 300, first.height >= 200 {
                sheetFrame = first
                primarySettingsFrame = second
            } else {
                primarySettingsFrame = first
            }
        } else {
            primarySettingsFrame = settingsWindows.first
        }

        let isRunning = !settingsPIDs.isEmpty || primarySettingsFrame != nil
        let kind: SystemSettingsWindowKind
        if filePickerFrame != nil, isRunning {
            kind = .filePicker
        } else if isAuthPromptVisible, primarySettingsFrame != nil {
            kind = .authenticationPrompt
        } else if sheetFrame != nil, isRunning {
            kind = .settingsSheet
        } else if primarySettingsFrame != nil {
            kind = .mainSettings
        } else {
            kind = .none
        }

        return SystemSettingsWindowSnapshot(
            kind: kind,
            settingsFrame: primarySettingsFrame,
            sheetFrame: isRunning ? sheetFrame : nil,
            filePickerFrame: isRunning ? filePickerFrame : nil,
            isAuthPromptVisible: isAuthPromptVisible && isRunning,
            isSystemSettingsRunning: isRunning
        )
    }

    /// Inspects the live macOS window server for System Settings, Touch ID/password auth prompts,
    /// and the `+` file-picker sheet.
    @MainActor
    public func inspectActiveSystemSettings() -> SystemSettingsWindowSnapshot {
        guard let primaryScreenHeight = NSScreen.screens.first?.frame.height else {
            return .empty
        }

        let settingsPIDs = Set(
            NSRunningApplication
                .runningApplications(withBundleIdentifier: Self.systemSettingsBundleIdentifier)
                .map(\.processIdentifier)
        )
        let openPanelPIDs = Set(
            NSRunningApplication
                .runningApplications(withBundleIdentifier: Self.openAndSavePanelBundleIdentifier)
                .map(\.processIdentifier)
        )
        let authPIDs = Set(
            Self.authAgentBundleIdentifiers.flatMap { bundleID in
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier)
            }
        )

        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return .empty
        }

        var entries: [WindowServerEntry] = []
        entries.reserveCapacity(rawList.count)
        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict)
            else {
                continue
            }
            let ownerName = entry[kCGWindowOwnerName as String] as? String
            let windowName = entry[kCGWindowName as String] as? String
            entries.append(
                WindowServerEntry(
                    ownerPID: ownerPID,
                    ownerName: ownerName,
                    windowName: windowName,
                    layer: layer,
                    cgBounds: cgRect
                )
            )
        }

        return Self.analyze(
            entries: entries,
            settingsPIDs: settingsPIDs,
            openPanelPIDs: openPanelPIDs,
            authPIDs: authPIDs,
            primaryScreenHeight: primaryScreenHeight
        )
    }

    /// Returns the frontmost visible System Settings window frame in AppKit coordinates, if open.
    @MainActor
    public func activeSystemSettingsFrame() -> CGRect? {
        inspectActiveSystemSettings().settingsFrame
    }
}
