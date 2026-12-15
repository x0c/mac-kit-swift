import AppKit
import CoreGraphics
import Foundation

/// Detects whether the primary display is currently occupied by a fullscreen presentation or exclusive app,
/// so background update prompts can defer until the user returns to the regular desktop.
@MainActor
public protocol FullScreenDetecting {
    func isPrimaryDisplayInFullScreen() -> Bool
}

@MainActor
public struct SystemFullScreenDetector: FullScreenDetecting {
    private static let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Wallpaper",
        "Finder",
        "Control Center",
        "Notification Center"
    ]

    public init() {}

    public func isPrimaryDisplayInFullScreen() -> Bool {
        guard let primaryScreen = NSScreen.screens.first else {
            return false
        }

        let screenFrame = primaryScreen.frame
        let visibleFrame = primaryScreen.visibleFrame
        let ownPID = ProcessInfo.processInfo.processIdentifier

        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }

        for info in rawList {
            let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
            guard layer == 0 else { continue }

            let ownerPID = (info[kCGWindowOwnerPID as String] as? Int32) ?? 0
            if ownerPID == ownPID { continue }

            if let ownerName = info[kCGWindowOwnerName as String] as? String,
               Self.ignoredOwnerNames.contains(ownerName) {
                continue
            }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else {
                continue
            }

            if Self.isFullScreenWindowBounds(bounds, screenFrame: screenFrame, visibleFrame: visibleFrame) {
                return true
            }
        }
        return false
    }

    /// Pure geometry check: a native macOS fullscreen window spans the entire screen including the menu bar,
    /// whereas a zoomed/maximized regular desktop window stays within `visibleFrame`.
    nonisolated public static func isFullScreenWindowBounds(
        _ windowBounds: CGRect,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> Bool {
        guard screenFrame.width > 0, screenFrame.height > 0 else { return false }
        let widthRatio = windowBounds.width / screenFrame.width
        let heightRatio = windowBounds.height / screenFrame.height
        guard widthRatio >= 0.99, heightRatio >= 0.99 else {
            return false
        }
        // If menu bar + Dock take space, fullscreen windows strictly exceed visibleFrame height.
        let chromeHeight = screenFrame.height - visibleFrame.height
        if chromeHeight >= 8 {
            return windowBounds.height > visibleFrame.height + 4
        }
        return true
    }
}
