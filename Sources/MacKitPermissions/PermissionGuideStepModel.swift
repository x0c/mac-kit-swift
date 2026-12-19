import Foundation
import Observation

/// Visual presentation style for the floating permission guide docked beside System Settings.
public enum PermissionGuideStyle: Sendable, Equatable {
    /// Multi-step interactive checklist that automatically tracks System Settings, Touch ID, and file-picker sheets.
    case stepByStep
    /// Legacy minimal single-card layout with a single instruction line and drag row.
    case compact
}

/// Semantic kind of an individual step in the floating step-by-step permission guide.
public enum PermissionGuideStepKind: Sendable, Equatable {
    case openSubpaneFromPrivacyRoot
    case clickAddButton
    case selectFromRecentlyRequestedOrFilePicker
    case confirmProtectionOverride
    case authenticateIfPrompted
    case dragAppIntoFileList
    case clickAddConfirm
    case clickLaterToReturn
    case locateAppInList
    case togglePermissionSwitch
}

/// A single numbered step displayed inside the floating permission guide.
public struct PermissionGuideStep: Identifiable, Sendable, Equatable {
    public let id: Int
    public let kind: PermissionGuideStepKind
    public let markdownText: String
    public let showsDragPill: Bool

    public init(
        id: Int,
        kind: PermissionGuideStepKind,
        markdownText: String,
        showsDragPill: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.markdownText = markdownText
        self.showsDragPill = showsDragPill
    }
}

/// Pure step generator and active-step resolver driven by live System Settings window snapshots.
public enum PermissionGuideStepEngine: Sendable {
    /// Builds the ordered human-readable steps for granting `permission` in System Settings.
    public static func steps(
        for permission: MacPermission,
        appName: String,
        macOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> [PermissionGuideStep] {
        let is27Point3 = MacPermission.isMacOS27Point3OrLater(macOSVersion)
        let listName = permission.localizedSettingsListName(forMacOSVersion: macOSVersion)

        // macOS 27.3+ "System & App Protection Override" flow (`+` -> Recently Requested / Choose App… -> Override -> Auth)
        if permission == .accessibility, is27Point3 {
            return [
                PermissionGuideStep(
                    id: 1,
                    kind: .clickAddButton,
                    markdownText: PermissionL10n.stepClickAdd(listName: listName)
                ),
                PermissionGuideStep(
                    id: 2,
                    kind: .selectFromRecentlyRequestedOrFilePicker,
                    markdownText: PermissionL10n.stepSelectRecentlyRequested(appName: appName),
                    showsDragPill: true
                ),
                PermissionGuideStep(
                    id: 3,
                    kind: .confirmProtectionOverride,
                    markdownText: PermissionL10n.string("guide.step.macos27_3.confirmOverride")
                ),
                PermissionGuideStep(
                    id: 4,
                    kind: .authenticateIfPrompted,
                    markdownText: PermissionL10n.string("guide.step.authenticate")
                )
            ]
        }

        // macOS 27.3+ "Full Disk Access" flow (`Privacy_AllFiles` deep link deprecated; no drag-and-drop)
        if permission == .fullDiskAccess, is27Point3 {
            return [
                PermissionGuideStep(
                    id: 1,
                    kind: .openSubpaneFromPrivacyRoot,
                    markdownText: PermissionL10n.stepOpenFromPrivacyRoot(listName: listName)
                ),
                PermissionGuideStep(
                    id: 2,
                    kind: .clickAddButton,
                    markdownText: PermissionL10n.stepSelectRecentlyRequested(appName: appName),
                    showsDragPill: true
                ),
                PermissionGuideStep(
                    id: 3,
                    kind: .confirmProtectionOverride,
                    markdownText: PermissionL10n.string("guide.step.macos27_3.confirmFullDisk")
                ),
                PermissionGuideStep(
                    id: 4,
                    kind: .authenticateIfPrompted,
                    markdownText: PermissionL10n.string("guide.step.authenticate")
                )
            ]
        }

        if permission.supportsDragToSettings(forMacOSVersion: macOSVersion) {
            var result: [PermissionGuideStep] = [
                PermissionGuideStep(
                    id: 1,
                    kind: .clickAddButton,
                    markdownText: PermissionL10n.stepClickAdd(listName: listName)
                ),
                PermissionGuideStep(
                    id: 2,
                    kind: .authenticateIfPrompted,
                    markdownText: PermissionL10n.string("guide.step.authenticate")
                ),
                PermissionGuideStep(
                    id: 3,
                    kind: .dragAppIntoFileList,
                    markdownText: PermissionL10n.stepDragApp(appName: appName),
                    showsDragPill: true
                ),
                PermissionGuideStep(
                    id: 4,
                    kind: .clickAddConfirm,
                    markdownText: PermissionL10n.string(
                        permission == .screenRecording
                            ? "guide.step.clickAdd"
                            : "guide.step.clickOpenOrAdd"
                    )
                )
            ]

            if permission == .screenRecording {
                result.append(
                    PermissionGuideStep(
                        id: 5,
                        kind: .clickLaterToReturn,
                        markdownText: PermissionL10n.string("guide.step.clickLater")
                    )
                )
            } else {
                result.append(
                    PermissionGuideStep(
                        id: 5,
                        kind: .togglePermissionSwitch,
                        markdownText: PermissionL10n.stepTurnOnSwitch(appName: appName)
                    )
                )
            }
            return result
        }

        if permission == .localNetwork {
            return [
                PermissionGuideStep(
                    id: 1,
                    kind: .locateAppInList,
                    markdownText: PermissionL10n.stepLocateApp(appName: appName, listName: listName)
                ),
                PermissionGuideStep(
                    id: 2,
                    kind: .togglePermissionSwitch,
                    markdownText: PermissionL10n.string("guide.step.localNetworkRetry")
                )
            ]
        }

        return [
            PermissionGuideStep(
                id: 1,
                kind: .locateAppInList,
                markdownText: PermissionL10n.stepLocateApp(appName: appName, listName: listName)
            ),
            PermissionGuideStep(
                id: 2,
                kind: .togglePermissionSwitch,
                markdownText: PermissionL10n.stepTurnOnSwitch(appName: appName)
            )
        ]
    }

    /// Backwards-compatible overload taking only a major version number.
    public static func steps(
        for permission: MacPermission,
        appName: String,
        macOSMajorVersion: Int
    ) -> [PermissionGuideStep] {
        steps(
            for: permission,
            appName: appName,
            macOSVersion: OperatingSystemVersion(majorVersion: macOSMajorVersion, minorVersion: 0, patchVersion: 0)
        )
    }

    /// Computes which step number (1-based) should be highlighted given live window-server state and drag progress.
    public static func activeStepID(
        for permission: MacPermission,
        snapshot: SystemSettingsWindowSnapshot,
        didDropApp: Bool,
        isDraggingApp: Bool,
        macOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Int {
        let is27Point3 = MacPermission.isMacOS27Point3OrLater(macOSVersion)
        if is27Point3, permission == .accessibility || permission == .fullDiskAccess {
            if snapshot.isAuthPromptVisible {
                return 4
            }
            if snapshot.kind == .settingsSheet {
                return 3
            }
            if isDraggingApp || snapshot.kind == .filePicker {
                return 2
            }
            if didDropApp {
                return 3
            }
            return 1
        }

        if permission.supportsDragToSettings(forMacOSVersion: macOSVersion) {
            if isDraggingApp {
                return 3
            }
            if snapshot.kind == .filePicker {
                return didDropApp ? 4 : 3
            }
            if snapshot.isAuthPromptVisible {
                return 2
            }
            if didDropApp {
                return 5
            }
            return 1
        }

        return snapshot.kind == .mainSettings ? 2 : 1
    }
}

/// Observable live interaction state shared between `PermissionGuideWindowController` and `PermissionGuideView`.
@MainActor
@Observable
public final class PermissionGuideLiveState {
    public var windowSnapshot: SystemSettingsWindowSnapshot = .empty
    public var isDraggingApp: Bool = false
    public var didDropApp: Bool = false
    public var manualSelectedStepID: Int?

    public init() {}

    public func resetForPermissionChange() {
        isDraggingApp = false
        didDropApp = false
        manualSelectedStepID = nil
    }

    public func activeStepID(for permission: MacPermission) -> Int {
        let computed = PermissionGuideStepEngine.activeStepID(
            for: permission,
            snapshot: windowSnapshot,
            didDropApp: didDropApp,
            isDraggingApp: isDraggingApp
        )
        // Live system dialogs (Touch ID, File Picker, active drag) always take precedence over manual taps.
        if isDraggingApp || windowSnapshot.kind == .filePicker || windowSnapshot.isAuthPromptVisible || didDropApp {
            return computed
        }
        return manualSelectedStepID ?? computed
    }
}

extension MacPermission {
    /// Localized list name shown inside System Settings Privacy & Security (used in step-by-step instructions).
    public func localizedSettingsListName(
        forMacOSVersion version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> String {
        switch self {
        case .screenRecording:
            return PermissionL10n.string("permission.screenRecording.listName")
        default:
            return localizedTitle(forMacOSVersion: version)
        }
    }
}
