import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import OribarCore
@testable import OribarUI

extension OribarAppIntegrationTests {
    /// BUG-O38: clicking the menu-bar icon opened the menu with its top cut off above the screen.
    /// User view: click the real status item, then read where the menu window actually is.
    @Test @MainActor func menuBarPopoverOpensFullyOnScreen() async throws {
        let supportDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-menubar-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: supportDir) }
        let settingsStore = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: supportDir)
        let controller = MenuBarController(themeManager: ThemeManager(settingsStore: settingsStore), settingsStore: settingsStore)

        func statusButtons() -> [NSStatusBarButton] {
            func walk(_ view: NSView) -> [NSStatusBarButton] {
                ((view as? NSStatusBarButton).map { [$0] } ?? []) + view.subviews.flatMap(walk)
            }
            return NSApplication.shared.windows.compactMap(\.contentView).flatMap(walk)
        }
        func visiblePopoverWindows() -> [NSWindow] {
            NSApplication.shared.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        }

        let buttonsBefore = Set(statusButtons().map(ObjectIdentifier.init))
        controller.install()
        defer {
            controller.closePopover()
            settingsStore.update { $0.hideMenubarIcon = true }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        let button = try #require(statusButtons().first { !buttonsBefore.contains(ObjectIdentifier($0)) }, "Oribar status item was not installed")
        let screen = try #require(button.window?.screen, "Oribar status item is not on any screen")
        let popoversBefore = Set(visiblePopoverWindows().map(ObjectIdentifier.init))

        // Fire the button's own action, exactly what a click delivers. `performClick` would spin a nested event loop
        // whose queued CFRunLoopStop ends the test process; the live E2E covers the real mouse click.
        let click = { _ = button.sendAction(button.action, to: button.target) }

        // First open and a re-open: both must land fully inside the visible frame.
        for attempt in 1...2 {
            click()
            try await Task.sleep(nanoseconds: 700_000_000)
            let menu = try #require(
                visiblePopoverWindows().first { !popoversBefore.contains(ObjectIdentifier($0)) },
                "clicking the status item did not open the menu (attempt \(attempt))"
            )
            let frame = menu.frame
            let visible = screen.visibleFrame
            #expect(frame.height > 300, "menu content did not render (attempt \(attempt)): \(frame)")
            #expect(
                visible.contains(frame),
                "BUG-O38: menu-bar popover leaves the screen's visible frame by top=\(Int(max(0, frame.maxY - visible.maxY)))pt bottom=\(Int(max(0, visible.minY - frame.minY)))pt left=\(Int(max(0, visible.minX - frame.minX)))pt right=\(Int(max(0, frame.maxX - visible.maxX)))pt (attempt \(attempt), window=\(frame), visible=\(visible))"
            )
            click()
            try await Task.sleep(nanoseconds: 400_000_000)
            #expect(!menu.isVisible, "second click did not close the menu (attempt \(attempt))")
        }
    }
}
