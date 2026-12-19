import Foundation

enum PermissionL10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }

    static func dragInstruction(appName: String, permissionTitle: String) -> String {
        String(format: string("guide.drag.instruction"), appName, permissionTitle)
    }

    static func toggleInstruction(appName: String, permissionTitle: String) -> String {
        String(format: string("guide.toggle.instruction"), permissionTitle, appName)
    }

    static func automationInstruction(appName: String) -> String {
        String(format: string("guide.automation.instruction"), appName)
    }

    static func stepProgress(current: Int, total: Int) -> String {
        String(format: string("guide.step.progress"), current, total)
    }

    static func stepClickAdd(listName: String) -> String {
        String(format: string("guide.step.clickAddBelow"), listName)
    }

    static func stepDragApp(appName: String) -> String {
        String(format: string("guide.step.dragApp"), appName)
    }

    static func stepTurnOnSwitch(appName: String) -> String {
        String(format: string("guide.step.turnOnSwitch"), appName)
    }

    static func stepLocateApp(appName: String, listName: String) -> String {
        String(format: string("guide.step.locateApp"), appName, listName)
    }

    static func stepSelectRecentlyRequested(appName: String) -> String {
        String(format: string("guide.step.macos27_3.selectApp"), appName)
    }

    static func stepOpenFromPrivacyRoot(listName: String) -> String {
        String(format: string("guide.step.macos27_3.openFromPrivacyRoot"), listName)
    }

    static func onboardingTitle(appName: String) -> String {
        String(format: string("onboarding.title"), appName)
    }

    static func onboardingSubtitle(appName: String) -> String {
        String(format: string("onboarding.subtitle"), appName)
    }
}
