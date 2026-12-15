import AppKit
import SwiftUI

/// Compact native floating update card rendered at the bottom-right of the primary display.
/// Follows the restrained material card aesthetic of `MacKitPermissions` with zero focus rings.
public struct UpdatePromptCardView: View {
    public let info: UpdatePromptInfo
    public let appIcon: NSImage
    public let onUpdate: () -> Void
    public let onLater: () -> Void
    public let onClose: () -> Void

    public init(
        info: UpdatePromptInfo,
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage(),
        onUpdate: @escaping () -> Void,
        onLater: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.info = info
        self.appIcon = appIcon
        self.onUpdate = onUpdate
        self.onLater = onLater
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if let summary = info.summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            actionRow
        }
        .padding(14)
        .frame(width: 336)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .focusEffectDisabled()
    }

    private var headerRow: some View {
        HStack(alignment: .top, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(UpdaterL10n.promptTitle(appName: info.appDisplayName))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(UpdaterL10n.versionLine(current: info.currentVersion, target: info.targetDisplayVersion))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(UpdaterL10n.close)
            .accessibilityLabel(UpdaterL10n.close)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            Button(UpdaterL10n.later, action: onLater)
                .buttonStyle(UpdatePromptActionButtonStyle(prominent: false))
                .focusEffectDisabled()

            Button(primaryActionTitle, action: onUpdate)
                .buttonStyle(UpdatePromptActionButtonStyle(prominent: true))
                .focusEffectDisabled()
        }
    }

    private var primaryActionTitle: String {
        info.isDownloadedReadyToInstall ? UpdaterL10n.restartToUpdate : UpdaterL10n.updateNow
    }
}

/// Keeps prominent accent hierarchy intact inside non-key floating panels,
/// where AppKit's `.borderedProminent` otherwise collapses to neutral gray.
private struct UpdatePromptActionButtonStyle: ButtonStyle {
    let prominent: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: prominent ? .medium : .regular))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(backgroundFill(isPressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: prominent ? 0 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private func backgroundFill(isPressed: Bool) -> Color {
        if prominent {
            if isPressed { return Color.accentColor.opacity(0.78) }
            if isHovered { return Color.accentColor.opacity(0.90) }
            return Color.accentColor
        } else {
            if isPressed { return Color.primary.opacity(0.16) }
            if isHovered { return Color.primary.opacity(0.12) }
            return Color.primary.opacity(0.08)
        }
    }

    private var borderColor: Color {
        Color.primary.opacity(0.10)
    }
}
