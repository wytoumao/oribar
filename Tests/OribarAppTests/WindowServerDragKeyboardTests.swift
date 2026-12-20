import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import OribarCore
@testable import OribarUI

// Keys pressed while the WindowServer holds the Launcher header drag. These tests replace the panel's HID-state readers,
// which the BUG-O41/O42 buggy commit lacks, so they live outside WindowDragRegressionTests.swift (the bug-replay gate
// copies that file alone into the buggy commit's worktree).
//
// Measured live on macOS 27 (real HID events): while the WindowServer owns a `performDrag`, an Esc keyDown never reaches
// `NSApplication.sendEvent`, neither during the drag nor after the release, while `CGEventSource.keyState` shows it
// down. The live E2E (step 4c3) presses a real Esc mid-drag on the installed app; these pin the app side.
extension OribarAppIntegrationTests {
    private static let wdEscapeKeyCode: CGKeyCode = 53

    /// Holds the Launcher header drag (as the WindowServer would: button down, no events) with Esc read from `escDown`.
    @MainActor
    private static func wdHoldHeaderDrag(
        panel: OribarFloatingPanel,
        buttonDown: @escaping () -> Bool,
        escDown: @escaping () -> Bool
    ) async throws {
        panel.windowServerDragMouseButtonIsDown = buttonDown
        panel.windowServerDragKeyIsDown = { $0 == wdEscapeKeyCode && escDown() }
        let grab = NSPoint(x: 6, y: panel.frame.height - LauncherGeometry.searchBarHeight / 2)
        try wdSendMouse(.leftMouseDown, at: grab, in: panel)
        try await wdPump(seconds: 0.1)
    }

    @Test @MainActor
    func escPressedWhileTheWindowServerHoldsTheLauncherHeaderDragHidesTheLauncher() async throws {
        let env = try WindowDragTestEnv.make()
        let (controller, panel) = try await Self.wdMountLauncher(env: env)
        defer {
            controller.hide()
            env.cleanup()
        }
        var buttonDown = true
        var escDown = false
        try await Self.wdHoldHeaderDrag(panel: panel, buttonDown: { buttonDown }, escDown: { escDown })
        let held: Bool = panel.isUserDragging && controller.isVisible
        #expect(held, "precondition: the header press handed the move to the WindowServer, is still held, and the Launcher is open")

        escDown = true
        try await Self.wdPump(seconds: 0.1)
        let hiddenWhileHeld: Bool = !controller.isVisible && !panel.isVisible
        #expect(hiddenWhileHeld, "BUG-O43: Esc pressed while the WindowServer held the Launcher header drag did not hide the Launcher: the WindowServer passes no key events to the app during that drag, so the panel must read Esc from the HID key state")

        escDown = false
        buttonDown = false
        try await Self.wdPump(seconds: 0.15)
        let stillHidden: Bool = !controller.isVisible && !panel.isVisible
        #expect(stillHidden, "the Launcher came back on screen when the drag it was hidden in was released")
        let dragOver: Bool = !panel.isUserDragging
        #expect(dragOver, "the panel still reports a drag after it was hidden and the button was released")
    }

    /// Esc mid-drag keeps the Launcher's Esc order (BUG-O34): the first press closes the filter popover only, the next
    /// press closes the Launcher. An Esc already held when the drag starts is not a press.
    @Test @MainActor
    func escPressesDuringTheWindowServerHeaderDragFollowTheLauncherEscOrder() async throws {
        let env = try WindowDragTestEnv.make()
        let (controller, panel) = try await Self.wdMountLauncher(env: env)
        defer {
            controller.hide()
            env.cleanup()
        }
        controller.viewModel.isFilterPopoverVisible = true
        var escDown = true
        try await Self.wdHoldHeaderDrag(panel: panel, buttonDown: { true }, escDown: { escDown })
        let heldEscIgnored: Bool = controller.isVisible && controller.viewModel.isFilterPopoverVisible
        #expect(heldEscIgnored, "an Esc already held when the header drag started acted as a new press (popover open: \(controller.viewModel.isFilterPopoverVisible), Launcher open: \(controller.isVisible))")

        escDown = false
        try await Self.wdPump(seconds: 0.05)
        escDown = true
        try await Self.wdPump(seconds: 0.1)
        let popoverClosedOnly: Bool = !controller.viewModel.isFilterPopoverVisible && controller.isVisible && panel.isUserDragging
        #expect(popoverClosedOnly, "the first Esc during the header drag should close only the filter popover and leave the drag held (popover open: \(controller.viewModel.isFilterPopoverVisible), Launcher open: \(controller.isVisible), dragging: \(panel.isUserDragging))")

        escDown = false
        try await Self.wdPump(seconds: 0.05)
        escDown = true
        try await Self.wdPump(seconds: 0.1)
        let hidden: Bool = !controller.isVisible
        #expect(hidden, "the second Esc during the header drag did not close the Launcher")
    }
}
