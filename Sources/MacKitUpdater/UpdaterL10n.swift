import Foundation

enum UpdaterL10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }

    static func promptTitle(appName: String) -> String {
        String(format: string("update.prompt.title"), appName)
    }

    static func versionLine(current: String?, target: String) -> String {
        let trimmedCurrent = current?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedCurrent.isEmpty, trimmedCurrent != target {
            return String(format: string("update.prompt.version.change"), trimmedCurrent, target)
        }
        return String(format: string("update.prompt.version.single"), target)
    }

    static var updateNow: String { string("update.prompt.button.update") }
    static var restartToUpdate: String { string("update.prompt.button.restartToUpdate") }
    static var later: String { string("update.prompt.button.later") }
    static var close: String { string("update.prompt.button.close") }

    static func notificationTitle(appName: String) -> String {
        String(format: string("update.notification.title"), appName)
    }

    static func notificationBody(version: String) -> String {
        String(format: string("update.notification.body"), version)
    }
}
