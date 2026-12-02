import AppKit

/// Configures an explicitly owned AppKit glass view using public properties.
/// SwiftUI clients should use `glassEffect(.clear, in:)` on their own content.
@available(macOS 26.0, *)
@MainActor
public enum ClearLiquidGlass {
    public static func apply(toGlass glass: NSGlassEffectView) {
        glass.style = .clear
        glass.tintColor = .clear
    }
}
