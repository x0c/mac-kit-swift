import MacKitLifecycle
import SwiftUI

@main
enum MyMenuBarAppEntry {
    @MainActor static func main() {
        MacScrollerPreference.install()
        MyMenuBarApp.main()
    }
}

struct MyMenuBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
        }
    }
}
