#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import MacKitLifecycle

@Suite("NativeOverlayScrollers")
@MainActor
struct NativeOverlayScrollersTests {
    private func drainMainQueue() async {
        for _ in 0..<3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }
    }

    @Test("marker view is hit-test transparent")
    func markerViewIsHitTestTransparent() {
        let view = NativeOverlayScrollerView(frame: .zero)
        #expect(view.hitTest(.zero) == nil)
    }

    @Test("marker defers overlay style off synchronous attachment and recovers after preference change")
    func markerDefersAndRecovers() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy

        let doc = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
        scroll.documentView = doc

        let marker = NativeOverlayScrollerView(frame: .zero)
        doc.addSubview(marker)

        // Must not mutate scrollerStyle synchronously during attachment.
        #expect(scroll.scrollerStyle == .legacy)

        await drainMainQueue()
        #expect(scroll.scrollerStyle == .overlay)

        // Flip back to legacy and post preferred style change notification.
        scroll.scrollerStyle = .legacy
        NotificationCenter.default.post(
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil
        )
        await drainMainQueue()
        #expect(scroll.scrollerStyle == .overlay)
    }

    @Test("marker does not contest NSTableView-backed scroll views")
    func markerExcludesTableViews() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy

        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
        scroll.documentView = table

        let marker = NativeOverlayScrollerView(frame: .zero)
        table.addSubview(marker)

        await drainMainQueue()
        #expect(scroll.scrollerStyle == .legacy)
    }

    @Test("marker and associated owner do not create a retain cycle")
    func noRetainCycle() async {
        weak var weakScroll: NSScrollView?
        weak var weakMarker: NativeOverlayScrollerView?

        do {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
            let doc = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 500))
            scroll.documentView = doc
            let marker = NativeOverlayScrollerView(frame: .zero)
            doc.addSubview(marker)
            weakScroll = scroll
            weakMarker = marker
            await drainMainQueue()
        }

        await drainMainQueue()
        #expect(weakScroll == nil)
        #expect(weakMarker == nil)
    }

    @Test("enforceOverlay switches AppKit scroll view including NSTableView and recovers")
    func enforceOverlayOnTableView() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy

        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
        scroll.documentView = table

        MacScrollerPreference.enforceOverlay(on: scroll)
        #expect(scroll.scrollerStyle == .overlay)

        scroll.scrollerStyle = .legacy
        NotificationCenter.default.post(
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil
        )
        await drainMainQueue()
        #expect(scroll.scrollerStyle == .overlay)
    }
}
#endif
