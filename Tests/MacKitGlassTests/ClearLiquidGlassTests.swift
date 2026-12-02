import AppKit
@testable import MacKitGlass
import Testing

// Test doubles simulate runtime-only Objective-C selectors to detect calls from
// MacKit. They are not part of the product target or an API recommendation.
@available(macOS 26.0, *)
@MainActor
private final class GlassSelectorProbe: NSGlassEffectView {
    private(set) var runtimeSelectorCalls = 0

    @objc(set_variant:)
    func recordVariant(_ value: Int) {
        runtimeSelectorCalls += 1
    }

    @objc(set_scrimState:)
    func recordScrim(_ value: Int) {
        runtimeSelectorCalls += 1
    }

    @objc(set_subduedState:)
    func recordSubdued(_ value: Int) {
        runtimeSelectorCalls += 1
    }

    func resetCalls() {
        runtimeSelectorCalls = 0
    }
}

@Suite("ClearLiquidGlass")
@MainActor
struct ClearLiquidGlassTests {
    @Test("Configures the owned glass with public properties without calling runtime-only setters")
    @available(macOS 26.0, *)
    func usesOnlyPublicProperties() {
        let glass = NSGlassEffectView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        glass.style = .regular
        glass.tintColor = .systemRed
        ClearLiquidGlass.apply(toGlass: glass)
        #expect(glass.style == .clear)
        #expect(glass.tintColor == .clear)

        // AppKit's public setters may themselves invoke private implementation
        // details. Compare against that system baseline rather than expecting zero.
        let control = GlassSelectorProbe(frame: glass.frame)
        control.style = .regular
        control.resetCalls()
        control.style = .clear
        control.tintColor = .clear
        let publicSetterCalls = control.runtimeSelectorCalls

        let observed = GlassSelectorProbe(frame: glass.frame)
        observed.style = .regular
        observed.resetCalls()
        ClearLiquidGlass.apply(toGlass: observed)
        #expect(observed.runtimeSelectorCalls == publicSetterCalls)
    }
}
