import AppKit
import SwiftUI

/// Native AppKit translucent surface matching macOS HUD/popover chrome.
private struct VisualEffectSurface: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// Floating permission guide rendered beside System Settings or its file-picker sheet.
public struct PermissionGuideView: View {
    @Bindable private var coordinator: PermissionGuideCoordinator
    @Bindable private var liveState: PermissionGuideLiveState
    private let appIcon: NSImage
    private let style: PermissionGuideStyle
    private let onBack: (() -> Void)?
    private let onDragStateChange: (Bool) -> Void
    private let onDragCompleted: (Bool) -> Void

    public init(
        coordinator: PermissionGuideCoordinator,
        liveState: PermissionGuideLiveState = PermissionGuideLiveState(),
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage(),
        style: PermissionGuideStyle = .stepByStep,
        onBack: (() -> Void)? = nil,
        onDragStateChange: @escaping (Bool) -> Void = { _ in },
        onDragCompleted: @escaping (Bool) -> Void = { _ in }
    ) {
        self.coordinator = coordinator
        self.liveState = liveState
        self.appIcon = appIcon
        self.style = style
        self.onBack = onBack
        self.onDragStateChange = onDragStateChange
        self.onDragCompleted = onDragCompleted
    }

    public var body: some View {
        Group {
            switch style {
            case .stepByStep:
                stepByStepBody
            case .compact:
                compactBody
            }
        }
        .background(
            VisualEffectSurface(material: .hudWindow, blendingMode: .behindWindow)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .onChange(of: coordinator.currentIndex) { _, _ in
            liveState.resetForPermissionChange()
        }
    }

    // MARK: - Step-by-Step Layout (Skydive-style)

    @ViewBuilder
    private var stepByStepBody: some View {
        if let permission = coordinator.currentPermission {
            let steps = PermissionGuideStepEngine.steps(
                for: permission,
                appName: coordinator.appName
            )
            let activeID = liveState.activeStepID(for: permission)

            VStack(alignment: .leading, spacing: 0) {
                stepHeader(for: permission)

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(steps) { step in
                        stepRow(
                            step: step,
                            isActive: step.id == activeID,
                            isCompleted: step.id < activeID
                        )
                    }

                    if coordinator.isLocalNetworkUnverifiable {
                        localNetworkActionRow
                            .padding(.top, 6)
                    }

                    if coordinator.permissions.count > 1, onBack == nil {
                        stepProgressBar
                            .padding(.top, 6)
                    }
                }
                .padding(12)
                .animation(.easeOut(duration: 0.18), value: activeID)
            }
            .frame(width: 304)
        }
    }

    private func stepHeader(for permission: MacPermission) -> some View {
        HStack(spacing: 8) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(PermissionL10n.string("guide.button.back"))
                .accessibilityLabel(PermissionL10n.string("guide.button.back"))
            } else {
                Button {
                    coordinator.openCurrentSettings(requestFirst: false)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(PermissionL10n.string("guide.button.openSettings"))
                .accessibilityLabel(PermissionL10n.string("guide.button.openSettings"))
            }

            Text(permission.localizedTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if coordinator.permissions.count > 1, onBack == nil {
                Text(PermissionL10n.stepProgress(current: coordinator.currentIndex + 1, total: coordinator.permissions.count))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button {
                coordinator.requestDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(PermissionL10n.string("guide.button.close"))
            .accessibilityLabel(PermissionL10n.string("guide.button.close"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func stepRow(
        step: PermissionGuideStep,
        isActive: Bool,
        isCompleted: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                stepBadge(number: step.id, isActive: isActive, isCompleted: isCompleted)
                    .padding(.top, 1)

                Text(markdownText(step.markdownText))
                    .font(.system(size: 13, weight: isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if step.showsDragPill, isActive {
                embeddedDragPill
                    .padding(.leading, 32)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isActive ? 10 : 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isActive ? Color.accentColor.opacity(0.32) : Color.clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            liveState.manualSelectedStepID = step.id
        }
    }

    private func stepBadge(number: Int, isActive: Bool, isCompleted: Bool) -> some View {
        ZStack {
            Circle()
                .fill(
                    isActive
                        ? Color.accentColor
                        : (isCompleted ? Color.primary.opacity(0.14) : Color.primary.opacity(0.10))
                )
                .frame(width: 22, height: 22)

            if isCompleted {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(number)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isActive ? Color.white : Color.secondary)
            }
        }
    }

    private var embeddedDragPill: some View {
        AppBundleDragView(
            url: coordinator.appBundleURL,
            appIcon: appIcon,
            minHeight: 40,
            onDragStateChange: onDragStateChange,
            onDragCompleted: onDragCompleted
        ) {
            HStack(spacing: 9) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text(coordinator.appName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Image(systemName: "hand.draw")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
        }
        .accessibilityLabel("\(coordinator.appName), \(PermissionL10n.string("guide.drag.label"))")
    }

    // MARK: - Compact Legacy Layout

    @ViewBuilder
    private var compactBody: some View {
        if let permission = coordinator.currentPermission {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Text(promptText(for: permission))
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.primary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        Button {
                            coordinator.openCurrentSettings(requestFirst: false)
                        } label: {
                            Image(systemName: "gearshape.circle.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(PermissionL10n.string("guide.button.openSettings"))
                        .accessibilityLabel(PermissionL10n.string("guide.button.openSettings"))

                        Button {
                            coordinator.requestDismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(PermissionL10n.string("guide.button.close"))
                        .accessibilityLabel(PermissionL10n.string("guide.button.close"))
                    }
                    .padding(.top, 1)
                }

                if coordinator.isLocalNetworkUnverifiable {
                    localNetworkActionRow
                } else if permission.supportsDragToSettings {
                    draggableAppRow
                } else {
                    openSettingsButton
                }

                if coordinator.permissions.count > 1 {
                    stepProgressBar
                }
            }
            .padding(14)
            .frame(width: 336)
        }
    }

    private var stepProgressBar: some View {
        HStack(spacing: 8) {
            ForEach(Array(coordinator.permissions.enumerated()), id: \.element.id) { index, permission in
                let isCurrent = index == coordinator.currentIndex
                let isGranted = coordinator.statuses[permission]?.isGranted == true
                Button {
                    coordinator.selectPermission(at: index)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isGranted ? Color.green : (isCurrent ? Color.accentColor : Color.secondary.opacity(0.35)))
                            .frame(width: 6, height: 6)
                        if isCurrent {
                            Text(permission.localizedTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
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
            minHeight: 50,
            onDragStateChange: onDragStateChange,
            onDragCompleted: onDragCompleted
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

    private func markdownText(_ raw: String) -> AttributedString {
        (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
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
        return markdownText(raw)
    }
}
