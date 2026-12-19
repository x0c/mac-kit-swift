import Foundation

/// Value snapshot displayed in the bottom-right floating update prompt.
public struct UpdatePromptInfo: Sendable, Equatable {
    public let appDisplayName: String
    public let currentVersion: String?
    public let targetDisplayVersion: String
    public let targetBuildVersion: String
    public let summary: String?
    public let isDownloadedReadyToInstall: Bool

    public init(
        appDisplayName: String,
        currentVersion: String?,
        targetDisplayVersion: String,
        targetBuildVersion: String,
        summary: String? = nil,
        isDownloadedReadyToInstall: Bool = false
    ) {
        self.appDisplayName = appDisplayName
        self.currentVersion = currentVersion
        self.targetDisplayVersion = targetDisplayVersion
        self.targetBuildVersion = targetBuildVersion
        self.summary = summary
        self.isDownloadedReadyToInstall = isDownloadedReadyToInstall
    }
}

/// How background-discovered updates are surfaced to the user.
public enum UpdateReminderPresentation: Sendable, Equatable {
    /// Non-activating bottom-right floating card on the primary display (recommended default).
    case floatingToast
    /// Legacy macOS UserNotifications banner only.
    case systemNotification
    /// Do not display a toast or notification; only update observable availability state.
    case silentStateOnly
}

/// Unified asynchronous check cadence and non-intrusive reminder behavior.
public struct UpdateReminderPolicy: Sendable, Equatable {
    public let presentation: UpdateReminderPresentation
    public let checkOnLaunch: Bool
    public let launchCheckDelay: TimeInterval
    public let loginLaunchCheckDelay: TimeInterval
    /// Retained for source compatibility; launch checks no longer skip a recently persisted check.
    public let launchCheckThrottleInterval: TimeInterval
    public let scheduledCheckInterval: TimeInterval
    public let checkOnWake: Bool
    public let wakeCheckDelay: TimeInterval
    public let snoozeDuration: TimeInterval
    public let deferDuringFullScreen: Bool

    public init(
        presentation: UpdateReminderPresentation = .floatingToast,
        checkOnLaunch: Bool = true,
        launchCheckDelay: TimeInterval = 0,
        loginLaunchCheckDelay: TimeInterval = 0,
        launchCheckThrottleInterval: TimeInterval = 0,
        scheduledCheckInterval: TimeInterval = 30 * 60,
        checkOnWake: Bool = true,
        wakeCheckDelay: TimeInterval = 8,
        snoozeDuration: TimeInterval = 24 * 3600,
        deferDuringFullScreen: Bool = true
    ) {
        self.presentation = presentation
        self.checkOnLaunch = checkOnLaunch
        self.launchCheckDelay = max(0, launchCheckDelay)
        self.loginLaunchCheckDelay = max(0, loginLaunchCheckDelay)
        self.launchCheckThrottleInterval = max(0, launchCheckThrottleInterval)
        self.scheduledCheckInterval = max(30 * 60, scheduledCheckInterval)
        self.checkOnWake = checkOnWake
        self.wakeCheckDelay = max(0, wakeCheckDelay)
        self.snoozeDuration = max(60, snoozeDuration)
        self.deferDuringFullScreen = deferDuringFullScreen
    }

    /// Standard proactive floating update toast + 30-minute async check cadence.
    public static func floatingToast(
        checkOnLaunch: Bool = true,
        scheduledCheckInterval: TimeInterval = 30 * 60,
        snoozeDuration: TimeInterval = 24 * 3600,
        deferDuringFullScreen: Bool = true
    ) -> UpdateReminderPolicy {
        UpdateReminderPolicy(
            presentation: .floatingToast,
            checkOnLaunch: checkOnLaunch,
            scheduledCheckInterval: scheduledCheckInterval,
            snoozeDuration: snoozeDuration,
            deferDuringFullScreen: deferDuringFullScreen
        )
    }

    /// Legacy UserNotifications banner mode with the same async check cadence.
    public static func systemNotification(
        checkOnLaunch: Bool = true,
        scheduledCheckInterval: TimeInterval = 30 * 60
    ) -> UpdateReminderPolicy {
        UpdateReminderPolicy(
            presentation: .systemNotification,
            checkOnLaunch: checkOnLaunch,
            scheduledCheckInterval: scheduledCheckInterval
        )
    }
}

/// Persists per-build snooze deadlines when the user clicks "Later" or closes the prompt.
public final class UpdateSnoozeStore: @unchecked Sendable {
    private enum Keys {
        static let buildVersion = "MacKitUpdater.snoozedBuildVersion"
        static let snoozedUntil = "MacKitUpdater.snoozedUntil"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func shouldSuppressPrompt(forBuildVersion buildVersion: String, now: Date = Date()) -> Bool {
        let normalized = buildVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        guard let storedVersion = defaults.string(forKey: Keys.buildVersion),
              storedVersion == normalized,
              let until = defaults.object(forKey: Keys.snoozedUntil) as? Date
        else {
            return false
        }
        return now < until
    }

    public func recordSnooze(forBuildVersion buildVersion: String, duration: TimeInterval, now: Date = Date()) {
        let normalized = buildVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        defaults.set(normalized, forKey: Keys.buildVersion)
        defaults.set(now.addingTimeInterval(max(0, duration)), forKey: Keys.snoozedUntil)
    }

    public func clear() {
        defaults.removeObject(forKey: Keys.buildVersion)
        defaults.removeObject(forKey: Keys.snoozedUntil)
    }
}

/// Extracts a concise plain-text release summary (up to ~140 chars) from Sparkle HTML/text/Markdown descriptions.
/// Automatically selects the Chinese or English section in bilingual release notes based on preferred language.
public enum UpdatePromptSummaryExtractor {
    public static func extract(
        from rawDescription: String?,
        maxLength: Int = 140,
        preferChinese: Bool = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    ) -> String? {
        guard let rawDescription, !rawDescription.isEmpty else { return nil }

        // Remove <style> / <script> blocks before stripping remaining tags.
        var cleaned = rawDescription.replacingOccurrences(
            of: "<(style|script)[^>]*>[\\s\\S]*?</\\1>",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        // Turn block separators into line breaks so list items stay readable.
        cleaned = cleaned.replacingOccurrences(
            of: "</?(p|div|br|li|h[1-6]|ul|ol)[^>]*>",
            with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
        // Strip remaining HTML tags.
        cleaned = cleaned.replacingOccurrences(
            of: "<[^>]+>",
            with: " ",
            options: .regularExpression
        )
        // Decode common HTML entities.
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'")
        ]
        for (entity, replacement) in entities {
            cleaned = cleaned.replacingOccurrences(of: entity, with: replacement)
        }

        let rawLines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let scopedLines = selectLanguageSection(from: rawLines, preferChinese: preferChinese)

        let lines = scopedLines
            .map { line -> String in
                var trimmed = line
                // Strip leading markdown heading / bullet prefixes.
                trimmed = trimmed.replacingOccurrences(
                    of: "^(#{1,6}\\s+|[-*•]\\s+)",
                    with: "",
                    options: .regularExpression
                )
                return trimmed.replacingOccurrences(
                    of: "\\s+",
                    with: " ",
                    options: .regularExpression
                )
            }
            .filter { line in
                !line.isEmpty && !isBoilerplateHeading(line)
            }

        guard !lines.isEmpty else { return nil }
        let joined = lines.prefix(2).joined(separator: " · ")
        guard joined.count > maxLength else { return joined }

        let endIndex = joined.index(joined.startIndex, offsetBy: max(1, maxLength - 1))
        return String(joined[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func selectLanguageSection(from lines: [String], preferChinese: Bool) -> [String] {
        guard let zhHeadingIndex = lines.firstIndex(where: isChineseSectionHeading) else {
            return lines
        }
        if preferChinese {
            let after = Array(lines.dropFirst(zhHeadingIndex + 1))
            return after.isEmpty ? lines : after
        } else {
            let before = Array(lines.prefix(zhHeadingIndex))
            return before.isEmpty ? lines : before
        }
    }

    private static func isChineseSectionHeading(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(
            of: "^#{1,6}\\s*",
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return stripped == "简体中文" || stripped == "中文" || stripped == "中文说明" || stripped == "chinese"
    }

    private static func isBoilerplateHeading(_ line: String) -> Bool {
        let lower = line.lowercased()
        let ignored = [
            "what's new",
            "whats new",
            "release notes",
            "changelog",
            "changes",
            "changed",
            "added",
            "fixed",
            "improved",
            "new",
            "known trade-off",
            "known issues",
            "简体中文",
            "中文",
            "更新日志",
            "更新内容",
            "版本说明"
        ]
        if ignored.contains(lower) {
            return true
        }
        // Skip bare version headings like "v1.2.3", "Version 1.2.3", or "NeatGit 0.1.2".
        if lower.range(of: "^([a-z0-9._\\-\\s]{0,20}\\s+)?v?\\d+(\\.\\d+)+([\\s\\-].*)?$", options: .regularExpression) != nil
            && line.count <= 28 {
            return true
        }
        return false
    }
}
