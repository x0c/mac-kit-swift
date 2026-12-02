import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation

/// Authorization state for a macOS system permission.
public enum MacPermissionStatus: String, Sendable, Equatable {
    case granted
    case denied
    case notDetermined
    case unknown

    /// Returns `true` only when the permission is actively granted.
    public var isGranted: Bool {
        self == .granted
    }
}

/// Supported macOS privacy permissions that can be checked and guided in System Settings.
public enum MacPermission: String, CaseIterable, Sendable, Hashable, Identifiable {
    case accessibility
    case inputMonitoring
    case screenRecording
    case fullDiskAccess
    case microphone
    case localNetwork

    public var id: String { rawValue }

    /// Localized display title for the permission pane on the current macOS version.
    public var localizedTitle: String {
        localizedTitle(forMacOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    /// Localized display title for the permission pane for a specific macOS major version.
    ///
    /// On macOS 27+, third-party accessibility/automation apps were moved from "Accessibility"
    /// to "Device Control and Data Access".
    public func localizedTitle(forMacOSMajorVersion majorVersion: Int) -> String {
        switch self {
        case .accessibility:
            if majorVersion >= 27 {
                return PermissionL10n.string("permission.accessibility.macos27.title")
            }
            return PermissionL10n.string("permission.accessibility.title")
        case .inputMonitoring:
            return PermissionL10n.string("permission.inputMonitoring.title")
        case .screenRecording:
            return PermissionL10n.string("permission.screenRecording.title")
        case .fullDiskAccess:
            return PermissionL10n.string("permission.fullDiskAccess.title")
        case .microphone:
            return PermissionL10n.string("permission.microphone.title")
        case .localNetwork:
            return PermissionL10n.string("permission.localNetwork.title")
        }
    }

    /// SF Symbol name representing this permission.
    public var symbolName: String {
        switch self {
        case .accessibility:
            return "accessibility"
        case .inputMonitoring:
            return "keyboard"
        case .screenRecording:
            return "rectangle.dashed.badge.record"
        case .fullDiskAccess:
            return "internaldrive"
        case .microphone:
            return "mic.fill"
        case .localNetwork:
            return "network"
        }
    }

    /// Whether System Settings supports adding the app bundle by dragging and dropping it onto this pane.
    public var supportsDragToSettings: Bool {
        switch self {
        case .accessibility, .inputMonitoring, .screenRecording, .fullDiskAccess:
            return true
        case .microphone, .localNetwork:
            return false
        }
    }

    /// Ordered fallback URLs for opening the corresponding System Settings privacy pane on the current macOS version.
    public var systemSettingsURLs: [URL] {
        systemSettingsURLs(forMacOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    /// Ordered fallback URLs for opening the corresponding System Settings privacy pane for a specific macOS major version.
    public func systemSettingsURLs(forMacOSMajorVersion majorVersion: Int) -> [URL] {
        let anchors: [String]
        switch self {
        case .accessibility:
            if majorVersion >= 27 {
                anchors = ["Privacy_AccessibilityApps", "Privacy_Accessibility"]
            } else {
                anchors = ["Privacy_Accessibility"]
            }
        case .inputMonitoring:
            anchors = ["Privacy_ListenEvent"]
        case .screenRecording:
            anchors = ["Privacy_ScreenCapture"]
        case .fullDiskAccess:
            anchors = ["Privacy_AllFiles"]
        case .microphone:
            anchors = ["Privacy_Microphone"]
        case .localNetwork:
            anchors = ["Privacy_LocalNetwork"]
        }

        var rawURLs: [String] = []
        for anchor in anchors {
            rawURLs.append("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)")
            rawURLs.append("x-apple.systempreferences:com.apple.preference.security?\(anchor)")
        }
        rawURLs.append("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
        rawURLs.append("x-apple.systempreferences:com.apple.preference.security")
        return rawURLs.compactMap(URL.init(string:))
    }

    /// Current live authorization status on this machine.
    public var status: MacPermissionStatus {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        case .inputMonitoring:
            return CGPreflightListenEventAccess() ? .granted : .denied
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .fullDiskAccess:
            return Self.probeFullDiskAccessStatus()
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized:
                return .granted
            case .denied, .restricted:
                return .denied
            case .notDetermined:
                return .notDetermined
            @unknown default:
                return .unknown
            }
        case .localNetwork:
            // macOS does not provide a synchronous non-prompting API to query Local Network trust.
            return .unknown
        }
    }

    /// Convenience check returning `true` when `status == .granted`.
    public var isGranted: Bool {
        status.isGranted
    }

    /// Requests the permission via native macOS APIs when the OS provides a direct prompt.
    ///
    /// Returns `true` if the permission is immediately granted. For an undecided
    /// microphone, this starts an asynchronous system prompt and returns `false`
    /// before the person responds; that value is not a denial. Use
    /// `MacPermissionGuide` or await the native request before presenting recovery.
    @MainActor
    @discardableResult
    public func requestIfApplicable() -> Bool {
        switch self {
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt" as CFString: kCFBooleanTrue as Any] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        case .inputMonitoring:
            return CGRequestListenEventAccess()
        case .screenRecording:
            return CGRequestScreenCaptureAccess()
        case .microphone:
            let current = status
            if current == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            return current.isGranted
        case .fullDiskAccess, .localNetwork:
            return isGranted
        }
    }

    /// Opens the matching System Settings privacy pane using the ordered fallback URLs.
    @MainActor
    @discardableResult
    public func openSystemSettings() -> Bool {
        for url in systemSettingsURLs {
            if NSWorkspace.shared.open(url) {
                return true
            }
        }
        return false
    }

    private static func probeFullDiskAccessStatus() -> MacPermissionStatus {
        let home = NSHomeDirectory()
        let probePaths = [
            "\(home)/Library/Application Support/com.apple.TCC/TCC.db",
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Safari/Bookmarks.plist"
        ]

        var sawPermissionDenied = false
        for path in probePaths {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            if errno == EPERM || errno == EACCES {
                sawPermissionDenied = true
            }
        }
        return sawPermissionDenied ? .denied : .unknown
    }
}
