import AppKit
import SwiftUI

/// Compact floating permission guide rendered beside System Settings.
public struct PermissionGuideView: View {
    @Bindable private var coordinator: PermissionGuideCoordinator
    private let appIcon: NSImage
    private let onDragStateChange: (Bool) -> Void

    public init(
        coordinator: PermissionGuideCoordinator,
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage(),
        onDragStateChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.coordinator = coordinator
        self.appIcon = appIcon
        self.onDragStateChange = onDragStateChange
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let permission = coordinator.currentPermission {
                headerRow(for: permission)

                if coordinator.permissions.count > 1 {
                    stepStrip
                }

                if coordinator.isLocalNetworkUnverifiable {
                    localNetworkActionRow
                } else if permission.supportsDragToSettings {
                    draggableAppRow
                } else {
                    openSettingsButton
                }
            }
        }
        .padding(12)
        .frame(width: 336)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func headerRow(for permission: MacPermission) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(promptText(for: permission))
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if permission.supportsDragToSettings {
                    Button {
                        coordinator.openCurrentSettings(requestFirst: false)
                    } label: {
                        Image(systemName: "gearshape.circle.fill")
                            .font(.system(size: 16, weight: .regular))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(PermissionL10n.string("guide.button.openSettings"))
                    .accessibilityLabel(PermissionL10n.string("guide.button.openSettings"))
                }

                Button {
                    coordinator.requestDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel(PermissionL10n.string("guide.button.close"))
            }
            .layoutPriority(1)
        }
    }

    private var stepStrip: some View {
        HStack(spacing: 6) {
            ForEach(Array(coordinator.permissions.enumerated()), id: \.element.id) { index, permission in
                let isGranted = coordinator.statuses[permission]?.isGranted == true
                let isCurrent = index == coordinator.currentIndex

                Button {
                    let shouldOpenSettings = permission != .localNetwork
                        || coordinator.statuses[permission] != .unknown
                    coordinator.selectPermission(at: index, openSettings: shouldOpenSettings)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isGranted ? "checkmark.circle.fill" : "circle.fill")
                            .font(.system(size: isGranted ? 10 : 6))
                            .foregroundStyle(isGranted ? Color.green : (isCurrent ? Color.accentColor : Color.secondary.opacity(0.45)))

                        if isCurrent {
                            Text(PermissionL10n.stepProgress(
                                current: index + 1,
                                total: coordinator.permissions.count
                            ))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, isCurrent ? 7 : 4)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isCurrent ? Color.primary.opacity(0.07) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel(permission.localizedTitle)
            }
            Spacer(minLength: 0)
        }
    }

    private var draggableAppRow: some View {
        AppBundleDragView(
            url: coordinator.appBundleURL,
            appIcon: appIcon,
            onDragStateChange: onDragStateChange
        ) {
            HStack(spacing: 10) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(coordinator.appName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Image(systemName: "hand.draw")
                        .font(.system(size: 12, weight: .regular))
                    Text(PermissionL10n.string("guide.drag.label"))
                        .font(.system(size: 11, weight: .regular))
                }
                .foregroundStyle(.secondary)
                .padding(.trailing, 2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
        }
        .accessibilityLabel("\(coordinator.appName), \(PermissionL10n.string("guide.drag.label"))")
    }

    private var openSettingsButton: some View {
        Button {
            coordinator.openCurrentSettings(requestFirst: true)
        } label: {
            Text(PermissionL10n.string("guide.button.openSettings"))
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .focusEffectDisabled()
    }

    private var localNetworkActionRow: some View {
        HStack(spacing: 8) {
            Button(PermissionL10n.string("guide.button.openSettings")) {
                coordinator.openCurrentSettings()
            }
            .buttonStyle(.bordered)

            if coordinator.canRetryUnverifiable && coordinator.hasRetryHandler {
                Button(PermissionL10n.string("guide.button.tryAgain")) {
                    coordinator.retryUnverifiablePermission()
                }
                .buttonStyle(.borderedProminent)
            } else if !coordinator.canRetryUnverifiable {
                Button(PermissionL10n.string("guide.button.continue")) {
                    coordinator.continueToNextVerifiablePermission()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.regular)
        .focusEffectDisabled()
    }

    private func promptText(for permission: MacPermission) -> AttributedString {
        let raw: String
        if coordinator.isLocalNetworkUnverifiable {
            raw = PermissionL10n.string("guide.localNetwork.instruction")
        } else if permission == .automation {
            raw = PermissionL10n.automationInstruction(appName: coordinator.appName)
        } else if permission.supportsDragToSettings {
            raw = PermissionL10n.dragInstruction(
                appName: coordinator.appName,
                permissionTitle: permission.localizedTitle
            )
        } else {
            raw = PermissionL10n.toggleInstruction(
                appName: coordinator.appName,
                permissionTitle: permission.localizedTitle
            )
        }
        return (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
    }
}
