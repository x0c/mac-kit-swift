import AppKit
@testable import MacKitGlass
import Testing

// A test double records the selectors used by the previously shipped appearance.
@available(macOS 26.0, *)
@MainActor
private final class GlassSelectorProbe: NSGlassEffectView {
    private(set) var variants: [Int] = []
    private(set) var scrimStates: [Int] = []
    private(set) var subduedStates: [Int] = []

    @objc(set_variant:)
    func recordVariant(_ value: Int) {
        variants.append(value)
    }

    @objc(set_scrimState:)
    func recordScrim(_ value: Int) {
        scrimStates.append(value)
    }

    @objc(set_subduedState:)
    func recordSubdued(_ value: Int) {
        subduedStates.append(value)
    }

    func resetCalls() {
        variants.removeAll()
        scrimStates.removeAll()
        subduedStates.removeAll()
    }
}

@Suite("ClearLiquidGlass")
@MainActor
struct ClearLiquidGlassTests {
    @Test("Preserves the previously shipped clear-glass configuration")
    @available(macOS 26.0, *)
    func preservesShippedAppearanceConfiguration() {
        let frame = NSRect(x: 0, y: 0, width: 100, height: 50)
        let control = GlassSelectorProbe(frame: frame)
        control.style = .regular
        control.resetCalls()
        control.style = .clear
        control.tintColor = .clear

        let observed = GlassSelectorProbe(frame: frame)
        observed.style = .regular
        observed.resetCalls()
        ClearLiquidGlass.apply(toGlass: observed)

        // The probe intercepts AppKit's private variant setter, so its style getter is not
        // representative; the hierarchy test checks the style on a real NSGlassEffectView.
        #expect(observed.tintColor == .clear)
        #expect(observed.variants.count == control.variants.count + 1)
        #expect(observed.scrimStates.count == control.scrimStates.count + 1)
        #expect(observed.subduedStates.count == control.subduedStates.count + 1)
        #expect(observed.variants.last == 2)
        #expect(observed.scrimStates.last == 0)
        #expect(observed.subduedStates.last == 0)
    }

    @Test("Existing callers can configure glass inside their view hierarchy")
    @available(macOS 26.0, *)
    func preservesHierarchyEntryPoint() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 60))
        let container = NSView(frame: root.bounds)
        let glass = NSGlassEffectView(frame: container.bounds)
        glass.style = .regular
        glass.tintColor = .systemRed
        container.addSubview(glass)
        root.addSubview(container)

        ClearLiquidGlass.apply(in: root)

        #expect(glass.style == .clear)
        #expect(glass.tintColor == .clear)
    }
}
