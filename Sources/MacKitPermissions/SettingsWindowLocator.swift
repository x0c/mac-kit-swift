import AppKit
import CoreGraphics
import Foundation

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
        gap: CGFloat = defaultGap
    ) -> CGRect {
        let clampedWidth = min(guideSize.width, visibleFrame.width)
        let clampedHeight = min(guideSize.height, visibleFrame.height)
        let size = CGSize(width: clampedWidth, height: clampedHeight)

        guard let settingsFrame, !settingsFrame.isEmpty else {
            let centeredX = visibleFrame.midX - size.width / 2
            let centeredY = visibleFrame.midY - size.height / 2
            return clamp(
                origin: CGPoint(x: centeredX, y: centeredY),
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

        // Align the top of the guide with the top of System Settings (AppKit coordinates grow upward).
        let preferredY = settingsFrame.maxY - size.height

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

/// Locates the active macOS System Settings window in AppKit screen coordinates.
public struct SettingsWindowLocator: Sendable {
    public static let systemSettingsBundleIdentifier = "com.apple.systempreferences"

    private static let fallbackOwnerNames: Set<String> = [
        "System Settings",
        "System Preferences",
        "系统设置",
        "系统偏好设置"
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

    /// Returns the frontmost visible System Settings window frame in AppKit coordinates, if open.
    @MainActor
    public func activeSystemSettingsFrame() -> CGRect? {
        guard let primaryScreenHeight = NSScreen.screens.first?.frame.height else {
            return nil
        }

        let settingsPIDs = Set(
            NSRunningApplication
                .runningApplications(withBundleIdentifier: Self.systemSettingsBundleIdentifier)
                .map(\.processIdentifier)
        )

        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else {
                continue
            }

            let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let ownerName = entry[kCGWindowOwnerName as String] as? String

            let matchesPID = ownerPID.map { settingsPIDs.contains($0) } ?? false
            let matchesName = ownerName.map { Self.fallbackOwnerNames.contains($0) } ?? false
            guard matchesPID || matchesName else {
                continue
            }

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width >= 200,
                  cgRect.height >= 200 else {
                continue
            }

            return Self.convertCGToAppKit(cgRect, primaryScreenHeight: primaryScreenHeight)
        }

        return nil
    }
}
