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
