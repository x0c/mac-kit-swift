import Foundation

enum PermissionL10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }

    static func dragInstruction(appName: String, permissionTitle: String) -> String {
        String(format: string("guide.drag.instruction"), appName, permissionTitle)
    }

    static func toggleInstruction(appName: String, permissionTitle: String) -> String {
        // Note: English template is "Open System Settings and turn on %@ access for %@." (permission, app)
        // Chinese template is "打开系统设置，为 %@ 开启「%@」权限开关。" (app, permission)
        // Use positional format specifiers in strings or pass consistently via localized format.
        String(format: string("guide.toggle.instruction"), permissionTitle, appName)
    }

    static func automationInstruction(appName: String) -> String {
        String(format: string("guide.automation.instruction"), appName)
    }

    static func stepProgress(current: Int, total: Int) -> String {
        String(format: string("guide.step.progress"), current, total)
    }
}
