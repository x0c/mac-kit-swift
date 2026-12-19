import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import Speech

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
    case camera
    case speechRecognition
    case automation
    case localNetwork

    public var id: String { rawValue }

    /// Returns `true` for macOS 27.3 and later, where Apple split Accessibility into
    /// "System & App Protection Override" and deprecated the `Privacy_AllFiles` deep link.
    public static func isMacOS27Point3OrLater(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3)
    }

    /// Localized display title for the permission pane on the current macOS version.
    public var localizedTitle: String {
        localizedTitle(forMacOSVersion: ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// Localized display title for the permission pane for a specific macOS version.
    ///
    /// - macOS 27.3+: "System & App Protection Override" (ordinary third-party apps;
    ///   "Accessibility" is reserved for assistive-entitled tools only).
    /// - macOS 27.0–27.2: "Device Control and Data Access".
    /// - macOS 14–26: "Accessibility".
    public func localizedTitle(forMacOSVersion version: OperatingSystemVersion) -> String {
        switch self {
        case .accessibility:
            if Self.isMacOS27Point3OrLater(version) {
                return PermissionL10n.string("permission.accessibility.macos27_3.title")
            }
            if version.majorVersion >= 27 {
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
        case .camera:
            return PermissionL10n.string("permission.camera.title")
        case .speechRecognition:
            return PermissionL10n.string("permission.speechRecognition.title")
        case .automation:
            return PermissionL10n.string("permission.automation.title")
        case .localNetwork:
            return PermissionL10n.string("permission.localNetwork.title")
        }
    }

    /// Localized display title for the permission pane for a specific macOS major version.
    public func localizedTitle(forMacOSMajorVersion majorVersion: Int) -> String {
        localizedTitle(
            forMacOSVersion: OperatingSystemVersion(majorVersion: majorVersion, minorVersion: 0, patchVersion: 0)
        )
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
        case .camera:
            return "camera.fill"
        case .speechRecognition:
            return "waveform"
        case .automation:
            return "gearshape.2"
        case .localNetwork:
            return "network"
        }
    }

    /// Whether System Settings supports adding the app bundle by dragging and dropping it onto this pane
    /// on the current macOS version.
    public var supportsDragToSettings: Bool {
        supportsDragToSettings(forMacOSVersion: ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// Whether System Settings supports direct drag-and-drop bundle authorization for a specific macOS version.
    ///
    /// On macOS 27.3+, Apple replaced direct drag-and-drop in "System & App Protection Override" and
    /// "Full Disk Access" with the `+` menu ("Recently Requested" / "Choose App…") and multi-step confirmation.
    public func supportsDragToSettings(forMacOSVersion version: OperatingSystemVersion) -> Bool {
        switch self {
        case .inputMonitoring, .screenRecording:
            return true
        case .accessibility, .fullDiskAccess:
            return !Self.isMacOS27Point3OrLater(version)
        case .microphone, .camera, .speechRecognition, .automation, .localNetwork:
            return false
        }
    }

    /// Ordered fallback URLs for opening the corresponding System Settings privacy pane on the current macOS version.
    public var systemSettingsURLs: [URL] {
        systemSettingsURLs(forMacOSVersion: ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// Ordered fallback URLs for opening the corresponding System Settings privacy pane for a specific macOS version.
    public func systemSettingsURLs(forMacOSVersion version: OperatingSystemVersion) -> [URL] {
        let anchors: [String]
        switch self {
        case .accessibility:
            // `Privacy_Accessibility` opens "System & App Protection Override" on macOS 27.3+,
            // "Device Control and Data Access" on macOS 27.0-27.2, and "Accessibility" on <= 26.
            // Never prefer `Privacy_AccessibilityApps`: on macOS 27.3+ that opens the assistive-only pane.
            anchors = ["Privacy_Accessibility"]
        case .inputMonitoring:
            anchors = ["Privacy_ListenEvent"]
        case .screenRecording:
            anchors = ["Privacy_ScreenCapture"]
        case .fullDiskAccess:
            // macOS 27.3 deprecated `Privacy_AllFiles` (FB 194595765); it gracefully falls back to Privacy & Security root.
            anchors = Self.isMacOS27Point3OrLater(version) ? [] : ["Privacy_AllFiles"]
        case .microphone:
            anchors = ["Privacy_Microphone"]
        case .camera:
            anchors = ["Privacy_Camera"]
        case .speechRecognition:
            anchors = ["Privacy_SpeechRecognition"]
        case .automation:
            anchors = ["Privacy_Automation"]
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

    /// Ordered fallback URLs for opening the corresponding System Settings privacy pane for a specific macOS major version.
    public func systemSettingsURLs(forMacOSMajorVersion majorVersion: Int) -> [URL] {
        systemSettingsURLs(
            forMacOSVersion: OperatingSystemVersion(majorVersion: majorVersion, minorVersion: 0, patchVersion: 0)
        )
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
            return Self.mapAVAuthorizationStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        case .camera:
            return Self.mapAVAuthorizationStatus(AVCaptureDevice.authorizationStatus(for: .video))
        case .speechRecognition:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized:
                return .granted
            case .denied, .restricted:
                return .denied
            case .notDetermined:
                return .notDetermined
            @unknown default:
                return .unknown
            }
        case .automation:
            // Automation (Apple Events) authorization is scoped per target app bundle identifier;
            // callers should evaluate their specific target with `AEDeterminePermissionToAutomateTarget`.
            return .unknown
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
    /// microphone, camera, or speech recognition permission, this starts an asynchronous
    /// system prompt and returns `false` before the person responds; that value is not a denial.
    /// Use `MacPermissionGuide` or await the native request before presenting recovery.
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
        case .camera:
            let current = status
            if current == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { _ in }
            }
            return current.isGranted
        case .speechRecognition:
            let current = status
            if current == .notDetermined {
                SFSpeechRecognizer.requestAuthorization { _ in }
            }
            return current.isGranted
        case .fullDiskAccess, .automation, .localNetwork:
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

    private static func mapAVAuthorizationStatus(_ status: AVAuthorizationStatus) -> MacPermissionStatus {
        switch status {
        case .authorized:
            return .granted
        case .denied, .restricted:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .unknown
        }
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
