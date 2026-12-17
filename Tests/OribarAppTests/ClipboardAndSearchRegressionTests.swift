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

        // User grabs the empty left edge of the search pill and drags it up-right.
        let grab = NSPoint(x: 4, y: ClipboardGeometry.searchPillSize.height / 2)
        let delta = CGSize(width: 80, height: 30)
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
}
