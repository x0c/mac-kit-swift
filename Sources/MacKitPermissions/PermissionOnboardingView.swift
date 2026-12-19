import AppKit
import Observation
import SwiftUI

/// Descriptor for a single permission row inside the main onboarding checklist window.
public struct PermissionOnboardingItem: Identifiable, Sendable, Equatable {
    public let permission: MacPermission
    public let title: String?
    public let subtitle: String?
    public let symbolName: String?

    public var id: MacPermission { permission }

    public init(
        permission: MacPermission,
        title: String? = nil,
        subtitle: String? = nil,
        symbolName: String? = nil
    ) {
        self.permission = permission
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
    }

    public var resolvedTitle: String {
        if let title, !title.isEmpty {
            return title
        }
        return permission.localizedTitle
    }

    public var resolvedSymbolName: String {
        if let symbolName, !symbolName.isEmpty {
            return symbolName
        }
        return permission.symbolName
    }
}

/// Visual stage of a row in the strictly sequential onboarding checklist.
public enum PermissionOnboardingRowState: Sendable, Equatable {
    case granted
    case inSettings
    case current
    case upcoming
}

/// Observable state backing the sequential Skydive-style permission onboarding checklist window.
/// Only one permission is actionable at a time; upcoming permissions stay locked until earlier steps finish.
@MainActor
@Observable
public final class PermissionOnboardingModel {
    public let items: [PermissionOnboardingItem]
    public let appName: String
    public let title: String
    public let subtitle: String

    public private(set) var statuses: [MacPermission: MacPermissionStatus] = [:]
    public private(set) var acknowledgedUnverifiable: Set<MacPermission> = []
    public var activePermissionInSettings: MacPermission?

    private let statusProvider: @Sendable (MacPermission) -> MacPermissionStatus
    private var pollingTask: Task<Void, Never>?

    public var onSelectPermission: (@MainActor (MacPermission) -> Void)?
    public var onPermissionBecameGranted: (@MainActor (MacPermission) -> Void)?
    public var onContinue: (@MainActor () -> Void)?
    public var onClose: (@MainActor () -> Void)?

    public init(
        items: [PermissionOnboardingItem],
        appName: String,
        title: String? = nil,
        subtitle: String? = nil,
        statusProvider: @escaping @Sendable (MacPermission) -> MacPermissionStatus = { $0.status }
    ) {
        var seen = Set<MacPermission>()
        self.items = items.filter { seen.insert($0.permission).inserted }
        self.appName = appName
        self.title = title ?? PermissionL10n.onboardingTitle(appName: appName)
        self.subtitle = subtitle ?? PermissionL10n.onboardingSubtitle(appName: appName)
        self.statusProvider = statusProvider
        refreshStatuses()
    }

    /// Returns `true` when `permission` is either system-granted or (for unverifiable `.unknown`
    /// permissions like Local Network / Automation) explicitly confirmed by the user.
    public func isCompleted(_ permission: MacPermission) -> Bool {
        if statuses[permission]?.isGranted == true {
            return true
        }
        if isUnverifiable(permission), acknowledgedUnverifiable.contains(permission) {
            return true
        }
        return false
    }

    /// Whether macOS cannot synchronously verify this permission's live status.
    public func isUnverifiable(_ permission: MacPermission) -> Bool {
        statuses[permission] == .unknown && (permission == .localNetwork || permission == .automation)
    }

    /// The single currently actionable permission (first incomplete item in order).
    public var currentPendingPermission: MacPermission? {
        items.first(where: { !isCompleted($0.permission) })?.permission
    }

    /// Computed sequential state for a given permission row.
    public func rowState(for permission: MacPermission) -> PermissionOnboardingRowState {
        if isCompleted(permission) {
            return .granted
        }
        if permission == currentPendingPermission {
            return activePermissionInSettings == permission ? .inSettings : .current
        }
        return .upcoming
    }

    public var allVerifiableGranted: Bool {
        items.allSatisfy { item in
            let status = statuses[item.permission] ?? .unknown
            if isUnverifiable(item.permission) {
                return true
            }
            return status.isGranted
        }
    }

    public func refreshStatuses() {
        for item in items {
            let previous = statuses[item.permission]
            let current = statusProvider(item.permission)
            statuses[item.permission] = current
            if previous?.isGranted != true, current.isGranted {
                if activePermissionInSettings == item.permission {
                    activePermissionInSettings = nil
                }
                onPermissionBecameGranted?(item.permission)
            }
        }
    }

    /// Starts guiding `permission` only if it is the single active item in sequence.
    @discardableResult
    public func select(_ permission: MacPermission) -> Bool {
        guard permission == currentPendingPermission else { return false }
        guard !isCompleted(permission) else { return false }
        activePermissionInSettings = permission
        onSelectPermission?(permission)
        return true
    }

    /// Confirms an unverifiable permission (`.localNetwork` / `.automation`) after the user toggled it
    /// in System Settings, advancing the sequential checklist to the next item.
    @discardableResult
    public func acknowledgeUnverifiable(_ permission: MacPermission) -> Bool {
        guard permission == currentPendingPermission, isUnverifiable(permission) else { return false }
        acknowledgedUnverifiable.insert(permission)
        if activePermissionInSettings == permission {
            activePermissionInSettings = nil
        }
        onPermissionBecameGranted?(permission)
        return true
    }

    public func clearActiveInSettings() {
        activePermissionInSettings = nil
    }

    public func startMonitoring(interval: Duration = .milliseconds(450)) {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                self?.refreshStatuses()
            }
        }
    }

    public func stopMonitoring() {
        pollingTask?.cancel()
        pollingTask = nil
    }
}

/// Main permission onboarding checklist view (Skydive-style) enforcing strict one-at-a-time progression.
public struct PermissionOnboardingView: View {
    @Bindable private var model: PermissionOnboardingModel
    private let appIcon: NSImage
    @State private var hoveredPermission: MacPermission?

    public init(
        model: PermissionOnboardingModel,
        appIcon: NSImage = NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    ) {
        self.model = model
        self.appIcon = appIcon
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                headerIcon
                    .padding(.top, 28)

                Text(model.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text(model.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            }
            .padding(.bottom, 22)

            Group {
                if model.items.count > 5 {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                    row(for: item, stepNumber: index + 1)
                                        .id(item.permission)
                                }
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 420)
                        .onChange(of: model.currentPendingPermission) { _, newPermission in
                            guard let newPermission else { return }
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo(newPermission, anchor: .center)
                            }
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            row(for: item, stepNumber: index + 1)
                        }
                    }
                    .padding(.horizontal, 28)
                }
            }

            Spacer(minLength: 20)

            footerBar
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
        }
        .frame(width: 500)
        .frame(minHeight: 380)
        .animation(.easeOut(duration: 0.2), value: model.currentPendingPermission)
        .animation(.easeOut(duration: 0.2), value: model.activePermissionInSettings)
    }

    private var headerIcon: some View {
        Image(nsImage: appIcon)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
    }

    @ViewBuilder
    private func row(for item: PermissionOnboardingItem, stepNumber: Int) -> some View {
        let state = model.rowState(for: item.permission)

        switch state {
        case .inSettings:
            VStack(spacing: 8) {
                Button {
                    model.select(item.permission)
                } label: {
                    VStack(spacing: 4) {
                        Text(PermissionL10n.string("onboarding.status.completeInSettings"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                        Text(item.resolvedTitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 68)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.02))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                Color.primary.opacity(0.20),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                if model.isUnverifiable(item.permission) {
                    Button {
                        model.acknowledgeUnverifiable(item.permission)
                    } label: {
                        Text(PermissionL10n.string("onboarding.status.markDoneAndNext"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .focusEffectDisabled()
                }
            }

        case .granted:
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.green.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: item.resolvedSymbolName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.green)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.resolvedTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Text(PermissionL10n.string("onboarding.status.done"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.primary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )

        case .current:
            let isHovered = hoveredPermission == item.permission
            Button {
                model.select(item.permission)
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.18))
                            .frame(width: 38, height: 38)
                        Image(systemName: item.resolvedSymbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.resolvedTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let subtitle = item.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 4) {
                        Text(PermissionL10n.string("onboarding.status.allow"))
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.accentColor.opacity(isHovered ? 0.92 : 1.0))
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.085 : 0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            Color.accentColor.opacity(isHovered ? 0.55 : 0.35),
                            lineWidth: 1
                        )
                )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .onHover { hovering in
                hoveredPermission = hovering ? item.permission : (hoveredPermission == item.permission ? nil : hoveredPermission)
            }

        case .upcoming:
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 38, height: 38)
                    Image(systemName: item.resolvedSymbolName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.resolvedTitle)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                Text("\(stepNumber)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.02))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .opacity(0.55)
        }
    }

    private var footerBar: some View {
        HStack {
            Button {
                model.onClose?()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(PermissionL10n.string("guide.button.close"))
            .accessibilityLabel(PermissionL10n.string("guide.button.close"))

            Spacer()

            Button {
                model.onContinue?()
            } label: {
                Text(PermissionL10n.string("guide.button.continue"))
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!model.allVerifiableGranted)
            .focusEffectDisabled()
        }
    }
}
