import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import OribarCore
@testable import OribarUI

// Window-drag regressions for the floating Launcher (BUG-O41, BUG-O42).
// The bug-replay gate copies only this file into the buggy commit's worktree, so it must compile against that
// commit: it uses only APIs that existed there (Launcher controller/view model, AppKit, CoreGraphics). Its helpers are
// internal so tests that need newer APIs can share them from their own file (WindowServerDragKeyboardTests.swift).
extension OribarAppIntegrationTests {
    struct WindowDragTestEnv {
        let rootDir: URL
        let settingsStore: SettingsStore
        let themeManager: ThemeManager
        let hotkeyManager: GlobalHotkeyManager

        @MainActor
        static func make() throws -> WindowDragTestEnv {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-window-drag-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let store = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: root)
            return WindowDragTestEnv(
                rootDir: root,
                settingsStore: store,
                themeManager: ThemeManager(settingsStore: store),
                hotkeyManager: GlobalHotkeyManager()
            )
        }

        @MainActor
        func cleanup() {
            hotkeyManager.unregisterAll()
            try? FileManager.default.removeItem(at: rootDir)
        }
    }

    /// Launcher backend with no results: these tests only press and drag the search header.
    final class WindowDragStubSearchService: LauncherSearchServicing, @unchecked Sendable {
        func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] { [] }
        func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] { [] }
        func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
            ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    @MainActor
    static func wdPump(seconds: TimeInterval) async throws {
        let steps = max(1, Int((seconds / 0.02).rounded()))
        for _ in 0..<steps {
            await Task.yield()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Opens the real `LauncherPanelController` (default settings: centered window position) and returns its panel.
    @MainActor
    static func wdMountLauncher(env: WindowDragTestEnv) async throws -> (LauncherPanelController, OribarFloatingPanel) {
        let vm = LauncherViewModel(searchService: WindowDragStubSearchService(), settingsStore: env.settingsStore)
        let controller = LauncherPanelController(
            viewModel: vm,
            themeManager: env.themeManager,
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager
        )
        controller.show()
        try await wdPump(seconds: 0.35)
        let panel = try #require(NSApp.windows.compactMap { $0 as? OribarFloatingPanel }.first(where: { (p: OribarFloatingPanel) -> Bool in
            p.isVisible && abs(p.frame.width - LauncherGeometry.mainSize.width) < 2
        }), "Launcher panel did not open")
        return (controller, panel)
    }

    /// Left-mouse event routed through `NSApplication.sendEvent`, the path a physical click takes once dequeued.
    @MainActor
    static func wdSendMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws {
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
        NSApp.sendEvent(event)
    }

    /// Screen-sized windows of this process that the window server shows above normal windows: an alignment guide
    /// overlay is one (whatever level it uses); the system drag-image window is not ours to judge.
    private static func wdOnScreenFullScreenOverlays() -> [String] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let screenSizes = NSScreen.screens.map(\.frame.size)
        let dragLevel = Int(CGWindowLevelForKey(.draggingWindow))
        return list.compactMap { info -> String? in
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == ProcessInfo.processInfo.processIdentifier,
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer > 0, layer != dragLevel,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  screenSizes.contains(where: { abs($0.width - width) < 1 && abs($0.height - height) < 1 })
            else { return nil }
            return "window \((info[kCGWindowNumber as String] as? NSNumber)?.intValue ?? -1) layer \(layer) \(Int(width))x\(Int(height))"
        }
    }

    // MARK: BUG-O41: no alignment guide lines, no snapping while the Launcher is dragged

    @Test @MainActor
    func launcherHeaderDragNearScreenCenterDrawsNoGuideLineAndDoesNotSnap() async throws {
        let env = try WindowDragTestEnv.make()
        let (controller, panel) = try await Self.wdMountLauncher(env: env)
        defer {
            controller.hide()
            env.cleanup()
        }
        let screen = try #require(panel.screen ?? NSScreen.main)
        let visible = screen.visibleFrame
        let start = panel.frame.origin
        let opensCentered: Bool = abs(panel.frame.midX - visible.midX) <= 1
        #expect(opensCentered, "precondition: the Launcher opens horizontally centered (midX \(panel.frame.midX), screen \(visible.midX))")

        // The user grabs the empty leading edge of the search header (the BUG-O35 drag handle) and drags the window
        // away, then back so it passes 3 pt from the screen's vertical center line and 2 pt from its horizontal one.
        let grab = NSPoint(x: 6, y: panel.frame.height - LauncherGeometry.searchBarHeight / 2)
        let towardCenterY = visible.midY - panel.frame.midY
        let path: [CGSize] = [
            CGSize(width: 40, height: -10),
            CGSize(width: 120, height: -30),
            CGSize(width: 60, height: towardCenterY / 2),
            CGSize(width: 3, height: towardCenterY + 2),
        ]
        /// Window coordinates that put the pointer `offset` away from where it grabbed the window.
        func pointer(_ offset: CGSize) -> NSPoint {
            NSPoint(x: grab.x + start.x + offset.width - panel.frame.origin.x,
                    y: grab.y + start.y + offset.height - panel.frame.origin.y)
        }
        let baseline = Set(Self.wdOnScreenFullScreenOverlays())
        func newOverlays() -> [String] { Self.wdOnScreenFullScreenOverlays().filter { !baseline.contains($0) } }

        try Self.wdSendMouse(.leftMouseDown, at: grab, in: panel)
        var overlaysSeen: [String] = []
        for offset in path {
            try Self.wdSendMouse(.leftMouseDragged, at: pointer(offset), in: panel)
            try await Self.wdPump(seconds: 0.12)
            overlaysSeen += newOverlays()
        }
        let last = try #require(path.last)
        let movedByApp = panel.frame.origin != start
        let snapX = panel.frame.origin.x - (start.x + last.width)
        let snapY = panel.frame.origin.y - (start.y + last.height)
        try Self.wdSendMouse(.leftMouseUp, at: pointer(last), in: panel)
        try await Self.wdPump(seconds: 0.2)
        let overlaysAfter = newOverlays()

        let noGuideWhileDragging: Bool = overlaysSeen.isEmpty
        #expect(noGuideWhileDragging, "BUG-O41: dragging the Launcher header near the screen center put full-screen guide line window(s) on screen: \(Array(Set(overlaysSeen)))")
        let noGuideAfterRelease: Bool = overlaysAfter.isEmpty
        #expect(noGuideAfterRelease, "BUG-O41: a full-screen guide line window is still on screen after the drag was released: \(overlaysAfter)")
        // An app-driven move must land exactly where the pointer put it (no snap to the center); a move handed to the
        // WindowServer does not run for these synthetic events, so there is nothing to compare then.
        if movedByApp {
            let notSnapped: Bool = abs(snapX) < 0.5 && abs(snapY) < 0.5
            #expect(notSnapped, "BUG-O41: the Launcher snapped toward the screen center instead of staying under the pointer (off by \(snapX), \(snapY) pt)")
        }
        let stillOpen: Bool = controller.isVisible
        #expect(stillOpen, "the Launcher closed while its header was dragged")
    }

    // MARK: BUG-O42: the header drag is the WindowServer's, not a step-by-step move from inside the app

    /// Measured on the real app (real HID events, CGWindowList): a Launcher moved by `setFrameOrigin` on each drag
    /// event lands about one display frame (16.7 ms median, 25 ms p90) behind the pointer, so dragging looks
    /// low-frame-rate; a WindowServer drag (`performDrag`) follows within ~3 ms. The live E2E measures that latency on
    /// the installed app; this guards the cause: header drag events must not move the window from inside the app.
    @Test @MainActor
    func launcherHeaderDragLeavesTheMoveToTheWindowServer() async throws {
        let env = try WindowDragTestEnv.make()
        let (controller, panel) = try await Self.wdMountLauncher(env: env)
        defer {
            controller.hide()
            env.cleanup()
        }
        let start = panel.frame.origin
        let grab = NSPoint(x: 6, y: panel.frame.height - LauncherGeometry.searchBarHeight / 2)
        try Self.wdSendMouse(.leftMouseDown, at: grab, in: panel)
        var movedSteps = 0
        var last = start
        for step in 1...6 {
            let pointer = NSPoint(x: grab.x + CGFloat(step) * 20 + start.x - panel.frame.origin.x,
                                  y: grab.y - CGFloat(step) * 10 + start.y - panel.frame.origin.y)
            try Self.wdSendMouse(.leftMouseDragged, at: pointer, in: panel)
            try await Self.wdPump(seconds: 0.06)
            if panel.frame.origin != last {
                movedSteps += 1
                last = panel.frame.origin
            }
        }
        try Self.wdSendMouse(.leftMouseUp, at: NSPoint(x: grab.x + 120, y: grab.y - 60), in: panel)
        try await Self.wdPump(seconds: 0.15)

        let dx = panel.frame.origin.x - start.x
        let dy = panel.frame.origin.y - start.y
        let notMovedByApp: Bool = movedSteps == 0
        #expect(notMovedByApp, "BUG-O42: the Launcher header drag moved the window from inside the app, \(movedSteps) of 6 drag events (by \(dx), \(dy) pt): an app-driven move lands a display frame behind the pointer, so the drag looks low-frame-rate; the header press must hand the move to the WindowServer")
        let stillOpen: Bool = controller.isVisible
        #expect(stillOpen, "the Launcher closed while its header was dragged")
    }
}
