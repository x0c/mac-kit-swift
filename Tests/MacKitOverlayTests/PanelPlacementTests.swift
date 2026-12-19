import Foundation
import Testing
@testable import MacKitOverlay

@Suite("PanelPlacement")
struct PanelPlacementTests {
    @Test("anchors below top menu bar and clamps within visible screen")
    func topMenuBarAnchor() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let anchor = CGRect(x: 1380, y: 876, width: 24, height: 24)
        let size = CGSize(width: 300, height: 400)
        #expect(PanelPlacement.isMenuBarAnchor(anchor, screens: [screen]))
        #expect(PanelPlacement.growsDownward(anchor: anchor, screens: [screen]))
        let origin = PanelPlacement.origin(anchor: anchor, size: size, screens: [screen], visibleScreens: [visible], fallbackVisible: visible)
        #expect(origin.x == 1132)
        #expect(origin.y == 470)
    }

    @Test("falls back to centered top when anchor is degenerate")
    func degenerateAnchorFallsBack() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let origin = PanelPlacement.origin(anchor: .zero, size: CGSize(width: 300, height: 200), screens: [screen], visibleScreens: [visible], fallbackVisible: visible)
        #expect(origin.x == 570)
        #expect(origin.y == 669)
    }
}
