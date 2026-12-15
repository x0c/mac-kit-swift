import AppKit
import SwiftUI

/// Modern macOS 26 Tahoe Liquid Glass floating update card rendered at the bottom-right of the primary display.
/// Uses true desktop-sampling Liquid Glass on macOS 26+ (with Reduce Transparency solid fallback and
/// behind-window vibrancy on macOS 14–15), concentric capsule actions, and an editorial two-column layout.
public struct UpdatePromptCardView: View {
    public static let cardWidth: CGFloat = 348
    public static let cornerRadius: CGFloat = 22
    public static let shadowMargin: CGFloat = 12

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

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
        let cardShape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)

        cardContent
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(width: Self.cardWidth)
            // Keep transparent glass areas hit-testable so clicks never pass through to windows below.
            .background { cardShape.fill(.black.opacity(0.001)) }
            .modifier(UpdateCardSurfaceModifier(shape: cardShape, reduceTransparency: reduceTransparency, colorScheme: colorScheme))
            .padding(Self.shadowMargin)
            .focusEffectDisabled()
    }

    private var cardContent: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 42, height: 42)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.14), radius: 5, y: 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                headerBlock

                if let summary = info.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 12))
                        .lineSpacing(2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                actionRow
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var headerBlock: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(UpdaterL10n.promptTitle(appName: info.appDisplayName))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                versionPill
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(UpdateCloseButtonStyle())
            .focusEffectDisabled()
            .help(UpdaterL10n.close)
            .accessibilityLabel(UpdaterL10n.close)
        }
    }

    private var versionPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(info.isDownloadedReadyToInstall ? Color.green : Color.accentColor)
                .frame(width: 5.5, height: 5.5)
                .accessibilityHidden(true)

            Text(UpdaterL10n.versionLine(current: info.currentVersion, target: info.targetDisplayVersion))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06))
        )
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            Button(UpdaterL10n.later, action: onLater)
                .buttonStyle(UpdateGhostCapsuleButtonStyle())
                .focusEffectDisabled()

            Button(action: onUpdate) {
                HStack(spacing: 5) {
                    Image(systemName: info.isDownloadedReadyToInstall ? "arrow.clockwise" : "arrow.down.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(primaryActionTitle)
                }
            }
            .buttonStyle(UpdateProminentCapsuleButtonStyle())
            .focusEffectDisabled()
        }
    }

    private var primaryActionTitle: String {
        info.isDownloadedReadyToInstall ? UpdaterL10n.restartToUpdate : UpdaterL10n.updateNow
    }
}

private struct UpdateCardSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let reduceTransparency: Bool
    let colorScheme: ColorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = {
                if reduceTransparency {
                    return .identity
                }
                if colorScheme == .light {
                    // Keep Light-mode floating glass luminous and high-contrast even over dark wallpapers
                    // or in non-key panels without sacrificing real Liquid Glass refraction.
                    return .regular.tint(Color.white.opacity(0.62))
                }
                return .regular.tint(Color(white: 0.10).opacity(0.32))
            }()

            content
                .glassEffect(glass, in: shape)
                .background(
                    reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.clear),
                    in: shape
                )
                .overlay {
                    if reduceTransparency {
                        shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                    }
                }
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.34 : 0.14),
                    radius: 10,
                    y: 4
                )
        } else {
            content
                .background {
                    BehindWindowMaterialView(material: .popover, blendingMode: .behindWindow)
                        .clipShape(shape)
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.18 : 0.65),
                                Color.primary.opacity(0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                }
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.38 : 0.16),
                    radius: 10,
                    y: 4
                )
        }
    }
}

private struct BehindWindowMaterialView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

private struct UpdateCloseButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered ? Color.primary : Color.secondary)
            .frame(width: 22, height: 22)
            .background(
                Circle()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.18 : (isHovered ? 0.11 : 0.05)))
            )
            .contentShape(Circle())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct UpdateGhostCapsuleButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isHovered ? Color.primary : Color.secondary)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : (isHovered ? 0.09 : 0.0)))
            )
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

/// Concentric prominent capsule CTA that preserves crisp accent hierarchy inside non-key floating panels.
private struct UpdateProminentCapsuleButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 13)
            .frame(height: 26)
            .background {
                Capsule()
                    .fill(Color.accentColor)
                    .overlay {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(configuration.isPressed ? 0.0 : (isHovered ? 0.22 : 0.15)),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                    }
                    .brightness(configuration.isPressed ? -0.08 : (isHovered ? 0.04 : 0))
            }
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}
