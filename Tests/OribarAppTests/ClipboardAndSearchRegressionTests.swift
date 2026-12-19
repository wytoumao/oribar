import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import OribarAppRuntime
@testable import OribarClipboard
@testable import OribarCore
@testable import OribarUI

extension OribarAppIntegrationTests {
    private final class RegressionMockPasteEventDispatcher: PasteEventDispatching, @unchecked Sendable {
        private let lock = NSLock()
        private var _sendCount = 0

        var sendCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return _sendCount
        }

        func sendPasteShortcut() -> Bool {
            lock.lock()
            _sendCount += 1
            lock.unlock()
            return true
        }
    }

    private struct RegressionIsolatedTestEnv {
        let rootDir: URL
        let settingsStore: SettingsStore
        let themeManager: ThemeManager
        let hotkeyManager: GlobalHotkeyManager

        @MainActor
        static func make() throws -> RegressionIsolatedTestEnv {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-regression-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let defaults = InMemoryUserDefaults()
            let store = SettingsStore(userDefaults: defaults, applicationSupportDirectory: root)
            let theme = ThemeManager(settingsStore: store)
            let hotkeys = GlobalHotkeyManager()
            return RegressionIsolatedTestEnv(
                rootDir: root,
                settingsStore: store,
                themeManager: theme,
                hotkeyManager: hotkeys
            )
        }

        @MainActor
        func cleanup(container: AppContainer? = nil) {
            container?.stopInteractiveServices()
            hotkeyManager.unregisterAll()
            try? FileManager.default.removeItem(at: rootDir)
        }
    }

    private static func makeImageData(width: Int, height: Int, utType: UTType) throws -> Data {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.92, green: 0.24, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, utType.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }

    @MainActor
    private static func pumpMainRunLoop(seconds: TimeInterval = 0.08) async throws {
        let steps = max(1, Int((seconds / 0.02).rounded()))
        for _ in 0..<steps {
            await Task.yield()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @MainActor
    private static func findEditableTextField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let tf = view as? NSTextField, tf.isEditable, tf.isEnabled, !tf.isHidden {
            return tf
        }
        for sub in view.subviews {
            if let hit = findEditableTextField(in: sub) {
                return hit
            }
        }
        return nil
    }

    // MARK: - BUG-O08: Clipboard list responsiveness, first-mouse & fresh first-item selection

    @Test @MainActor
    func clipboardListPanelSurvivesModifierReleaseAcceptsFirstMouseAndSelectsFirstItemImmediately() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let pb = InMemoryPasteboardClient()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: pb,
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }

        _ = try container.clipboardModule.clipboardStore.addText("First Older Item", at: Date().addingTimeInterval(-10))
        _ = try container.clipboardModule.clipboardStore.addText("Second Newer Item", at: Date().addingTimeInterval(-5))

        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .dynamicList
        vm.showGroupBar = true
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.12)

        let listPanel = try #require(NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.first(where: {
            $0.isVisible && $0.frame.size == ClipboardGeometry.listPanelSize
        }))
        let groupPanel = try #require(NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.first(where: {
            $0.isVisible && $0.frame.size == ClipboardGeometry.groupPillSize
        }))

        let listContent = try #require(listPanel.contentView)
        let listHostIDBefore = ObjectIdentifier(listContent)

        // First click in non-key list panel must not require an activation click first
        #expect(listContent.acceptsFirstMouse(for: nil) == true)
        #expect(listPanel.isMovableByWindowBackground == false)
        #expect(listPanel.becomesKeyOnlyIfNeeded == true)

        // Releasing Shift+Cmd right after opening via hotkey must NOT destroy/recreate listPanel's NSHostingView
        env.hotkeyManager.setModifierHoldStateForTesting(ModifierHoldState(isCommandHeld: true, isShiftHeld: true))
        try await Self.pumpMainRunLoop(seconds: 0.04)
        env.hotkeyManager.setModifierHoldStateForTesting(.none)
        try await Self.pumpMainRunLoop(seconds: 0.04)
        let listHostIDAfter = listPanel.contentView.map { ObjectIdentifier($0) }
        #expect(listHostIDAfter == listHostIDBefore)

        // Changing focused item must NOT recreate groupPanel's NSHostingView
        let groupHostIDBefore = ObjectIdentifier(try #require(groupPanel.contentView))
        vm.moveSelection(delta: 1)
        try await Self.pumpMainRunLoop(seconds: 0.04)
        let groupHostIDAfter = groupPanel.contentView.map { ObjectIdentifier($0) }
        #expect(groupHostIDAfter == groupHostIDBefore)

        // Hide clipboard, simulate a brand new copy without polling first, then reopen:
        // newest item must be synced to index 0 and focused immediately.
        controller.hideAll()
        pb.simulateExternalCopy(PasteboardPayload(plainText: "Freshly Copied Item"))
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.12)

        #expect(vm.items.first?.text == "Freshly Copied Item")
        #expect(vm.focusedItemID == vm.items.first?.id)
    }

    // MARK: - BUG-O30: Clipboard window could not be moved (stack drags as one group, position remembered)

    @MainActor
    private static func visibleFloatingPanel(size: CGSize) -> OribarFloatingPanel? {
        NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.first {
            $0.isVisible && $0.frame.size == size
        }
    }

    /// Delivers a real left-mouse event through `NSWindow.sendEvent` (hit-testing included), like a physical drag.
    @MainActor
    private static func sendMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
    }

    @Test @MainActor
    func clipboardDragMovesListStackAsGroupAndRemembersPosition() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let pb = InMemoryPasteboardClient()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: pb,
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }

        _ = try container.clipboardModule.clipboardStore.addText("Drag Me Around", at: Date())
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .dynamicList
        vm.showGroupBar = true
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.15)

        let pill = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.searchPillSize))
        let list = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.listPanelSize))
        let group = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.groupPillSize))
        let pillBefore = pill.frame.origin
        let listBefore = list.frame.origin
        let groupBefore = group.frame.origin

        // Hit-testing: grip + pill edge are drag regions, but the search field itself must stay a text field
        // (clicking/selecting text must never drag the window).
        // (Matched by type name so this file still compiles against historical commits during bug replay.)
        let pillContent = try #require(pill.contentView)
        let midY = ClipboardGeometry.searchPillSize.height / 2
        func isDragRegion(at point: NSPoint) -> Bool {
            pillContent.hitTest(point).map { String(describing: type(of: $0)).contains("WindowDragRegion") } ?? false
        }
        #expect(isDragRegion(at: NSPoint(x: 4, y: midY)), "BUG-O30: pill edge is not a drag region")
        for x in stride(from: 12.0, through: 26.0, by: 2.0) {
            #expect(isDragRegion(at: NSPoint(x: x, y: midY)), "BUG-O30: drag grip is not a drag region at x=\(x)")
        }
        #expect(!isDragRegion(at: NSPoint(x: 200, y: midY)), "search field must not act as a drag region")

        // User grabs the empty left edge of the search pill and drags it down-right. Down, not up: the stack is
        // 630 pt tall and opens 40 pt above the bottom of the visible frame, so on a 768 pt screen (CI) a drag
        // upward leaves the screen and the reopened clipboard is, by design, pulled back instead of staying put.
        let grab = NSPoint(x: 4, y: ClipboardGeometry.searchPillSize.height / 2)
        let delta = CGSize(width: 80, height: -30)
        try Self.sendMouse(.leftMouseDown, at: grab, in: pill)
        try Self.sendMouse(.leftMouseDragged, at: NSPoint(x: grab.x + delta.width, y: grab.y + delta.height), in: pill)
        try Self.sendMouse(.leftMouseUp, at: NSPoint(x: grab.x + delta.width, y: grab.y + delta.height), in: pill)
        try await Self.pumpMainRunLoop(seconds: 0.06)

        #expect(abs(pill.frame.origin.x - (pillBefore.x + delta.width)) < 0.5, "BUG-O30: search pill did not follow the drag")
        #expect(abs(pill.frame.origin.y - (pillBefore.y + delta.height)) < 0.5, "BUG-O30: search pill did not follow the drag")
        #expect(abs(list.frame.origin.x - (listBefore.x + delta.width)) < 0.5, "BUG-O30: list panel did not move with the stack")
        #expect(abs(list.frame.origin.y - (listBefore.y + delta.height)) < 0.5, "BUG-O30: list panel did not move with the stack")
        #expect(abs(group.frame.origin.x - (groupBefore.x + delta.width)) < 0.5, "BUG-O30: group bar did not move with the stack")
        #expect(abs(group.frame.origin.y - (groupBefore.y + delta.height)) < 0.5, "BUG-O30: group bar did not move with the stack")

        // Closing and reopening the clipboard keeps the position the user chose.
        let movedListOrigin = list.frame.origin
        controller.hideAll()
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.15)
        let listAfterReopen = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.listPanelSize))
        #expect(abs(listAfterReopen.frame.origin.x - movedListOrigin.x) < 0.5, "BUG-O30: reopened clipboard forgot its moved position")
        #expect(abs(listAfterReopen.frame.origin.y - movedListOrigin.y) < 0.5, "BUG-O30: reopened clipboard forgot its moved position")
    }

    @Test @MainActor
    func clipboardDragMovesCardStripAndRemembersPosition() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let pb = InMemoryPasteboardClient()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: pb,
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }

        _ = try container.clipboardModule.clipboardStore.addText("Card Drag", at: Date())
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .card
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.15)

        let strip = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.cardStripSize))
        let before = strip.frame.origin

        // Grab the empty left edge of the strip's search header row.
        let grab = NSPoint(x: 4, y: ClipboardGeometry.cardStripSize.height - 21)
        let delta = CGSize(width: 60, height: 20)
        try Self.sendMouse(.leftMouseDown, at: grab, in: strip)
        try Self.sendMouse(.leftMouseDragged, at: NSPoint(x: grab.x + delta.width, y: grab.y + delta.height), in: strip)
        try Self.sendMouse(.leftMouseUp, at: NSPoint(x: grab.x + delta.width, y: grab.y + delta.height), in: strip)
        try await Self.pumpMainRunLoop(seconds: 0.06)

        #expect(abs(strip.frame.origin.x - (before.x + delta.width)) < 0.5, "BUG-O30: card strip did not follow the drag")
        #expect(abs(strip.frame.origin.y - (before.y + delta.height)) < 0.5, "BUG-O30: card strip did not follow the drag")

        let moved = strip.frame.origin
        controller.hideAll()
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.15)
        let reopened = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.cardStripSize))
        #expect(abs(reopened.frame.origin.x - moved.x) < 0.5, "BUG-O30: reopened card strip forgot its moved position")
        #expect(abs(reopened.frame.origin.y - moved.y) < 0.5, "BUG-O30: reopened card strip forgot its moved position")
    }

    /// The grip must actually be DRAWN (a nonexistent SF Symbol once rendered nothing while hit-testing still passed).
    @Test @MainActor
    func clipboardDragMovesGripIsVisibleInSearchPillAndCardHeader() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController

        func distinctColors(in view: NSView, rect: NSRect) -> Int {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return 0 }
            view.cacheDisplay(in: rect, to: rep)
            var seen = Set<[UInt8]>()
            for x in 0..<rep.pixelsWide {
                for y in 0..<rep.pixelsHigh {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    seen.insert([UInt8(c.redComponent * 255), UInt8(c.greenComponent * 255), UInt8(c.blueComponent * 255), UInt8(c.alphaComponent * 255)])
                }
            }
            return seen.count
        }

        // List mode: grip area of the search pill (x 12...26, vertically centered).
        vm.viewMode = .dynamicList
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let pill = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.searchPillSize))
        let pillView = try #require(pill.contentView)
        let pillGrip = NSRect(x: 12, y: ClipboardGeometry.searchPillSize.height / 2 - 12, width: 14, height: 24)
        #expect(distinctColors(in: pillView, rect: pillGrip) > 1, "BUG-O30: grip glyph is not drawn in the search pill")

        // Card mode: grip area of the strip's header row.
        controller.hideAll()
        vm.viewMode = .card
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let strip = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.cardStripSize))
        let stripView = try #require(strip.contentView)
        // Header row is the top 42 pt; NSHostingView may be flipped (origin top-left) or not.
        let stripGripY = stripView.isFlipped ? 21 - 12 : ClipboardGeometry.cardStripSize.height - 21 - 12
        let stripGrip = NSRect(x: 14, y: stripGripY, width: 14, height: 24)
        #expect(distinctColors(in: stripView, rect: stripGrip) > 1, "BUG-O30: grip glyph is not drawn in the card header")
    }

    // MARK: - BUG-O31: Card view search row must stay at the top when there are no results

    @Test @MainActor
    func clipboardCardHeaderStaysPinnedToTopWhenThereAreNoResults() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .card
        controller.show()   // fresh isolated store: zero history items => empty card list
        try await Self.pumpMainRunLoop(seconds: 0.25)

        let strip = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.cardStripSize))
        func firstEditableField(in view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let tf = view as? NSTextField, tf.isEditable { return tf }
            for sub in view.subviews { if let hit = firstEditableField(in: sub) { return hit } }
            return nil
        }
        let field = try #require(firstEditableField(in: strip.contentView))
        let frame = field.convert(field.bounds, to: nil)   // window coords, origin bottom-left
        let distanceFromTop = strip.frame.height - frame.maxY
        #expect(distanceFromTop >= 0 && distanceFromTop < 42, "BUG-O31: card-view search field drifted \(distanceFromTop) pt below the strip top (expected inside the 42 pt header row)")
    }

    // MARK: - BUG-O32: hiding the clipboard while a drag is in progress must not resurrect panels on mouse-up

    @Test @MainActor
    func clipboardHideDuringDragLeavesNoGhostPanelsAfterMouseUp() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }
        // Other tests in the same process can leave unrelated floating panels (HUD / toast) on screen: ignore those.
        let unrelatedVisiblePanels = Set(NSApplication.shared.windows.compactMap { $0 as? OribarFloatingPanel }.filter(\.isVisible).map(ObjectIdentifier.init))
        _ = try container.clipboardModule.clipboardStore.addText("Ghost Probe Item", at: Date())
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .dynamicList
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.2)
        vm.isPreviewPopoverVisible = true
        vm.isSequentialModeActive = true
        try await Self.pumpMainRunLoop(seconds: 0.2)

        let pill = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.searchPillSize))
        #expect(Self.visibleFloatingPanel(size: ClipboardGeometry.previewPopoverSize) != nil, "precondition: preview panel is open")
        #expect(Self.visibleFloatingPanel(size: CGSize(width: 340, height: 480)) != nil, "precondition: sequential panel is open")
        let grab = NSPoint(x: 4, y: ClipboardGeometry.searchPillSize.height / 2)
        try Self.sendMouse(.leftMouseDown, at: grab, in: pill)
        try Self.sendMouse(.leftMouseDragged, at: NSPoint(x: grab.x + 30, y: grab.y + 10), in: pill)

        // The clipboard gets closed (Esc / hotkey toggle) while the button is still held ...
        controller.hideAll()
        // On a real desktop AppKit can also bring the pressed window (the pill) back at the release (seen live).
        pill.orderFront(nil)
        // ... and the system still delivers the mouse-up to the view that got the mouse-down. (A synthetic
        // NSWindow.sendEvent is dropped for an ordered-out window in tests, so call what that view's mouseUp does.)
        try Self.sendMouse(.leftMouseUp, at: NSPoint(x: grab.x + 30, y: grab.y + 10), in: pill)
        // Deliver the mouse-up straight to the drag region (matched by type name: this file is also compiled against
        // older commits by the bug-replay gate, where the type does not exist).
        let upEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: grab.x + 30, y: grab.y + 10), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pill.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        ))
        func dragRegions(in view: NSView) -> [NSView] {
            (String(describing: type(of: view)).contains("WindowDragRegionView") ? [view] : []) + view.subviews.flatMap(dragRegions(in:))
        }
        for region in dragRegions(in: try #require(pill.contentView)) { region.mouseUp(with: upEvent) }

        // Checked immediately: on a real desktop the resurrected panels are not always cleaned up afterwards.
        let ghosts = NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.filter { $0.isVisible && $0 !== pill && !unrelatedVisiblePanels.contains(ObjectIdentifier($0)) }
        #expect(ghosts.isEmpty, "BUG-O32: \(ghosts.count) clipboard panel(s) came back after hide + mouse-up: \(ghosts.map { $0.frame.size })")
        #expect(!controller.isVisible, "BUG-O32: clipboard reports visible after hide + mouse-up")

        // The pressed window itself (the search pill) is also brought back by AppKit around the release (seen live on
        // 1.0.2 and in the full-suite run): once the button is up it must be hidden again, shortly after.
        try await Self.pumpMainRunLoop(seconds: 0.3)
        let pillGhosts = NSApplication.shared.windows.compactMap { $0 as? OribarFloatingPanel }
            .filter { $0.isVisible && !unrelatedVisiblePanels.contains(ObjectIdentifier($0)) }
        #expect(pillGhosts.isEmpty, "BUG-O32: \(pillGhosts.count) panel(s) still on screen after the released drag: \(pillGhosts.map { $0.frame.size })")
    }

    // MARK: - BUG-O33: sequential panel must not be placed on top of the list when the preview sits on the left

    @Test @MainActor
    func clipboardSequentialPanelNeverCoversListWhenPreviewFlipsLeft() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }
        _ = try container.clipboardModule.clipboardStore.addText("Overlap Probe Item", at: Date())
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .dynamicList
        vm.showGroupBar = true
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.2)

        // Park the whole stack against the right screen edge (where a user can drag it to), so the preview flips to the left.
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let list = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.listPanelSize))
        let dx = (visible.maxX - 20 - list.frame.width) - list.frame.minX
        for size in [ClipboardGeometry.groupPillSize, ClipboardGeometry.searchPillSize, ClipboardGeometry.listPanelSize] {
            let panel = try #require(Self.visibleFloatingPanel(size: size))
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX + dx, y: panel.frame.minY))
        }
        vm.isPreviewPopoverVisible = true
        try await Self.pumpMainRunLoop(seconds: 0.15)
        vm.isSequentialModeActive = true
        try await Self.pumpMainRunLoop(seconds: 0.2)

        let preview = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.previewPopoverSize))
        let sequential = try #require(Self.visibleFloatingPanel(size: CGSize(width: 340, height: 480)))
        #expect(preview.frame.maxX <= list.frame.minX + 0.5, "precondition: preview should have flipped to the left of the list")
        let overlap = list.frame.intersection(sequential.frame)
        let area = overlap.isNull ? 0 : overlap.width * overlap.height
        #expect(area == 0, "BUG-O33: sequential panel covers \(Int(area)) pt² of the list (list \(list.frame), sequential \(sequential.frame))")
    }

    // MARK: - BUG-O09: Clipboard image selection copies/pastes real image data (even with Default Plain Text = true)

    @Test @MainActor
    func clipboardImageSelectionCopiesAndPastesImageDataUnderDefaultPlainTextAndShortcuts() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        env.settingsStore.update { $0.clipboardDefaultPlainText = true }

        let uniquePB = NSPasteboard.withUniqueName()
        let pbClient = SystemPasteboardClient(
            pasteboard: uniquePB,
            frontmostAppProvider: { ("com.apple.Preview", "Preview") }
        )
        let mockDispatcher = RegressionMockPasteEventDispatcher()
        let pasteboardDir = env.rootDir.appendingPathComponent("Pasteboard", isDirectory: true)
        try FileManager.default.createDirectory(at: pasteboardDir, withIntermediateDirectories: true)

        let sqlite = try SQLiteStore.inMemory()
        let module = try OribarClipboardModule(
            sqliteStore: sqlite,
            storageDirectory: pasteboardDir,
            pasteboardClient: pbClient,
            pasteEventDispatcher: mockDispatcher,
            configuration: ClipboardConfiguration(snapshot: env.settingsStore.snapshot)
        )
        let adapter = ClipboardAdapter(
            clipboardStore: module.clipboardStore,
            sequentialQueue: module.sequentialQueue,
            sqliteStore: sqlite,
            storageDirectory: pasteboardDir
        )
        let vm = ClipboardViewModel(settingsStore: env.settingsStore, service: adapter)
        let controller = ClipboardWindowController(
            viewModel: vm,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager
        )
        vm.onDismiss = { [weak controller] in controller?.hideAll() }

        defer {
            controller.hideAll()
            module.stopMonitoring()
            env.cleanup()
        }

        // Capture a PNG image (empty plainText, nil ocrText)
        let pngData = try Self.makeImageData(width: 32, height: 32, utType: .png)
        uniquePB.clearContents()
        uniquePB.setData(pngData, forType: .png)
        let captured = try #require(try module.clipboardStore.pollOnce())
        #expect(captured.kind == .image)

        let imageDTO = adapter.makeDTO(from: captured)

        // 1. Direct paste with plainText: true (legacy defaultPlainText path) must NEVER wipe pasteboard with ""
        uniquePB.clearContents()
        uniquePB.setString("stale-before-paste", forType: .string)
        await adapter.paste(item: imageDTO, plainText: true)
        #expect(uniquePB.data(forType: .png) != nil)
        #expect(uniquePB.data(forType: .tiff) != nil)
        #expect(uniquePB.pasteboardItems?.count == 1)

        // 2. TIFF-only writePayload must populate BOTH PNG and TIFF in a single pasteboard item
        let tiffData = try Self.makeImageData(width: 24, height: 24, utType: .tiff)
        _ = pbClient.writePayload(PasteboardPayload(imageData: tiffData, imageUTI: "public.tiff"))
        #expect(uniquePB.data(forType: .png) != nil)
        #expect(uniquePB.data(forType: .tiff) != nil)
        #expect(uniquePB.pasteboardItems?.count == 1)

        // 3. Selecting image in ClipboardWindowController and pressing Cmd+C copies image without synthetic Cmd+V
        vm.viewMode = .dynamicList
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.12)
        vm.focusedItemID = imageDTO.id
        vm.selectedItemIDs = [imageDTO.id]

        uniquePB.clearContents()
        uniquePB.setString("stale-before-cmd-c", forType: .string)
        let sendCountBeforeCmdC = mockDispatcher.sendCount
        let cmdC = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
            context: nil,
            characters: "c",
            charactersIgnoringModifiers: "c",
            isARepeat: false,
            keyCode: 8
        ))
        NSApp.sendEvent(cmdC)
        try await Self.pumpMainRunLoop(seconds: 0.14)
        #expect(uniquePB.data(forType: .png) != nil)
        #expect(uniquePB.data(forType: .tiff) != nil)
        #expect(mockDispatcher.sendCount == sendCountBeforeCmdC)

        // 4. Selecting image in ClipboardWindowController and pressing Cmd+V writes image data to pasteboard
        if !controller.isVisible {
            controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.12)
        }
        vm.focusedItemID = imageDTO.id
        vm.selectedItemIDs = [imageDTO.id]

        uniquePB.clearContents()
        uniquePB.setString("stale-before-cmd-v", forType: .string)
        let cmdV = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
            context: nil,
            characters: "v",
            charactersIgnoringModifiers: "v",
            isARepeat: false,
            keyCode: 9
        ))
        NSApp.sendEvent(cmdV)
        try await Self.pumpMainRunLoop(seconds: 0.28)
        #expect(uniquePB.data(forType: .png) != nil)
        #expect(uniquePB.data(forType: .tiff) != nil)
        #expect(uniquePB.pasteboardItems?.count == 1)

        // 5. Launcher Clipboard SearchProvider primary action on image item must also write image data
        let launcherClipItem = SearchItem(
            id: OribarClipboardModule.clipboardLauncherItemID,
            title: "Clipboard History",
            subtitle: "",
            category: .clipboard,
            actions: [ActionItem(id: "open", kind: .open, title: "Open Clipboard", iconName: "doc.on.clipboard", isPrimary: true)]
        )
        let extResults = await module.enterExtension(item: launcherClipItem, subQuery: "", context: SearchContext())
        let imgSearchItem = try #require(extResults.first(where: { $0.metadata["clipboardItemID"] == captured.id }))
        let primaryAction = try #require(imgSearchItem.actions.first)
        uniquePB.clearContents()
        uniquePB.setString("stale-before-module-exec", forType: .string)
        _ = try await module.execute(action: primaryAction, on: imgSearchItem)
        #expect(uniquePB.data(forType: .png) != nil)
    }

    // MARK: - BUG-O39: double-clicking a clipboard row without the Accessibility permission only copied, silently

    /// Stands in for macOS refusing the synthetic ⌘V: a process without the Accessibility permission cannot post
    /// keystrokes to other apps, so `SystemPasteEventDispatcher` returns false.
    private final class RefusingPasteEventDispatcher: PasteEventDispatching, @unchecked Sendable {
        private let lock = NSLock()
        private var _sendCount = 0

        var sendCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return _sendCount
        }

        func sendPasteShortcut() -> Bool {
            lock.lock()
            _sendCount += 1
            lock.unlock()
            return false
        }
    }

    @Test @MainActor
    func clipboardRowDoubleClickWithoutPastePermissionTellsTheUserWhyItOnlyCopied() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let uniquePB = NSPasteboard.withUniqueName()
        let pbClient = SystemPasteboardClient(
            pasteboard: uniquePB,
            frontmostAppProvider: { ("com.apple.TextEdit", "TextEdit") }
        )
        let pasteboardDir = env.rootDir.appendingPathComponent("Pasteboard", isDirectory: true)
        try FileManager.default.createDirectory(at: pasteboardDir, withIntermediateDirectories: true)
        let sqlite = try SQLiteStore.inMemory()
        let module = try OribarClipboardModule(
            sqliteStore: sqlite,
            storageDirectory: pasteboardDir,
            pasteboardClient: pbClient,
            pasteEventDispatcher: RefusingPasteEventDispatcher(),
            configuration: ClipboardConfiguration(snapshot: env.settingsStore.snapshot)
        )
        let adapter = ClipboardAdapter(
            clipboardStore: module.clipboardStore,
            sequentialQueue: module.sequentialQueue,
            sqliteStore: sqlite,
            storageDirectory: pasteboardDir
        )
        var notices: [String] = []
        adapter.onErrorMessage = { notices.append($0) }
        let vm = ClipboardViewModel(settingsStore: env.settingsStore, service: adapter)
        let controller = ClipboardWindowController(
            viewModel: vm,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            settingsStore: env.settingsStore
        )
        vm.onDismiss = { [weak controller] in controller?.hideAll() }
        let disableAX = Self.pointerEnableAXTree()
        defer {
            disableAX()
            controller.hideAll()
            module.stopMonitoring()
            env.cleanup()
        }

        // Two copies: the newest is row 1, the one the user wants is row 2.
        let older = "BUG-O39 second row \(UUID().uuidString.prefix(8))"
        let newest = "BUG-O39 first row \(UUID().uuidString.prefix(8))"
        uniquePB.clearContents()
        uniquePB.setString(older, forType: .string)
        let olderItem = try #require(try module.clipboardStore.pollOnce(at: Date().addingTimeInterval(-5)))
        uniquePB.clearContents()
        uniquePB.setString(newest, forType: .string)
        _ = try #require(try module.clipboardStore.pollOnce())

        vm.viewMode = .dynamicList
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.3)
        let list = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.listPanelSize))
        #expect(vm.items.map(\.id).dropFirst().first == olderItem.id, "precondition: the older copy is row 2 (rows: \(vm.items.map(\.text)))")

        // Real double click on row 2 (AppKit event path, clickCount 1 then 2), as the user does.
        let fallback = NSPoint(x: list.frame.width / 2, y: list.frame.height - (8 + 46 + 4 + 23))
        let row2 = Self.pointerAXCenter(in: list, fallback: fallback) { $0.contains(older) }
        try Self.appClick(at: row2, in: list, clickCount: 1)
        try Self.appClick(at: row2, in: list, clickCount: 2)
        try await Self.pumpMainRunLoop(seconds: 0.6)

        #expect(vm.focusedItemID == olderItem.id, "precondition: the double click landed on row 2 (focused \(vm.focusedItemID ?? "nil"))")
        #expect(uniquePB.string(forType: .string) == older, "the double-clicked row must be on the pasteboard as the fallback")
        let toldWhy = notices.contains { $0.contains("Accessibility") || $0.contains("辅助功能") }
        #expect(toldWhy, "BUG-O39: double-click only copied the row: macOS refused the synthetic ⌘V (no Accessibility permission) and the user was not told why (notices: \(notices))")
    }

    // MARK: - BUG-O10: Global Search & Clipboard Search Cmd+A Select All + Delete

    @Test @MainActor
    func launcherGlobalSearchSupportsCommandASelectAllAndDeleteEvenWhenNonActivating() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.launcherController.hide()
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }

        let initialQuery = "oribar search query"
        container.uiCoordinator.launcherController.show(initialQuery: initialQuery)
        try await Self.pumpMainRunLoop(seconds: 0.14)

        let launcherPanel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && abs($0.frame.width - LauncherGeometry.mainSize.width) < 2
        }))
        launcherPanel.layoutIfNeeded()

        // Search field must automatically be focused when Launcher opens
        let hasFocusedSearch = (launcherPanel.firstResponder is NSTextView) || (launcherPanel.firstResponder is NSTextField)
        #expect(hasFocusedSearch == true)

        if !(launcherPanel.firstResponder is NSTextView),
           let tf = Self.findEditableTextField(in: launcherPanel.contentView) {
            launcherPanel.makeFirstResponder(tf)
            try await Self.pumpMainRunLoop(seconds: 0.04)
        }

        let launcherTV = try #require(launcherPanel.firstResponder as? NSTextView)
        #expect(launcherTV.string == initialQuery)
        launcherTV.setSelectedRange(NSRange(location: launcherTV.string.utf16.count, length: 0))

        let cmdA = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: launcherPanel.windowNumber,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ))

        let handled = launcherPanel.performKeyEquivalent(with: cmdA)
        #expect(handled == true)
        #expect(launcherTV.selectedRange() == NSRange(location: 0, length: initialQuery.utf16.count))

        launcherTV.deleteBackward(nil)
        #expect(launcherTV.string.isEmpty)
        container.uiCoordinator.launcherController.hide()

        // Also verify Clipboard floating search pill supports Cmd+A
        let clipQuery = "clip query"
        container.uiCoordinator.clipboardViewModel.query = clipQuery
        container.uiCoordinator.clipboardController.show()
        try await Self.pumpMainRunLoop(seconds: 0.14)

        let searchPanel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && $0.frame.size == ClipboardGeometry.searchPillSize
        }))
        searchPanel.layoutIfNeeded()
        let clipTV = try #require(searchPanel.firstResponder as? NSTextView)
        #expect(clipTV.string == clipQuery)
        clipTV.setSelectedRange(NSRange(location: clipTV.string.utf16.count, length: 0))

        let clipCmdA = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: searchPanel.windowNumber,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ))
        let clipHandled = searchPanel.performKeyEquivalent(with: clipCmdA)
        #expect(clipHandled == true)
        #expect(clipTV.selectedRange() == NSRange(location: 0, length: clipQuery.utf16.count))
    }

    // MARK: - Launcher / overlay-popover pointer regressions (BUG-O34, BUG-O35, BUG-O36)
    //
    // Everything below only uses AppKit / SwiftUI / AX APIs that already existed at the buggy commit
    // (matched by type name or AX label where a fix may add new types), because the bug-replay gate
    // compiles this file against that historical commit.

    /// Deterministic launcher search backend: fixed file-backed rows, records executed item IDs, never opens anything.
    private final class PointerStubSearchService: LauncherSearchServicing, @unchecked Sendable {
        private let lock = NSLock()
        private let rows: [SearchItem]
        private var _executed: [String] = []

        init(rows: [SearchItem]) { self.rows = rows }

        var executedItemIDs: [String] {
            lock.lock()
            defer { lock.unlock() }
            return _executed
        }

        func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] { rows }
        func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] { rows }
        func defaultSuggestions(mode: SearchMode) async -> [SearchItem] { rows }
        func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
            record(item.id)
            return ActionExecutionResult(shouldDismissLauncher: false)
        }

        private func record(_ id: String) {
            lock.lock()
            _executed.append(id)
            lock.unlock()
        }
    }

    private struct PointerLauncherFixture {
        let controller: LauncherPanelController
        let viewModel: LauncherViewModel
        let service: PointerStubSearchService
        let panel: OribarFloatingPanel
        /// Number of `viewModel.onDismiss` invocations (row drags used to call it at drag start: BUG-O36).
        let dismissCount: () -> Int
    }

    /// Mounts the real `LauncherPanelController` (real `OribarFloatingPanel` + hosting view) over a stub search
    /// service that returns three file-backed rows (real temp files, `isPinned == false`).
    @MainActor
    private static func mountPointerLauncher(env: RegressionIsolatedTestEnv) async throws -> PointerLauncherFixture {
        var rows: [SearchItem] = []
        for (idx, name) in ["Pointer Alpha", "Pointer Beta", "Pointer Gamma"].enumerated() {
            let url = env.rootDir.appendingPathComponent("pointer-row-\(idx).txt")
            try "pointer row \(idx)".write(to: url, atomically: true, encoding: .utf8)
            rows.append(SearchItem(
                id: "pointer-row-\(idx)",
                title: name,
                subtitle: url.path,
                category: .file,
                filePath: url.path,
                actions: [ActionItem(id: "open", kind: .open, title: "Open", iconName: "doc", isPrimary: true)]
            ))
        }
        let service = PointerStubSearchService(rows: rows)
        let vm = LauncherViewModel(searchService: service, settingsStore: env.settingsStore)
        let controller = LauncherPanelController(
            viewModel: vm,
            themeManager: env.themeManager,
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager
        )
        final class Counter { var value = 0 }
        let counter = Counter()
        let originalDismiss = vm.onDismiss
        vm.onDismiss = {
            counter.value += 1
            originalDismiss?()
        }
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.35)
        let panel = try #require(NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.first(where: { (p: OribarFloatingPanel) -> Bool in
            p.isVisible && abs(p.frame.width - LauncherGeometry.mainSize.width) < 2
        }), "Launcher panel did not open")
        let observed1: Bool = vm.items.count == 3
        #expect(observed1, "precondition: launcher shows the 3 stub file rows (got \(vm.items.count))")
        return PointerLauncherFixture(controller: controller, viewModel: vm, service: service, panel: panel, dismissCount: { counter.value })
    }

    /// Real left-mouse event routed through `NSApplication.sendEvent` (local event monitors + window hit-testing),
    /// i.e. the same path a physical click takes once AppKit dequeued it.
    @MainActor
    private static func appSendMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, clickCount: Int = 1) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        NSApp.sendEvent(event)
    }

    @MainActor
    private static func appClick(at point: NSPoint, in window: NSWindow, clickCount: Int = 1) throws {
        try appSendMouse(.leftMouseDown, at: point, in: window, clickCount: clickCount)
        try appSendMouse(.leftMouseUp, at: point, in: window, clickCount: clickCount)
    }

    @MainActor
    private static func appPressKey(_ keyCode: UInt16, chars: String, in window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars,
            isARepeat: false,
            keyCode: keyCode
        ))
        NSApp.sendEvent(event)
    }

    /// Turns on AppKit's `AXEnhancedUserInterface` so SwiftUI exposes its accessibility tree in-process.
    @MainActor
    private static func pointerEnableAXTree() -> () -> Void {
        let selector = NSSelectorFromString("accessibilitySetEnhancedUserInterfaceAttribute:")
        NSApplication.shared.perform(selector, with: NSNumber(value: true))
        return { NSApplication.shared.perform(selector, with: NSNumber(value: false)) }
    }

    /// Depth-first AX search on label / title / help text.
    @MainActor
    private static func pointerFindAX(in root: AnyObject, depth: Int = 0, where matches: (String) -> Bool) -> AnyObject? {
        guard depth < 80 else { return nil }
        let label: String? = root.accessibilityLabel?() ?? nil
        let title: String? = root.accessibilityTitle?() ?? nil
        let help: String? = root.accessibilityHelp?() ?? nil
        for text in [label, title, help] {
            if let text, !text.isEmpty, matches(text) { return root }
        }
        let children: [Any] = (root.accessibilityChildren?() ?? nil) ?? []
        for child in children {
            if let hit = pointerFindAX(in: child as AnyObject, depth: depth + 1, where: matches) { return hit }
        }
        return nil
    }

    /// Window-coordinate center of the AX element matching `matches`, or `fallback` when AX does not expose it.
    @MainActor
    private static func pointerAXCenter(in window: NSWindow, fallback: NSPoint, where matches: (String) -> Bool) -> NSPoint {
        guard let content = window.contentView,
              let element = pointerFindAX(in: content, where: matches),
              let frame: NSRect = element.accessibilityFrame?(),
              frame.width > 0, frame.height > 0 else {
            return fallback
        }
        return window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
    }

    @MainActor
    private static func pointerHasAXText(in window: NSWindow, where matches: (String) -> Bool) -> Bool {
        guard let content = window.contentView else { return false }
        return pointerFindAX(in: content, where: matches) != nil
    }

    @MainActor
    private static func pointerDragRegions(in view: NSView) -> [NSView] {
        (String(describing: type(of: view)).contains("WindowDragRegionView") ? [view] : []) + view.subviews.flatMap(pointerDragRegions(in:))
    }

    /// Runs `body` with NSView's drag-session entry points replaced by a recorder:
    /// `beginDraggingSession(with:event:source:)` and, where AppKit has it (seen on macOS 27.3, where SwiftUI's
    /// `.onDrag` starts its session through it), `beginDraggingSessionWithItems:gesture:source:`.
    ///
    /// SwiftUI still runs the row's `.onDrag` closure exactly as for a physical drag (that closure is what hid the
    /// Launcher: BUG-O36), but no real AppKit drag session is started: a synthetic drag would otherwise leave an async
    /// session pending that blocks the main thread in AppKit's drag loop (waiting for a physical mouse-up) the next
    /// time any test spins the run loop, and its drop could land in another app. Returns the number of drag sessions
    /// the UI tried to begin.
    @MainActor
    private static func withRecordedDragSessions(_ body: () async throws -> Void) async rethrows -> Int {
        final class Box { var count = 0 }
        let box = Box()
        let selectors = [
            #selector(NSView.beginDraggingSession(with:event:source:)),
            // Looked up by name so this still builds and runs where AppKit does not have it.
            NSSelectorFromString("beginDraggingSessionWithItems:gesture:source:")
        ]
        // An inert session object: callers may configure it, but it never reaches the window server.
        let inertSession = (NSDraggingSession.self as NSObject.Type).init()
        // The third argument is an NSEvent for one selector and an NSGestureRecognizer for the other; neither is read.
        let recorder: @convention(block) (NSView, NSArray, AnyObject, AnyObject) -> NSObject = { _, _, _, _ in
            box.count += 1
            return inertSession
        }
        let implementation = imp_implementationWithBlock(recorder)
        let originals: [(Method, IMP)] = selectors.compactMap { selector in
            class_getInstanceMethod(NSView.self, selector).map { ($0, method_setImplementation($0, implementation)) }
        }
        defer {
            for (method, original) in originals { method_setImplementation(method, original) }
        }
        try await body()
        return box.count
    }

    private static func isLauncherFilterRow(_ text: String) -> Bool {
        text.contains("Full-Text Search") || text.contains("全文搜索")
    }

    private static func isLauncherFilterButton(_ text: String) -> Bool {
        text == "Filter" || text.hasPrefix("Search Filters") || text.hasPrefix("搜索筛选")
    }

    // MARK: BUG-O34: self-drawn `.overlay` popovers must behave like transient popovers

    // interactive-pair: LauncherRootView.forceShowFilterPopover
    @Test @MainActor
    func transientOverlayPopoverLauncherFilterDismissesOnOutsideClickEscAndReopen() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let restoreAX = Self.pointerEnableAXTree()
        let fx = try await Self.mountPointerLauncher(env: env)
        defer {
            fx.controller.hide()
            restoreAX()
            env.cleanup()
        }
        let panel = fx.panel
        let height = panel.frame.height
        // Filter button: AX label "Filter" (SF Symbol) or its tooltip; geometric fallback = 4th button from the right.
        let filterButton = Self.pointerAXCenter(in: panel, fallback: NSPoint(x: 680, y: height - LauncherGeometry.searchBarHeight / 2), where: Self.isLauncherFilterButton)
        // Empty area of the results list (below the 3 rows): no row, no control.
        let elsewhere = NSPoint(x: 240, y: 150)
        let popoverIsOpen = { Self.pointerHasAXText(in: panel, where: Self.isLauncherFilterRow) }

        // Real click on the filter button opens the popover.
        try Self.appClick(at: filterButton, in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        try #require(popoverIsOpen(), "precondition: clicking the Launcher filter button shows 'Full-Text Search'")

        // (a) A real click elsewhere inside the Launcher dismisses the popover.
        try Self.appClick(at: elsewhere, in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let observed2: Bool = !popoverIsOpen()
        #expect(observed2, "BUG-O34: Launcher filter popover stays open after a click elsewhere in the Launcher")
        let observed3: Bool = fx.controller.isVisible
        #expect(observed3, "BUG-O34: click elsewhere closed the whole Launcher instead of only the popover")

        // (b) Esc closes ONLY the popover; the Launcher stays open.
        if !fx.controller.isVisible {
            fx.controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.25)
        }
        if !popoverIsOpen() {
            try Self.appClick(at: filterButton, in: panel)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed4: Bool = popoverIsOpen()
        #expect(observed4, "precondition: Launcher filter popover re-opened before Esc")
        try Self.appPressKey(53, chars: "\u{1B}", in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let observed5: Bool = fx.controller.isVisible
        #expect(observed5, "BUG-O34: Esc with the filter popover open closed the whole Launcher instead of only the popover")
        let observed6: Bool = !popoverIsOpen()
        #expect(observed6, "BUG-O34: Esc did not close the Launcher filter popover")
        if fx.controller.isVisible {
            // A second Esc (no popover left) still closes the Launcher as before.
            try Self.appPressKey(53, chars: "\u{1B}", in: panel)
            try await Self.pumpMainRunLoop(seconds: 0.15)
            let observed7: Bool = !fx.controller.isVisible
            #expect(observed7, "second Esc (no popover open) must still close the Launcher")
        }

        // (c) hide() + show() never brings the Launcher back with the popover still open.
        if !fx.controller.isVisible {
            fx.controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.25)
        }
        if !popoverIsOpen() {
            try Self.appClick(at: filterButton, in: panel)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed8: Bool = popoverIsOpen()
        #expect(observed8, "precondition: Launcher filter popover open before hide()")
        fx.controller.hide()
        try await Self.pumpMainRunLoop(seconds: 0.1)
        fx.controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.3)
        let observed9: Bool = fx.controller.isVisible
        #expect(observed9, "precondition: Launcher re-shown")
        let observed10: Bool = !popoverIsOpen()
        #expect(observed10, "BUG-O34: Launcher re-opened after hide() with the filter popover still open")
    }

    // interactive-pair: ClipboardCardStripView.forceShowFilterMenu
    @Test @MainActor
    func transientOverlayPopoverClipboardCardFilterDismissesOnOutsideClickEscAndReopen() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let restoreAX = Self.pointerEnableAXTree()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            restoreAX()
            env.cleanup(container: container)
        }
        _ = try container.clipboardModule.clipboardStore.addText("Card Popover Probe", at: Date())
        let vm = container.uiCoordinator.clipboardViewModel
        let controller = container.uiCoordinator.clipboardController
        vm.viewMode = .card
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.3)
        let strip = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.cardStripSize))
        let size = ClipboardGeometry.cardStripSize
        // Header row (42 pt): trailing buttons filter / gear / pin, 24 pt wide, 10 pt apart, 14 pt trailing padding.
        let filterButton = Self.pointerAXCenter(in: strip, fallback: NSPoint(x: size.width - 14 - 24 * 2.5 - 10 * 2, y: size.height - 21), where: { $0 == "Filter" || $0.hasPrefix("Filter Type") })
        // Empty part of the card strip to the right of the single card.
        let elsewhere = NSPoint(x: 560, y: 80)
        // `⌥1` (the per-kind shortcut column) only exists inside the type filter menu.
        let isMenuRow: (String) -> Bool = { text in text.contains("⌥1") || text == "Image" || text == "图片" }
        let menuIsOpen = { Self.pointerHasAXText(in: strip, where: isMenuRow) }

        try Self.appClick(at: filterButton, in: strip)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        try #require(menuIsOpen(), "precondition: clicking the card-view filter button shows the type filter menu")

        // (a) Click elsewhere inside the strip.
        try Self.appClick(at: elsewhere, in: strip)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let observed11: Bool = !menuIsOpen()
        #expect(observed11, "BUG-O34: Clipboard card filter menu stays open after a click elsewhere in the strip")
        let observed12: Bool = controller.isVisible
        #expect(observed12, "BUG-O34: click elsewhere closed the whole clipboard instead of only the filter menu")

        // (b) Esc closes only the menu.
        if !controller.isVisible {
            controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.25)
        }
        if !menuIsOpen() {
            try Self.appClick(at: filterButton, in: strip)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed13: Bool = menuIsOpen()
        #expect(observed13, "precondition: card filter menu re-opened before Esc")
        try Self.appPressKey(53, chars: "\u{1B}", in: strip)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let observed14: Bool = controller.isVisible
        #expect(observed14, "BUG-O34: Esc with the card filter menu open closed the whole clipboard instead of only the menu")
        let observed15: Bool = !menuIsOpen()
        #expect(observed15, "BUG-O34: Esc did not close the Clipboard card filter menu")

        // (c) hideAll() + show() comes back without the menu.
        if !controller.isVisible {
            controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.25)
        }
        if !menuIsOpen() {
            try Self.appClick(at: filterButton, in: strip)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed16: Bool = menuIsOpen()
        #expect(observed16, "precondition: card filter menu open before hideAll()")
        controller.hideAll()
        try await Self.pumpMainRunLoop(seconds: 0.1)
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.3)
        let reopened = try #require(Self.visibleFloatingPanel(size: ClipboardGeometry.cardStripSize))
        let reopenedMenuOpen = Self.pointerHasAXText(in: reopened, where: isMenuRow)
        #expect(!reopenedMenuOpen, "BUG-O34: Clipboard card view re-opened with the filter menu still open")
    }

    // interactive-pair: SnippetsManagerView.forceShowPlaceholderMenu
    @Test @MainActor
    func transientOverlayPopoverSnippetsPlaceholderDismissesOnOutsideClickEscAndReopen() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let restoreAX = Self.pointerEnableAXTree()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            themeManager: env.themeManager,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        let controller = container.uiCoordinator.snippetsController
        defer {
            controller.hide()
            restoreAX()
            env.cleanup(container: container)
        }
        let vm = container.uiCoordinator.snippetsViewModel
        let observed17: Bool = await vm.saveSnippet(SnippetEntryDTO(title: "Placeholder Popover Probe", content: "hello"))
        #expect(observed17)
        try await Self.pumpMainRunLoop(seconds: 0.1)
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.4)
        func snippetsPanel() -> OribarFloatingPanel? { Self.visibleFloatingPanel(size: CGSize(width: 780, height: 520)) }
        let panel = try #require(snippetsPanel(), "Snippets Manager did not open")
        let observed18: Bool = !vm.snippets.isEmpty
        #expect(observed18, "precondition: a snippet is selected so the editor shows the placeholder (+) button")
        let isPlaceholderRow: (String) -> Bool = { $0 == "Single-line Input" || $0 == "单行输入" }
        let isPlaceholderButton: (String) -> Bool = { $0 == "Insert Dynamic Placeholder" || $0 == "插入动态占位符" }
        func menuIsOpen() -> Bool { snippetsPanel().map { Self.pointerHasAXText(in: $0, where: isPlaceholderRow) } ?? false }
        func plusButton(in window: NSWindow) -> NSPoint {
            Self.pointerAXCenter(in: window, fallback: NSPoint(x: 744, y: 520 - 38 - 1 - 26), where: isPlaceholderButton)
        }
        // Empty part of the groups sidebar (between the group list and Import / Export).
        let elsewhere = NSPoint(x: 100, y: 160)

        try Self.appClick(at: plusButton(in: panel), in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        try #require(menuIsOpen(), "precondition: clicking the (+) placeholder button shows the placeholder menu")

        // (a) Click elsewhere inside the Snippets Manager.
        try Self.appClick(at: elsewhere, in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let observed19: Bool = !menuIsOpen()
        #expect(observed19, "BUG-O34: Snippets placeholder menu stays open after a click elsewhere in the window")
        let observed20: Bool = controller.isVisible
        #expect(observed20, "BUG-O34: click elsewhere closed the Snippets Manager instead of only the placeholder menu")

        // (b) Esc closes only the menu.
        if !controller.isVisible {
            controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.3)
        }
        var current = try #require(snippetsPanel())
        if !menuIsOpen() {
            try Self.appClick(at: plusButton(in: current), in: current)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed21: Bool = menuIsOpen()
        #expect(observed21, "precondition: placeholder menu re-opened before Esc")
        try Self.appPressKey(53, chars: "\u{1B}", in: current)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let observed22: Bool = controller.isVisible
        #expect(observed22, "BUG-O34: Esc with the placeholder menu open closed the whole Snippets Manager instead of only the menu")
        let observed23: Bool = !menuIsOpen()
        #expect(observed23, "BUG-O34: Esc did not close the Snippets placeholder menu")

        // (c) hide() + show() comes back without the menu.
        if !controller.isVisible {
            controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.3)
        }
        current = try #require(snippetsPanel())
        if !menuIsOpen() {
            try Self.appClick(at: plusButton(in: current), in: current)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed24: Bool = menuIsOpen()
        #expect(observed24, "precondition: placeholder menu open before hide()")
        controller.hide()
        try await Self.pumpMainRunLoop(seconds: 0.1)
        controller.show()
        try await Self.pumpMainRunLoop(seconds: 0.35)
        let observed25: Bool = controller.isVisible
        #expect(observed25, "precondition: Snippets Manager re-shown")
        let observed26: Bool = !menuIsOpen()
        #expect(observed26, "BUG-O34: Snippets Manager re-opened with the placeholder menu still open")
    }

    // MARK: BUG-O35: the Launcher search header must drag the floating window

    @Test @MainActor
    func launcherHeaderDragRegionMovesPanelAndKeepsSearchTyping() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let fx = try await Self.mountPointerLauncher(env: env)
        defer {
            fx.controller.hide()
            env.cleanup()
        }
        let panel = fx.panel
        let content = try #require(panel.contentView)
        let height = panel.frame.height
        let band = NSRect(x: 0, y: height - LauncherGeometry.searchBarHeight, width: panel.frame.width, height: LauncherGeometry.searchBarHeight)

        // The search header hosts a drag region (window coordinates, inside the top 61 pt band).
        let headerRegions = Self.pointerDragRegions(in: content).filter { region in
            let frame = region.convert(region.bounds, to: nil)
            return frame.width > 0 && frame.height > 0 && band.intersects(frame) && !region.isHidden
        }
        let observed27: Bool = !headerRegions.isEmpty
        #expect(observed27, "BUG-O35: Launcher search bar has no WindowDragRegionView in its top \(Int(LauncherGeometry.searchBarHeight)) pt band")

        // Hit-testing in window coordinates (the content view's superview space, as in the BUG-O30 checks):
        // the empty leading edge of the search bar is a drag handle, the search text field itself is not.
        func isDragRegion(at point: NSPoint) -> Bool {
            content.hitTest(point).map { String(describing: type(of: $0)).contains("WindowDragRegion") } ?? false
        }
        let grab = NSPoint(x: 6, y: height - LauncherGeometry.searchBarHeight / 2)
        let leadingEdgeIsDragRegion = isDragRegion(at: grab)
        #expect(leadingEdgeIsDragRegion, "BUG-O35: the empty leading edge of the Launcher search bar (x=6) is not a drag region")
        if let field = Self.findEditableTextField(in: content) {
            let fieldFrame = field.convert(field.bounds, to: nil)
            let fieldIsDragRegion = isDragRegion(at: NSPoint(x: fieldFrame.midX, y: fieldFrame.midY))
            #expect(!fieldIsDragRegion, "search field must not act as a drag region")
        }

        // User grabs the empty leading edge of the search header and drags it (+80, -40).
        let before = panel.frame.origin
        let delta = CGSize(width: 80, height: -40)
        try Self.appSendMouse(.leftMouseDown, at: grab, in: panel)
        for step in 1...4 {
            let f = CGFloat(step) / 4
            try Self.appSendMouse(.leftMouseDragged, at: NSPoint(x: grab.x + delta.width * f, y: grab.y + delta.height * f), in: panel)
        }
        try Self.appSendMouse(.leftMouseUp, at: NSPoint(x: grab.x + delta.width, y: grab.y + delta.height), in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.1)

        let observed28: Bool = fx.controller.isVisible
        #expect(observed28, "BUG-O35: Launcher closed while its header was dragged")
        let observed29: Bool = abs(panel.frame.origin.x - (before.x + delta.width)) < 0.5
        #expect(observed29, "BUG-O35: Launcher did not follow the header drag horizontally (moved \(panel.frame.origin.x - before.x) pt, expected \(delta.width))")
        let observed30: Bool = abs(panel.frame.origin.y - (before.y + delta.height)) < 0.5
        #expect(observed30, "BUG-O35: Launcher did not follow the header drag vertically (moved \(panel.frame.origin.y - before.y) pt, expected \(delta.height))")

        // Search focus survives the drag and typing still lands in the query.
        let observed31: Bool = panel.firstResponder is NSTextView
        #expect(observed31, "BUG-O35: header drag took keyboard focus away from the search field (firstResponder=\(String(describing: panel.firstResponder)))")
        try Self.appPressKey(12, chars: "q", in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.1)
        let observed32: Bool = fx.viewModel.queryText == "q"
        #expect(observed32, "BUG-O35: typing after the header drag did not land in the search query (query=\(fx.viewModel.queryText))")
    }

    // MARK: BUG-O36: Launcher rows: instant single-click selection, drag keeps the Launcher on screen

    @Test @MainActor
    func launcherRowPointerSingleClickSelectsImmediately() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let fx = try await Self.mountPointerLauncher(env: env)
        defer {
            fx.controller.hide()
            env.cleanup()
        }
        let panel = fx.panel
        let height = panel.frame.height
        // Rows start below search bar (61) + divider (1) + list padding (6) + section header (24 + 2); 52 pt rows, 2 pt apart.
        let firstRowTop = LauncherGeometry.searchBarHeight + LauncherGeometry.dividerThickness + 6 + LauncherGeometry.sectionHeaderHeight + 2
        func rowCenter(_ index: Int) -> NSPoint {
            NSPoint(x: 200, y: height - (firstRowTop + CGFloat(index) * (LauncherGeometry.rowHeight + 2) + LauncherGeometry.rowHeight / 2))
        }
        let observed33: Bool = fx.viewModel.selectedItemIndex == 0
        #expect(observed33, "precondition: first row selected on open")

        // Single click on row 2: selected at once, not after the double-click timeout (\(NSEvent.doubleClickInterval) s).
        try Self.appClick(at: rowCenter(1), in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.12)
        let observed34: Bool = fx.viewModel.selectedItemIndex == 1
        #expect(observed34, "BUG-O36: single click on row 2 was not applied within 0.12 s (selectedItemIndex=\(fx.viewModel.selectedItemIndex)); the double-tap gesture delays single-click selection")
        let observed35: Bool = fx.service.executedItemIDs.isEmpty
        #expect(observed35, "a single click must only select, never execute")

        // Settle past the double-click interval, then a real double click on row 3 still executes that row.
        try await Self.pumpMainRunLoop(seconds: max(0.6, NSEvent.doubleClickInterval + 0.1))
        try Self.appClick(at: rowCenter(2), in: panel, clickCount: 1)
        try Self.appClick(at: rowCenter(2), in: panel, clickCount: 2)
        try await Self.pumpMainRunLoop(seconds: 0.4)
        let observed36: Bool = fx.viewModel.selectedItemIndex == 2
        #expect(observed36, "double click must select row 3")
        let observed37: Bool = fx.service.executedItemIDs == ["pointer-row-2"]
        #expect(observed37, "double click must still execute row 3 exactly once (executed=\(fx.service.executedItemIDs))")
    }

    @Test @MainActor
    func launcherRowPointerDragKeepsLauncherVisibleMidDrag() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let fx = try await Self.mountPointerLauncher(env: env)
        defer {
            fx.controller.hide()
            env.cleanup()
        }
        let panel = fx.panel
        let height = panel.frame.height
        let observed38: Bool = fx.viewModel.isPinned == false
        #expect(observed38, "precondition: Launcher is not pinned")
        let observed39: Bool = fx.viewModel.items.first?.filePath != nil
        #expect(observed39, "precondition: first row is file-backed")
        let firstRowTop = LauncherGeometry.searchBarHeight + LauncherGeometry.dividerThickness + 6 + LauncherGeometry.sectionHeaderHeight + 2
        let start = NSPoint(x: 200, y: height - (firstRowTop + LauncherGeometry.rowHeight / 2))

        // Press on the first file row and drag a short distance downward (button still held).
        var dismissedMidDrag = 0
        var visibleMidDrag = false
        var panelVisibleMidDrag = false
        let dragSessions = try await Self.withRecordedDragSessions {
            try Self.appSendMouse(.leftMouseDown, at: start, in: panel)
            for step in 1...8 {
                try Self.appSendMouse(.leftMouseDragged, at: NSPoint(x: start.x + CGFloat(step) * 2, y: start.y - CGFloat(step) * 6), in: panel)
                try await Self.pumpMainRunLoop(seconds: 0.02)
            }
            try await Self.pumpMainRunLoop(seconds: 0.25)
            dismissedMidDrag = fx.dismissCount()
            visibleMidDrag = fx.controller.isVisible
            panelVisibleMidDrag = panel.isVisible
            try Self.appSendMouse(.leftMouseUp, at: NSPoint(x: start.x + 16, y: start.y - 48), in: panel)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed40: Bool = dragSessions >= 1
        #expect(observed40, "precondition: dragging the file row started a drag session (got \(dragSessions))")

        // Mid-drag: the Launcher (the drag source window) must still be on screen and not dismissed.
        let observed41: Bool = dismissedMidDrag == 0
        #expect(observed41, "BUG-O36: starting a row drag dismissed the Launcher (onDismiss called \(dismissedMidDrag)x before mouse-up)")
        #expect(visibleMidDrag, "BUG-O36: Launcher panel was hidden mid-drag (the drag image is orphaned and the drop lands on whatever is behind)")
        #expect(panelVisibleMidDrag, "BUG-O36: Launcher panel was ordered out mid-drag")

        // Esc closes the Launcher cleanly afterwards, with no leftover visible Launcher panels.
        if fx.controller.isVisible {
            try Self.appPressKey(53, chars: "\u{1B}", in: panel)
            try await Self.pumpMainRunLoop(seconds: 0.2)
        }
        let observed42: Bool = !fx.controller.isVisible
        #expect(observed42, "Launcher must close on Esc after the drag")
        let ghosts = NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.filter { (p: OribarFloatingPanel) -> Bool in
            p.isVisible && abs(p.frame.width - LauncherGeometry.mainSize.width) < 2
        }
        let observed43: Bool = ghosts.isEmpty
        #expect(observed43, "BUG-O36: \(ghosts.count) Launcher panel(s) still on screen after drag + Esc")
    }

    // MARK: BUG-O37: alignment guides belong to moving the window, not to any drag inside it

    /// Window numbers of full-screen guide-level windows of this process that the window server has on screen.
    @MainActor
    private static func onScreenGuideWindowNumbers() -> Set<Int> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let screenSizes = NSScreen.screens.map(\.frame.size)
        return Set(list.compactMap { info -> Int? in
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == ProcessInfo.processInfo.processIdentifier,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == NSWindow.Level.screenSaver.rawValue,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  screenSizes.contains(where: { abs($0.width - width) < 1 && abs($0.height - height) < 1 })
            else { return nil }
            return (info[kCGWindowNumber as String] as? NSNumber)?.intValue
        })
    }

    @Test @MainActor
    func alignmentGuidesStayHiddenForDragsThatDoNotMoveTheWindow() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let fx = try await Self.mountPointerLauncher(env: env)
        defer {
            fx.controller.hide()
            env.cleanup()
        }
        let panel = fx.panel
        let height = panel.frame.height
        let origin = panel.frame.origin
        let screen = try #require(panel.screen ?? NSScreen.main)
        let atCenter: Bool = abs(panel.frame.midX - screen.visibleFrame.midX) <= 8
        #expect(atCenter, "precondition: the Launcher opens horizontally centered, inside the 8 pt guide threshold")
        panel.dragGuidesEnabled = true
        let baseline = Self.onScreenGuideWindowNumbers()

        /// Press, drag downward in steps, look at the screen while the button is still held, release, look again.
        func drag(from start: NSPoint) async throws -> (during: Int, after: Int) {
            try Self.appSendMouse(.leftMouseDown, at: start, in: panel)
            for step in 1...6 {
                try Self.appSendMouse(.leftMouseDragged, at: NSPoint(x: start.x + CGFloat(step) * 2, y: start.y - CGFloat(step) * 6), in: panel)
                try await Self.pumpMainRunLoop(seconds: 0.02)
            }
            try await Self.pumpMainRunLoop(seconds: 0.2)
            let during = Self.onScreenGuideWindowNumbers().subtracting(baseline).count
            try Self.appSendMouse(.leftMouseUp, at: NSPoint(x: start.x + 12, y: start.y - 36), in: panel)
            try await Self.pumpMainRunLoop(seconds: 0.2)
            return (during, Self.onScreenGuideWindowNumbers().subtracting(baseline).count)
        }

        // (a) Drag a file row (the row starts a drag session; the window stays where it is).
        let firstRowTop = LauncherGeometry.searchBarHeight + LauncherGeometry.dividerThickness + 6 + LauncherGeometry.sectionHeaderHeight + 2
        let rowStart = NSPoint(x: 200, y: height - (firstRowTop + LauncherGeometry.rowHeight / 2))
        var row = (during: 0, after: 0)
        _ = try await Self.withRecordedDragSessions {
            row = try await drag(from: rowStart)
        }
        let rowDragShowedNoGuide: Bool = row.during == 0
        #expect(rowDragShowedNoGuide, "BUG-O37: dragging a file row put \(row.during) full-screen alignment guide window(s) on screen")
        let rowGuideGone: Bool = row.after == 0
        #expect(rowGuideGone, "BUG-O37: the alignment guide from a row drag is still on screen after mouse release")

        let afterRowDrag = panel.frame.origin

        // (b) Drag across an empty part of the results list (a selection-style drag, nothing moves).
        if !fx.controller.isVisible {
            fx.controller.show()
            try await Self.pumpMainRunLoop(seconds: 0.25)
        }
        let empty = try await drag(from: NSPoint(x: 240, y: 150))
        let emptyDragShowedNoGuide: Bool = empty.during == 0
        #expect(emptyDragShowedNoGuide, "BUG-O37: dragging inside the window without moving it put \(empty.during) alignment guide window(s) on screen")
        let emptyGuideGone: Bool = empty.after == 0
        #expect(emptyGuideGone, "BUG-O37: the alignment guide from an in-window drag is still on screen after mouse release")
        let windowDidNotMove: Bool = panel.frame.origin == origin
        #expect(windowDidNotMove, "BUG-O37: an in-window drag nudged the Launcher window by snapping it (start \(origin), after row drag \(afterRowDrag), end \(panel.frame.origin))")
    }

    @Test @MainActor
    func alignmentGuidesShowWhileTheWindowIsMovedNearCenter() async throws {
        let env = try RegressionIsolatedTestEnv.make()
        let fx = try await Self.mountPointerLauncher(env: env)
        defer {
            fx.controller.hide()
            env.cleanup()
        }
        let panel = fx.panel
        panel.dragGuidesEnabled = true
        let start = panel.frame.origin
        let grab = NSPoint(x: 6, y: panel.frame.height - LauncherGeometry.searchBarHeight / 2)
        let baseline = Self.onScreenGuideWindowNumbers()
        func newGuides() -> Int { Self.onScreenGuideWindowNumbers().subtracting(baseline).count }
        /// Window coordinates that put the pointer `offset` away from where it grabbed the window.
        func pointer(offsetFromStart offset: CGSize) -> NSPoint {
            NSPoint(x: grab.x + start.x + offset.width - panel.frame.origin.x, y: grab.y + start.y + offset.height - panel.frame.origin.y)
        }

        try Self.appSendMouse(.leftMouseDown, at: grab, in: panel)
        // Far from the center: the window moves, no guide.
        try Self.appSendMouse(.leftMouseDragged, at: pointer(offsetFromStart: CGSize(width: 120, height: -40)), in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let movedFar: Bool = abs(panel.frame.origin.x - (start.x + 120)) < 0.5
        #expect(movedFar, "precondition: the header drag moves the window (moved \(panel.frame.origin.x - start.x) pt)")
        let farGuides = newGuides()
        #expect(farGuides == 0, "BUG-O37: a guide is shown although the window is 120 pt from center")
        // Back to within 8 pt of the horizontal center: guide on screen, window snapped to center.
        try Self.appSendMouse(.leftMouseDragged, at: pointer(offsetFromStart: CGSize(width: 4, height: -40)), in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let nearGuides = newGuides()
        #expect(nearGuides == 1, "BUG-O37: moving the window near center shows \(nearGuides) guide window(s), expected 1")
        let snapped: Bool = abs(panel.frame.origin.x - start.x) < 0.5
        #expect(snapped, "BUG-O37: the window did not snap to center (off by \(panel.frame.origin.x - start.x) pt)")
        try Self.appSendMouse(.leftMouseUp, at: pointer(offsetFromStart: CGSize(width: 4, height: -40)), in: panel)
        try await Self.pumpMainRunLoop(seconds: 0.2)
        let afterRelease = newGuides()
        #expect(afterRelease == 0, "BUG-O37: the alignment guide stays on screen after the window is released")
    }
}
