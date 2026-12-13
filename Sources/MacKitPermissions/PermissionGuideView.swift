import AppKit
import SwiftUI

/// Floating side-by-side permission guide card rendered inside `PermissionGuideWindowController`.
public struct PermissionGuideView: View {
    @Bindable private var coordinator: PermissionGuideCoordinator
    private let appIcon: NSImage
    private let onDragStateChange: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragArrowOffset: CGFloat = 0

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
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            if coordinator.permissions.count > 1 {
                stepChecklistSection
            }

            if let permission = coordinator.currentPermission {
                instructionSection(for: permission)

                if coordinator.isLocalNetworkUnverifiable {
                    localNetworkActionRow
                } else if permission.supportsDragToSettings {
                    draggableAppCard(for: permission)
                    secondaryActionRow
                } else {
                    primarySettingsButton
                }
            }
        }
        .padding(18)
        .frame(width: 344)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .onAppear {
            startDragHintAnimationIfNeeded()
        }
        .onChange(of: reduceMotion) { _, newValue in
            if newValue {
                dragArrowOffset = 0
            } else {
                startDragHintAnimationIfNeeded()
            }
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            if let permission = coordinator.currentPermission {
                Image(systemName: permission.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.localizedTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if coordinator.permissions.count > 1 {
                        Text(PermissionL10n.stepProgress(
                            current: coordinator.currentIndex + 1,
                            total: coordinator.permissions.count
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                coordinator.requestDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(PermissionL10n.string("guide.button.close"))
        }
    }

    private var stepChecklistSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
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
                            Image(systemName: isGranted ? "checkmark.circle.fill" : permission.symbolName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isGranted ? Color.green : (isCurrent ? Color.accentColor : Color.secondary))

                            Text(permission.localizedTitle)
                                .font(.caption.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? .primary : .secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isCurrent ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }
    }

    private func instructionSection(for permission: MacPermission) -> some View {
        let copy: String
        if coordinator.isLocalNetworkUnverifiable {
            copy = PermissionL10n.string("guide.localNetwork.instruction")
        } else if permission == .automation {
            copy = PermissionL10n.automationInstruction(appName: coordinator.appName)
        } else if permission.supportsDragToSettings {
            copy = PermissionL10n.dragInstruction(
                appName: coordinator.appName,
                permissionTitle: permission.localizedTitle
            )
        } else {
            copy = PermissionL10n.toggleInstruction(
                appName: coordinator.appName,
                permissionTitle: permission.localizedTitle
            )
        }

        return Text(copy)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func draggableAppCard(for permission: MacPermission) -> some View {
        AppBundleDragView(
            url: coordinator.appBundleURL,
            appIcon: appIcon,
            onDragStateChange: onDragStateChange
        ) {
            HStack(spacing: 12) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(coordinator.appName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Text(PermissionL10n.string("guide.drag.hint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Image(systemName: "arrow.left.and.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .offset(x: reduceMotion ? 0 : dragArrowOffset)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            )
        }
        .accessibilityLabel("\(coordinator.appName), \(PermissionL10n.string("guide.drag.hint"))")
    }

    private var secondaryActionRow: some View {
        HStack(spacing: 8) {
            Button {
                coordinator.openCurrentSettings(requestFirst: false)
            } label: {
                Text(PermissionL10n.string("guide.button.openSettings"))
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .focusEffectDisabled()

            Button {
                coordinator.revealAppInFinder()
            } label: {
                Text(PermissionL10n.string("guide.button.revealInFinder"))
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .focusEffectDisabled()
        }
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

    private var primarySettingsButton: some View {
        Button {
            coordinator.openCurrentSettings(requestFirst: true)
        } label: {
            Text(PermissionL10n.string("guide.button.openSettings"))
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .focusEffectDisabled()
    }

    private func startDragHintAnimationIfNeeded() {
        guard !reduceMotion else {
            dragArrowOffset = 0
            return
        }
        dragArrowOffset = -2
        withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
            dragArrowOffset = 2
        }
    }
}
