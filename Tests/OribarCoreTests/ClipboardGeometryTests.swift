import CoreGraphics
import Foundation
import Testing
@testable import OribarCore

@Suite("Clipboard placement clamping")
struct ClipboardGeometryTests {
    private let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    private let list = ClipboardGeometry.listPanelSize

    @Test func originInsideScreenIsKept() {
        let origin = CGPoint(x: 300, y: 100)
        let out = ClipboardGeometry.clampedOrigin(origin, size: list, topReserve: ClipboardGeometry.listStackTopReserve, in: [screen])
        #expect(out == origin)
    }

    @Test func originDraggedOffEveryEdgeIsPulledBackOnScreen() {
        let reserve = ClipboardGeometry.listStackTopReserve
        let off = ClipboardGeometry.clampedOrigin(CGPoint(x: -500, y: -900), size: list, topReserve: reserve, in: [screen])
        #expect(off == CGPoint(x: 0, y: 25))

        let far = ClipboardGeometry.clampedOrigin(CGPoint(x: 5000, y: 5000), size: list, topReserve: reserve, in: [screen])
        #expect(far.x == screen.maxX - list.width)
        // The search pill / group bar stacked above the list must stay on screen too.
        #expect(far.y + list.height + reserve == screen.maxY)
    }

    @Test func picksTheScreenHoldingMostOfThePanel() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        // Panel straddles the seam but mostly sits on the right monitor; y is too high for the right one.
        let out = ClipboardGeometry.clampedOrigin(CGPoint(x: 1500, y: 900), size: list, topReserve: 0, in: [left, right])
        #expect(out.x == 1500)
        #expect(out.y == right.maxY - list.height)
    }

    @Test func panelLargerThanScreenPinsToOrigin() {
        // Smaller than the 830×207 card strip in both dimensions.
        let tiny = CGRect(x: 0, y: 0, width: 600, height: 150)
        let out = ClipboardGeometry.clampedOrigin(CGPoint(x: 90, y: 90), size: ClipboardGeometry.cardStripSize, in: [tiny])
        #expect(out == CGPoint(x: 0, y: 0))
    }

    @Test func noKnownScreenLeavesOriginUntouched() {
        let origin = CGPoint(x: 12, y: 34)
        #expect(ClipboardGeometry.clampedOrigin(origin, size: list, in: []) == origin)
    }
}
