import MacKitCore
import MacKitLifecycle
import SwiftUI

struct SettingsView: View {
    @State private var launchAtLoginEnabled = AppDelegate.shared?.launchAtLogin.isEffectivelyEnabled ?? false
    @State private var showMenuBarIcon = AppDelegate.shared?.host?.isIconVisible ?? true

    /// Declares every standard menu capability exposed in this settings window for compliance tests.
    static let exposedStandardSlots: Set<StandardMenuSlot> = [
        .launchAtLogin,
        .hideMenuBarIcon,
        .checkForUpdates,
        .quit
    ]

    var body: some View {
        Form {
            Section {
                Toggle("Launch at Login", isOn: $launchAtLoginEnabled)
                    .onChange(of: launchAtLoginEnabled) { _, newValue in
                        _ = AppDelegate.shared?.launchAtLogin.setEnabled(newValue)
                    }

                Toggle("Show Menu Bar Icon", isOn: $showMenuBarIcon)
                    .onChange(of: showMenuBarIcon) { _, newValue in
                        AppDelegate.shared?.host?.setIconVisible(newValue)
                    }
            }

            Section {
                HStack {
                    Text("MyMenuBarApp")
                        .fontWeight(.medium)
                    Spacer()
                    Button("Check for Updates…") {
                        AppDelegate.shared?.checkForUpdates()
                    }
                    Button("Quit") {
                        AppDelegate.shared?.requestTermination()
                    }
                }
            }
            .nativeOverlayScrollers()
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 440)
        .onAppear {
            if let delegate = AppDelegate.shared {
                delegate.launchAtLogin.refresh()
                launchAtLoginEnabled = delegate.launchAtLogin.isEffectivelyEnabled
                showMenuBarIcon = delegate.host?.isIconVisible ?? true
            }
        }
    }
}
