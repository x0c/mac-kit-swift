import CoreGraphics
import Darwin
import Foundation

public extension Notification.Name {
    static let macKitUpdateToastSlotsChanged = Notification.Name("com.mackit.updater.toastSlotsChanged")
}

/// Legacy primary-display placement helper retained for source compatibility; the default
/// in-window update prompt no longer uses screen coordinates.
public enum UpdateToastPlacement {
    public static let edgeInset: CGFloat = 16
    public static let stackSpacing: CGFloat = 10

    public static func frame(
        cardSize: CGSize,
        stackOffsetBelow: CGFloat,
        primaryVisibleFrame: CGRect
    ) -> CGRect {
        let width = min(cardSize.width, max(200, primaryVisibleFrame.width - edgeInset * 2))
        let height = cardSize.height
        let rawX = primaryVisibleFrame.maxX - edgeInset - width
        let rawY = primaryVisibleFrame.minY + edgeInset + stackOffsetBelow

        let minX = primaryVisibleFrame.minX + edgeInset
        let maxX = max(minX, primaryVisibleFrame.maxX - edgeInset - width)
        let minY = primaryVisibleFrame.minY + edgeInset
        let maxY = max(minY, primaryVisibleFrame.maxY - edgeInset - height)

        return CGRect(
            x: min(max(rawX, minX), maxX),
            y: min(max(rawY, minY), maxY),
            width: width,
            height: height
        )
    }
}

public enum UpdateToastSlotAcquisition: Sendable, Equatable {
    case acquired(stackOffsetBelow: CGFloat)
    case deferred
}

/// Legacy cross-process desktop slot registry retained for source compatibility. The default
/// in-window update prompt is scoped to one app window and no longer acquires desktop slots.
/// Stores state under `~/.config/mackit-updater/toast-slots.json`
/// (or `$XDG_CONFIG_HOME/mackit-updater/toast-slots.json`).
public final class UpdateToastSlotRegistry: @unchecked Sendable {
    public struct Entry: Codable, Sendable, Equatable {
        public let token: String
        public let pid: Int32
        public let bundleID: String
        public let height: Double
        public let updatedAt: Double
    }

    public static let defaultMaxVisibleCards = 3
    public static let defaultStaleEntryAge: TimeInterval = 24 * 3600

    private let directoryURL: URL
    private let slotsFileURL: URL
    private let lockFileURL: URL
    private let maxVisibleCards: Int
    private let staleEntryAge: TimeInterval
    private let currentPID: () -> Int32
    private let isProcessAlive: (Int32) -> Bool
    private let now: () -> Date
    private let notifySlotsChanged: () -> Void

    public init(
        directoryURL: URL? = nil,
        maxVisibleCards: Int = defaultMaxVisibleCards,
        staleEntryAge: TimeInterval = defaultStaleEntryAge,
        currentPID: @escaping () -> Int32 = { ProcessInfo.processInfo.processIdentifier },
        isProcessAlive: @escaping (Int32) -> Bool = UpdateToastSlotRegistry.defaultIsProcessAlive,
        now: @escaping () -> Date = Date.init,
        notifySlotsChanged: @escaping () -> Void = UpdateToastSlotRegistry.defaultNotifySlotsChanged
    ) {
        let resolvedDir = directoryURL ?? Self.defaultConfigDirectory()
        self.directoryURL = resolvedDir
        self.slotsFileURL = resolvedDir.appendingPathComponent("toast-slots.json")
        self.lockFileURL = resolvedDir.appendingPathComponent("toast-slots.lock")
        self.maxVisibleCards = max(1, maxVisibleCards)
        self.staleEntryAge = max(60, staleEntryAge)
        self.currentPID = currentPID
        self.isProcessAlive = isProcessAlive
        self.now = now
        self.notifySlotsChanged = notifySlotsChanged
    }

    /// Acquires or updates a vertical stack slot for `token`.
    /// Returns `.deferred` when `maxVisibleCards` other live prompts are already on screen.
    public func acquire(
        token: String,
        bundleID: String,
        height: CGFloat
    ) -> UpdateToastSlotAcquisition {
        withLockedEntries { entries in
            let timestamp = now().timeIntervalSince1970
            let normalizedHeight = Double(max(60, height))
            let pid = currentPID()

            if let existingIndex = entries.firstIndex(where: { $0.token == token }) {
                entries[existingIndex] = Entry(
                    token: token,
                    pid: pid,
                    bundleID: bundleID,
                    height: normalizedHeight,
                    updatedAt: timestamp
                )
                return .acquired(stackOffsetBelow: Self.offsetBelow(index: existingIndex, in: entries))
            }

            if entries.count >= maxVisibleCards {
                return .deferred
            }

            entries.append(
                Entry(
                    token: token,
                    pid: pid,
                    bundleID: bundleID,
                    height: normalizedHeight,
                    updatedAt: timestamp
                )
            )
            return .acquired(stackOffsetBelow: Self.offsetBelow(index: entries.count - 1, in: entries))
        }
    }

    /// Computes the current vertical offset for an already-acquired token without creating a new slot.
    public func currentOffset(for token: String) -> CGFloat? {
        withLockedEntries { entries in
            guard let index = entries.firstIndex(where: { $0.token == token }) else {
                return nil
            }
            return Self.offsetBelow(index: index, in: entries)
        }
    }

    /// Releases a previously acquired slot and notifies sibling processes so remaining cards reflow.
    public func release(token: String) {
        let removed: Bool = withLockedEntries { entries in
            let before = entries.count
            entries.removeAll { $0.token == token }
            return entries.count != before
        }
        if removed {
            notifySlotsChanged()
        }
    }

    /// Snapshot of currently live slot entries (pruning dead PIDs).
    public func activeEntries() -> [Entry] {
        withLockedEntries { entries in entries }
    }

    private static func offsetBelow(index: Int, in entries: [Entry]) -> CGFloat {
        guard index > 0 else { return 0 }
        var offset: CGFloat = 0
        for prior in entries[0..<index] {
            offset += CGFloat(prior.height) + UpdateToastPlacement.stackSpacing
        }
        return offset
    }

    private func withLockedEntries<T>(_ body: (inout [Entry]) -> T) -> T {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let fd = open(lockFileURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        if fd >= 0 {
            _ = flock(fd, LOCK_EX)
        }
        defer {
            if fd >= 0 {
                _ = flock(fd, LOCK_UN)
                close(fd)
            }
        }

        let cutoff = now().timeIntervalSince1970 - staleEntryAge
        var entries = readEntries().filter { entry in
            entry.updatedAt >= cutoff && isProcessAlive(entry.pid)
        }

        let result = body(&entries)
        writeEntries(entries)
        return result
    }

    private func readEntries() -> [Entry] {
        guard let data = try? Data(contentsOf: slotsFileURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data)
        else {
            return []
        }
        return decoded
    }

    private func writeEntries(_ entries: [Entry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: slotsFileURL, options: .atomic)
    }

    public static func defaultConfigDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let base: URL
        if let xdg = environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !xdg.isEmpty {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = homeDirectory.appendingPathComponent(".config", isDirectory: true)
        }
        return base.appendingPathComponent("mackit-updater", isDirectory: true)
    }

    public static func defaultIsProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    public static func defaultNotifySlotsChanged() {
        DistributedNotificationCenter.default().postNotificationName(
            .macKitUpdateToastSlotsChanged,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
