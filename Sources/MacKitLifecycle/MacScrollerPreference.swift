import Foundation

/// Installs macOS thin overlay scrollers for the current process without
/// fighting SwiftUI `List` layout updates. Call once during app startup before
/// AppKit reads the preferred scroller style.
public enum MacScrollerPreference {
    public static func install(userDefaults: UserDefaults = .standard) {
        var arguments = userDefaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleShowScrollBars"] = "WhenScrolling"
        userDefaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
}
