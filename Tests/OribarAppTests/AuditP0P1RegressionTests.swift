import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import OribarAppRuntime
@testable import OribarClipboard
@testable import OribarCore
@testable import OribarExtensions
@testable import OribarSearch
@testable import OribarUI

// Black-box regressions for the 2026-12-15 E2E audit (BUG-O11 … BUG-O23).
//
// Every test drives real user input (NSEvent key presses, AX button presses on the live SwiftUI
// tree, typing into the focused field editor) and asserts the user-observable result (SQLite rows,
// settings values, window frames, focus, AX values). The file intentionally references ONLY APIs
// that already exist on the pre-fix commit recorded in the bug catalog, so each test compiles there and fails Red.
extension OribarAppIntegrationTests {
    // MARK: - Shared helpers

    private struct AuditEnv {
        let rootDir: URL
        let settingsStore: SettingsStore
        let themeManager: ThemeManager
        let hotkeyManager: GlobalHotkeyManager

        @MainActor
        static func make() throws -> AuditEnv {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-audit-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let store = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: root)
            return AuditEnv(
                rootDir: root,
                settingsStore: store,
                themeManager: ThemeManager(settingsStore: store),
                hotkeyManager: GlobalHotkeyManager()
            )
        }

        @MainActor
        func makeContainer() -> AppContainer {
            AppContainer(
                settingsStore: settingsStore,
                themeManager: themeManager,
                hotkeyManager: hotkeyManager,
                pasteboardClient: InMemoryPasteboardClient(),
                presentInitAlerts: false
            )
        }

        @MainActor
        func cleanup(container: AppContainer? = nil) {
            container?.stopInteractiveServices()
            hotkeyManager.unregisterAll()
            try? FileManager.default.removeItem(at: rootDir)
        }
    }

    private final class AuditRecordingSearchService: LauncherSearchServicing, @unchecked Sendable {
        private let lock = NSLock()
        private var _executedItemIDs: [String] = []
        private let resultsProvider: @Sendable (String) -> [SearchItem]
        private let searchDelayNanoseconds: UInt64

        init(searchDelayNanoseconds: UInt64 = 0, resultsProvider: @escaping @Sendable (String) -> [SearchItem]) {
            self.searchDelayNanoseconds = searchDelayNanoseconds
            self.resultsProvider = resultsProvider
        }

        var executedItemIDs: [String] {
            lock.lock()
            defer { lock.unlock() }
            return _executedItemIDs
        }

        func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
            if searchDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: searchDelayNanoseconds)
            }
            return resultsProvider(query.rawText)
        }

        func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
            resultsProvider(subQuery)
        }

        func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
            record(item.id)
            return ActionExecutionResult(shouldDismissLauncher: false)
        }

        private func record(_ id: String) {
            lock.lock()
            _executedItemIDs.append(id)
            lock.unlock()
        }
    }

    private final class AuditRecordingAIService: AIChatServicing {
        var config = AIProviderConfigDTO()
        var updateCalls: [AIProviderConfigDTO] = []

        func loadRoles() async -> [AIRoleDTO] { [] }
        func providerConfig() -> AIProviderConfigDTO { config }
        func updateProviderConfig(_ config: AIProviderConfigDTO) {
            updateCalls.append(config)
            self.config = config
        }
        func send(
            messages: [AIChatMessageDTO],
            role: AIRoleDTO,
            model: String,
            onChunk: @escaping @MainActor (_ textDelta: String, _ reasoningDelta: String?) -> Void
        ) async throws {}
        func cancelStreaming() {}
    }

    /// Deterministic window driver: never touches real windows even though the test host is AX-trusted.
    private struct AuditFakeWindowDriver: WindowSystemDriver {
        func isAccessibilityTrusted() -> Bool { true }
        func availableScreens() -> [ManagedScreenFrame] {
            let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
            return [ManagedScreenFrame(id: "audit-screen", entireBounds: bounds, visibleArea: bounds)]
        }
        func frontmostWindow() -> ManagedWindowSnapshot? {
            ManagedWindowSnapshot(windowKey: "audit-window", frame: CGRect(x: 100, y: 100, width: 600, height: 400))
        }
        func setFrontmostWindowFrame(_ frame: CGRect) -> Bool { true }
    }

    @MainActor
    private static func auditPump(_ seconds: TimeInterval = 0.08) async throws {
        let steps = max(1, Int((seconds / 0.02).rounded()))
        for _ in 0..<steps {
            await Task.yield()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Pumps the main run loop for `seconds` of real time. `auditPump` counts 20 ms steps, and a step takes about
    /// five times longer on a slow CI runner, so use this one when the code under test measures real time.
    @MainActor
    private static func auditPumpWallClock(_ seconds: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            await Task.yield()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @MainActor
    private static func auditKey(
        _ keyCode: UInt16,
        chars: String,
        modifiers: NSEvent.ModifierFlags = [],
        window: NSWindow?,
        type: NSEvent.EventType = .keyDown,
        isARepeat: Bool = false
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars,
            isARepeat: isARepeat,
            keyCode: keyCode
        )
    }

    /// Turns on AppKit's `AXEnhancedUserInterface` (what assistive clients set) so SwiftUI exposes its
    /// accessibility tree in-process. Returns a closure restoring the default.
    @MainActor
    private static func auditEnableAccessibilityTree() -> () -> Void {
        let selector = NSSelectorFromString("accessibilitySetEnhancedUserInterfaceAttribute:")
        NSApplication.shared.perform(selector, with: NSNumber(value: true))
        return { NSApplication.shared.perform(selector, with: NSNumber(value: false)) }
    }

    @MainActor
    private static func auditAXChildren(_ element: AnyObject) -> [AnyObject] {
        ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }

    @MainActor
    private static func auditFindAX(in root: AnyObject, label: String, role: NSAccessibility.Role? = .button, depth: Int = 0) -> AnyObject? {
        guard depth < 80 else { return nil }
        let elementLabel = (root.accessibilityLabel?() ?? nil) ?? ""
        let elementRole = root.accessibilityRole?() ?? nil
        if elementLabel == label && (role == nil || elementRole == role) {
            return root
        }
        for child in auditAXChildren(root) {
            if let hit = auditFindAX(in: child, label: label, role: role, depth: depth + 1) {
                return hit
            }
        }
        return nil
    }

    @MainActor
    private static func auditCollectAX(in root: AnyObject, depth: Int = 0, into out: inout [AnyObject]) {
        guard depth < 80 else { return }
        out.append(root)
        for child in auditAXChildren(root) {
            auditCollectAX(in: child, depth: depth + 1, into: &out)
        }
    }

    /// Presses the AX button labelled `label` (exactly like VoiceOver / an AX automation client would).
    @MainActor
    @discardableResult
    private static func auditPress(_ label: String, in root: AnyObject) async throws -> Bool {
        guard let button = auditFindAX(in: root, label: label) else { return false }
        let pressed = button.accessibilityPerformPress?() ?? false
        try await auditPump(0.12)
        return pressed
    }

    @MainActor
    private static func auditMountOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let win = NSWindow(
            contentRect: CGRect(x: 140, y: 140, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.alphaValue = 0.001
        let host = NSHostingView(rootView: view)
        win.contentView = host
        win.orderBack(nil)
        win.displayIfNeeded()
        return (win, host)
    }

    @MainActor
    private static func auditAllTextFields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        var found: [NSTextField] = []
        if let tf = view as? NSTextField { found.append(tf) }
        for sub in view.subviews { found.append(contentsOf: auditAllTextFields(in: sub)) }
        return found
    }

    private static func auditDatabaseBytes(at url: URL) -> Data {
        var data = Data()
        for suffix in ["", "-wal", "-shm", "-journal"] {
            if let chunk = try? Data(contentsOf: URL(fileURLWithPath: url.path + suffix)) {
                data.append(chunk)
            }
        }
        return data
    }

    // MARK: - BUG-O11: Clipboard ⌘⌫ while editing search must edit text, never delete history rows

    @Test @MainActor
    func clipboardCommandDeleteInSearchFieldEditsTextAndKeepsRows() async throws {
        let env = try AuditEnv.make()
        let container = env.makeContainer()
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }
        let store = container.clipboardModule.clipboardStore
        _ = try store.addText("audit abc first row", at: Date().addingTimeInterval(-30))
        _ = try store.addText("audit abc second row", at: Date().addingTimeInterval(-20))
        _ = try store.addText("audit unrelated row", at: Date().addingTimeInterval(-10))
        let rowCountBefore = store.items.count

        let vm = container.uiCoordinator.clipboardViewModel
        vm.viewMode = .dynamicList
        vm.query = "abc"
        container.uiCoordinator.clipboardController.show()
        try await Self.auditPump(0.25)
        #expect(vm.items.count == 2)

        let searchPanel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && $0.frame.size == ClipboardGeometry.searchPillSize
        }))
        let editor = try #require(searchPanel.firstResponder as? NSTextView)
        #expect(editor.string == "abc")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))

        // User presses ⌘⌫ (macOS "delete to beginning of line") while typing in the search field.
        NSApp.sendEvent(try #require(Self.auditKey(51, chars: "\u{7F}", modifiers: .command, window: searchPanel)))
        try await Self.auditPump(0.25)

        #expect(store.items.count == rowCountBefore)
        #expect(store.items.contains { $0.plainText == "audit abc first row" })
        #expect(store.items.contains { $0.plainText == "audit abc second row" })
        #expect(vm.query.isEmpty)

        // Holding ⌘⌫ slightly past clearing the query sends auto-repeat events that must never delete rows.
        NSApp.sendEvent(try #require(Self.auditKey(51, chars: "\u{7F}", modifiers: .command, window: searchPanel, isARepeat: true)))
        try await Self.auditPump(0.2)
        #expect(store.items.count == rowCountBefore)
    }

    // MARK: - BUG-O12: Filtered Clear Unpinned must stay inside the filter and require confirmation

    @Test @MainActor
    func filteredClearDoesNotWipeOtherUnpinned() async throws {
        let env = try AuditEnv.make()
        let container = env.makeContainer()
        defer {
            container.uiCoordinator.clipboardController.hideAll()
            env.cleanup(container: container)
        }
        let store = container.clipboardModule.clipboardStore
        _ = try store.addText("filter abc one", at: Date().addingTimeInterval(-40))
        _ = try store.addText("filter abc two", at: Date().addingTimeInterval(-30))
        _ = try store.addText("outside filter keep", at: Date().addingTimeInterval(-20))
        let pinned = try store.addText("pinned abc keep", at: Date().addingTimeInterval(-10))
        _ = try store.togglePin(id: try #require(pinned).id)

        let vm = container.uiCoordinator.clipboardViewModel
        vm.query = "abc"
        vm.reload(selectFirst: true)
        try await Self.auditPump(0.2)
        #expect(vm.items.count == 3)

        // 1. Clear Unpinned with an active "abc" filter only removes the visible unpinned rows.
        vm.clearUnpinned()
        try await Self.auditPump(0.25)
        #expect(store.items.contains { $0.plainText == "outside filter keep" })
        #expect(store.items.contains { $0.plainText == "pinned abc keep" })
        #expect(!store.items.contains { $0.plainText == "filter abc one" })
        #expect(!store.items.contains { $0.plainText == "filter abc two" })

        // 2. A single ⇧⌘⌫ keypress never silently destroys history.
        _ = try store.addText("second wave a", at: Date().addingTimeInterval(-5))
        _ = try store.addText("second wave b", at: Date().addingTimeInterval(-4))
        vm.query = ""
        vm.viewMode = .dynamicList
        container.uiCoordinator.clipboardController.show()
        try await Self.auditPump(0.25)
        let unpinnedBefore = store.items.filter { !$0.isPinned }.count
        #expect(unpinnedBefore == 3)

        let shiftCmdDelete = try #require(Self.auditKey(51, chars: "\u{7F}", modifiers: [.command, .shift], window: NSApp.keyWindow))
        NSApp.sendEvent(shiftCmdDelete)
        try await Self.auditPump(0.25)
        #expect(store.items.filter { !$0.isPinned }.count == unpinnedBefore)

        // 3. Esc cancels the pending confirmation without deleting anything.
        NSApp.sendEvent(try #require(Self.auditKey(53, chars: "\u{1B}", window: NSApp.keyWindow)))
        try await Self.auditPump(0.2)
        #expect(store.items.filter { !$0.isPinned }.count == unpinnedBefore)
        #expect(container.uiCoordinator.clipboardController.isVisible == true)

        // 4. ⇧⌘⌫ followed by a deliberate (non-repeat) Return confirms and clears unpinned only.
        NSApp.sendEvent(try #require(Self.auditKey(51, chars: "\u{7F}", modifiers: [.command, .shift], window: NSApp.keyWindow)))
        try await Self.auditPump(0.15)
        NSApp.sendEvent(try #require(Self.auditKey(36, chars: "\r", window: NSApp.keyWindow, isARepeat: true)))
        try await Self.auditPump(0.15)
        #expect(store.items.filter { !$0.isPinned }.count == unpinnedBefore)
        NSApp.sendEvent(try #require(Self.auditKey(36, chars: "\r", window: NSApp.keyWindow)))
        try await Self.auditPump(0.3)
        #expect(store.items.filter { !$0.isPinned }.isEmpty)
        #expect(store.items.contains { $0.plainText == "pinned abc keep" })
    }

    // MARK: - BUG-O13: Held-Return auto-repeat must not confirm system commands; Sleep needs confirmation

    @Test @MainActor
    func systemCommandConfirmIgnoresKeyRepeatAndSleepNeedsConfirm() async throws {
        #expect(SystemCommandProvider.coreOribarDefinitions.first(where: { $0.commandID == "sleep" })?.defaultNeedsConfirmation == true)
        #expect(SettingsSnapshot.defaultSystemCommands.first(where: { $0.commandID == "sleep" })?.needsConfirmation == true)

        let env = try AuditEnv.make()
        defer { env.cleanup() }
        let shutdownItem = SearchItem(
            id: "audit.system.shutdown",
            title: "Shut Down",
            category: .systemCommand,
            actions: [ActionItem(id: "run", kind: .open, title: "Shut Down", iconName: "power", isPrimary: true, requiresConfirmation: true)]
        )

        // 1. View-model level: two invocations within a few ms (double Return) never execute.
        let service = AuditRecordingSearchService { _ in [shutdownItem] }
        let vm = LauncherViewModel(searchService: service, settingsStore: env.settingsStore)
        vm.items = [shutdownItem]
        vm.selectedItemIndex = 0
        vm.executeSelectedAction()
        #expect(vm.pendingConfirmationItem?.id == shutdownItem.id)
        vm.executeSelectedAction()
        try await Self.auditPump(0.15)
        #expect(service.executedItemIDs.isEmpty)

        // A deliberate confirmation after the safety interval executes exactly once.
        try await Self.auditPump(0.4)
        vm.executeSelectedAction()
        try await Self.auditPump(0.15)
        #expect(service.executedItemIDs == [shutdownItem.id])

        // 2. Real launcher panel: held Return (isARepeat) must never confirm.
        let container = env.makeContainer()
        defer {
            container.uiCoordinator.launcherController.hide()
            container.stopInteractiveServices()
        }
        let panelService = AuditRecordingSearchService { _ in [shutdownItem] }
        let launcherVM = container.uiCoordinator.launcherViewModel
        launcherVM.searchService = panelService
        container.uiCoordinator.launcherController.show(initialQuery: "shutdown")
        try await Self.auditPump(0.3)
        launcherVM.items = [shutdownItem]
        launcherVM.selectedItemIndex = 0
        let launcherPanel = NSApp.keyWindow
        NSApp.sendEvent(try #require(Self.auditKey(36, chars: "\r", window: launcherPanel)))
        try await Self.auditPump(0.1)
        #expect(launcherVM.pendingConfirmationItem?.id == shutdownItem.id)
        try await Self.auditPump(0.5)
        for _ in 0..<5 {
            NSApp.sendEvent(try #require(Self.auditKey(36, chars: "\r", window: launcherPanel, isARepeat: true)))
            try await Self.auditPump(0.03)
        }
        try await Self.auditPump(0.15)
        #expect(panelService.executedItemIDs.isEmpty)
    }

    // MARK: - BUG-O14: Reset Defaults asks first and writes a .oriconfs backup before wiping

    @Test @MainActor
    func resetDefaultsRequiresConfirmationAndKeepsBackup() async throws {
        let env = try AuditEnv.make()
        defer { env.cleanup() }
        let restoreAX = Self.auditEnableAccessibilityTree()
        defer { restoreAX() }

        let customValue = SettingsSnapshot.default.maxSearchResults + 17
        env.settingsStore.update { $0.maxSearchResults = customValue }
        let (win, host) = Self.auditMountOffscreen(
            SettingsRootView(settingsStore: env.settingsStore, themeManager: env.themeManager, initialTab: .about),
            size: SecondaryPanelGeometry.settingsSize
        )
        defer { win.orderOut(nil) }
        try await Self.auditPump(0.3)

        // One click on Reset Defaults must not wipe anything.
        #expect(try await Self.auditPress("Reset Defaults", in: host))
        try await Self.auditPump(0.2)
        #expect(env.settingsStore.snapshot.maxSearchResults == customValue)

        // Cancelling the confirmation keeps settings intact.
        #expect(try await Self.auditPress("Cancel", in: host))
        #expect(env.settingsStore.snapshot.maxSearchResults == customValue)

        // Confirming backs up first, then resets.
        #expect(try await Self.auditPress("Reset Defaults", in: host))
        #expect(try await Self.auditPress("Back Up & Reset", in: host))
        try await Self.auditPump(0.2)
        #expect(env.settingsStore.snapshot.maxSearchResults == SettingsSnapshot.default.maxSearchResults)

        let backupDir = env.rootDir.appendingPathComponent("Backups", isDirectory: true)
        let backups = ((try? FileManager.default.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "oriconfs" }
        #expect(backups.count == 1)
        if let backup = backups.first {
            let restored = try JSONDecoder().decode(SettingsSnapshot.self, from: Data(contentsOf: backup))
            #expect(restored.maxSearchResults == customValue)
        }
    }

    // MARK: - BUG-O15: AI API key is masked in the UI and never persisted as plaintext

    @Test @MainActor
    func aiProviderApiKeyIsSecureAndNotPersistedInPlaintext() async throws {
        let env = try AuditEnv.make()
        defer { env.cleanup() }
        let freshKey = "oribar-audit-secret-\(UUID().uuidString.prefix(8))"
        let legacyKey = "oribar-audit-legacy-\(UUID().uuidString.prefix(8))"

        // 1. Saving a key through the service never writes it to SQLite bytes; reload still resolves it.
        let dbURL = env.rootDir.appendingPathComponent("ai-fresh.sqlite3")
        do {
            let sqlite = try SQLiteStore(url: dbURL)
            let service = try AIChatService(store: sqlite)
            var cfg = AIChatConfiguration.deepSeekDefault
            cfg.apiKey = freshKey
            try service.updateConfiguration(cfg)
            let reloaded = try AIChatService(store: sqlite)
            #expect(reloaded.configuration.apiKey == freshKey)
        }
        let freshBytes = Self.auditDatabaseBytes(at: dbURL)
        #expect(!freshBytes.isEmpty)
        #expect(freshBytes.range(of: Data(freshKey.utf8)) == nil)

        // 2. A legacy plaintext key already in SQLite is migrated out and scrubbed on load.
        let legacyURL = env.rootDir.appendingPathComponent("ai-legacy.sqlite3")
        do {
            let sqlite = try SQLiteStore(url: legacyURL)
            var legacy = AIChatConfiguration.deepSeekDefault
            legacy.apiKey = legacyKey
            try sqlite.setCodable(legacy, forKey: "oribar.aichat.config.v1")
            let migrated = try AIChatService(store: sqlite)
            #expect(migrated.configuration.apiKey == legacyKey)
        }
        #expect(Self.auditDatabaseBytes(at: legacyURL).range(of: Data(legacyKey.utf8)) == nil)

        // 3. The setup sheet shows the key in a secure (masked) field: no plaintext AX/text value.
        let restoreAX = Self.auditEnableAccessibilityTree()
        defer { restoreAX() }
        let vm = AIChatViewModel()
        vm.providerConfig.apiKey = freshKey
        vm.showAPIKeySetupSheet = true
        let tokens = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)
        let (win, host) = Self.auditMountOffscreen(
            AIChatWindowView(viewModel: vm, tokens: tokens, language: "en"),
            size: SecondaryPanelGeometry.aiChatSize
        )
        defer { win.orderOut(nil) }
        try await Self.auditPump(0.25)

        let fields = Self.auditAllTextFields(in: host)
        #expect(fields.contains { $0 is NSSecureTextField })
        #expect(!fields.contains { !($0 is NSSecureTextField) && $0.stringValue == freshKey })
        var axNodes: [AnyObject] = []
        Self.auditCollectAX(in: host, into: &axNodes)
        let valueSelector = NSSelectorFromString("accessibilityValue")
        let leaked = axNodes.contains { node in
            guard let object = node as? NSObject, object.responds(to: valueSelector) else { return false }
            return (object.perform(valueSelector)?.takeUnretainedValue() as? String) == freshKey
        }
        #expect(leaked == false)
    }

    // MARK: - BUG-O16: Keyboard-clean overlay becomes key, swallows keys, and unlocks on a 2 s Esc hold

    @Test @MainActor
    func keyboardCleanOverlayIsKeyAndSwallowsKeysAndHoldEscExits() async throws {
        let env = try AuditEnv.make()
        let container = env.makeContainer()
        defer { env.cleanup(container: container) }

        container.searchAdapter.onKeyboardCleanMode()
        try await Self.auditPump(0.2)
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? .zero
        let overlay = try #require(NSApp.windows.first(where: {
            $0.isVisible && $0.level == .screenSaver && $0.frame == screenFrame
        }))
        overlay.alphaValue = 0.001 // keep the live test run from flashing a full-screen dark overlay
        defer { overlay.orderOut(nil) }

        #expect(overlay.canBecomeKey == true)

        // Ordinary keystrokes are swallowed and do not unlock.
        NSApp.sendEvent(try #require(Self.auditKey(0, chars: "a", window: overlay)))
        try await Self.auditPump(0.1)
        #expect(overlay.isVisible == true)

        // Tapping (releasing) Esc early does not unlock. The hold is measured in real time, so the test is too.
        NSApp.sendEvent(try #require(Self.auditKey(53, chars: "\u{1B}", window: overlay)))
        try await Self.auditPumpWallClock(0.5)
        NSApp.sendEvent(try #require(Self.auditKey(53, chars: "\u{1B}", window: overlay, type: .keyUp)))
        try await Self.auditPumpWallClock(1.9)
        #expect(overlay.isVisible == true)

        // Holding Esc unlocks after ~2 s (not instantly).
        NSApp.sendEvent(try #require(Self.auditKey(53, chars: "\u{1B}", window: overlay)))
        try await Self.auditPumpWallClock(1.0)
        #expect(overlay.isVisible == true)
        try await Self.auditPumpWallClock(1.5)
        #expect(overlay.isVisible == false)
    }

    // MARK: - BUG-O17: Translate & Notes focus their editor on open so typing lands immediately

    @Test @MainActor
    func translateAndNotesFocusFirstEditableOnOpenAndTypingLands() async throws {
        let env = try AuditEnv.make()
        let container = env.makeContainer()
        let coordinator = container.uiCoordinator
        defer {
            coordinator.translateController.hide()
            coordinator.notesController.hide()
            env.cleanup(container: container)
        }

        coordinator.translateViewModel.sourceText = ""
        coordinator.translateController.show()
        try await Self.auditPump(0.2)
        let translatePanel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && Int($0.frame.width) == Int(TranslateGeometry.width)
        }))
        let translateEditor = translatePanel.firstResponder as? NSTextView
        #expect(translateEditor?.isEditable == true)
        if let translateEditor {
            translateEditor.insertText("Hello Oribar", replacementRange: translateEditor.selectedRange())
            try await Self.auditPump(0.1)
            #expect(coordinator.translateViewModel.sourceText == "Hello Oribar")

            let cmdA = try #require(Self.auditKey(0, chars: "a", modifiers: .command, window: translatePanel))
            #expect(translatePanel.performKeyEquivalent(with: cmdA) == true)
            translateEditor.deleteBackward(nil)
            try await Self.auditPump(0.1)
            #expect(coordinator.translateViewModel.sourceText.isEmpty)
        }
        translatePanel.cancelOperation(nil)
        #expect(coordinator.translateController.isVisible == false)

        coordinator.notesViewModel.createNewNote()
        try await Self.auditPump(0.1)
        coordinator.notesController.show()
        try await Self.auditPump(0.4)
        let notesPanel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && $0.frame.size == SecondaryPanelGeometry.notesSize
        }))
        let notesEditor = notesPanel.firstResponder as? NSTextView
        #expect(notesEditor?.isEditable == true)
        if let notesEditor {
            notesEditor.insertText("typed-from-audit", replacementRange: notesEditor.selectedRange())
            try await Self.auditPump(0.1)
            let typedLanded = coordinator.notesViewModel.selectedNote?.markdownBody.contains("typed-from-audit") == true
                || coordinator.notesViewModel.searchQuery.contains("typed-from-audit")
            #expect(typedLanded)
        }
        notesPanel.cancelOperation(nil)
        #expect(coordinator.notesController.isVisible == false)
    }

    // MARK: - BUG-O18: Translate panel keeps a top gap under the menu bar and its content fits inside

    @Test @MainActor
    func translatePanelChildrenStayInsideFrameWithTopGap() async throws {
        let env = try AuditEnv.make()
        let container = env.makeContainer()
        defer {
            container.uiCoordinator.translateController.hide()
            env.cleanup(container: container)
        }
        let restoreAX = Self.auditEnableAccessibilityTree()
        defer { restoreAX() }

        container.uiCoordinator.translateViewModel.sourceText = ""
        container.uiCoordinator.translateViewModel.results = []
        container.uiCoordinator.translateController.show()
        try await Self.auditPump(0.3)
        let panel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && Int($0.frame.width) == Int(TranslateGeometry.width)
        }))
        let visible = try #require((panel.screen ?? NSScreen.main)?.visibleFrame)
        #expect(visible.maxY - panel.frame.maxY >= 8)

        let host = try #require(panel.contentView)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height <= panel.frame.height + 1)

        var nodes: [AnyObject] = []
        Self.auditCollectAX(in: host, into: &nodes)
        let window = panel.frame.insetBy(dx: -1, dy: -1)
        let overflowing = nodes.compactMap { node -> CGRect? in
            guard let frame = node.accessibilityFrame?(), frame.width > 0, frame.height > 0 else { return nil }
            return window.contains(frame) ? nil : frame
        }
        #expect(nodes.count > 3)
        #expect(overflowing.isEmpty, "AX children outside window \(panel.frame): \(overflowing)")
    }

    // MARK: - BUG-O19: AI provider sheet Cancel rolls back preset edits; underlying chat is modal-hidden

    @Test @MainActor
    func deepSeekPresetCancelRollsBack() async throws {
        let restoreAX = Self.auditEnableAccessibilityTree()
        defer { restoreAX() }
        let service = AuditRecordingAIService()
        let vm = AIChatViewModel(service: service)
        let original = vm.providerConfig
        vm.showAPIKeySetupSheet = true
        let tokens = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)
        let (win, host) = Self.auditMountOffscreen(
            AIChatWindowView(viewModel: vm, tokens: tokens, language: "en"),
            size: SecondaryPanelGeometry.aiChatSize
        )
        defer { win.orderOut(nil) }
        try await Self.auditPump(0.25)

        // While the sheet is open, the covered chat controls are hidden from AX (modal isolation).
        #expect(Self.auditFindAX(in: host, label: "Configure API Key") == nil)
        #expect(Self.auditFindAX(in: host, label: "Set API Key") == nil)

        #expect(try await Self.auditPress("Use DeepSeek Preset", in: host))
        #expect(try await Self.auditPress("Cancel", in: host))
        #expect(vm.showAPIKeySetupSheet == false)
        #expect(vm.providerConfig == original)
        #expect(service.updateCalls.isEmpty)

        // Re-open: preset + Save commits once, to both the view model and the service.
        vm.showAPIKeySetupSheet = true
        try await Self.auditPump(0.2)
        #expect(try await Self.auditPress("Use DeepSeek Preset", in: host))
        #expect(try await Self.auditPress("Save", in: host))
        #expect(vm.providerConfig.providerName == "DeepSeek")
        #expect(vm.providerConfig.selectedModel == "deepseek-reasoner")
        #expect(service.updateCalls.count == 1)
    }

    // MARK: - BUG-O20: ⌘1…⌘9 switch AI roles; the default role is highlighted

    @Test @MainActor
    func aiChatCommandDigitSwitchesSelectedRole() async throws {
        let env = try AuditEnv.make()
        defer { env.cleanup() }
        let vm = AIChatViewModel()
        vm.providerConfig.apiKey = "audit-key"
        vm.roles = [
            AIRoleDTO(id: "role.audit.alpha", name: "Audit Alpha", iconName: "sparkles", systemPrompt: "a", model: "gpt-4o-mini"),
            AIRoleDTO(id: "role.audit.beta", name: "Audit Beta", iconName: "sparkles", systemPrompt: "b", model: "gpt-4o-mini"),
            AIRoleDTO(id: "role.audit.gamma", name: "Audit Gamma", iconName: "sparkles", systemPrompt: "c", model: "gpt-4o-mini")
        ]
        // Runtime roles replace the built-ins: the first one must be the highlighted (selected) role.
        #expect(vm.selectedRoleID == "role.audit.alpha")

        let controller = AIChatWindowController(viewModel: vm, themeManager: env.themeManager)
        defer { controller.hide() }
        controller.show()
        try await Self.auditPump(0.2)
        let panel = try #require(NSApp.windows.first(where: {
            $0.isVisible && ($0 as? OribarFloatingPanel) != nil && $0.frame.size == SecondaryPanelGeometry.aiChatSize
        }))

        NSApp.sendEvent(try #require(Self.auditKey(19, chars: "2", modifiers: .command, window: panel)))
        try await Self.auditPump(0.1)
        #expect(vm.selectedRoleID == "role.audit.beta")
        NSApp.sendEvent(try #require(Self.auditKey(20, chars: "3", modifiers: .command, window: panel)))
        try await Self.auditPump(0.1)
        #expect(vm.selectedRoleID == "role.audit.gamma")
        // Out-of-range digit leaves the selection unchanged.
        NSApp.sendEvent(try #require(Self.auditKey(25, chars: "9", modifiers: .command, window: panel)))
        try await Self.auditPump(0.1)
        #expect(vm.selectedRoleID == "role.audit.gamma")
    }

    // MARK: - BUG-O21: Launcher ⌘N during an in-flight search runs the row the user sees

    private static let auditLauncherRow: @Sendable (String) -> SearchItem = { id in
        SearchItem(
            id: id,
            title: id,
            category: .app,
            actions: [ActionItem(id: "open", kind: .open, title: "Open", iconName: "arrow.up.forward.app", isPrimary: true)]
        )
    }

    @Test @MainActor
    func executeRowDoesNotResetToNewFirstRow() async throws {
        let env = try AuditEnv.make()
        defer { env.cleanup() }
        let row = Self.auditLauncherRow
        let service = AuditRecordingSearchService(searchDelayNanoseconds: 300_000_000) { query in
            query.contains("new") ? [row("fresh-1"), row("fresh-2"), row("fresh-3")] : [row("old-1"), row("old-2"), row("old-3")]
        }
        let vm = LauncherViewModel(searchService: service, settingsStore: env.settingsStore)
        vm.items = [row("old-1"), row("old-2"), row("old-3")]

        vm.queryText = "new query" // starts a slow (300 ms) search; results on screen are still old-*
        try await Self.auditPump(0.06)
        #expect(vm.isSearching == true)
        vm.executeRow(at: 2) // user presses ⌘2 on the visible "old-2"
        try await Self.auditPump(0.8)
        #expect(service.executedItemIDs == ["old-2"])
    }

    // MARK: - BUG-O22: Custom Layout Save & Apply validates; steps and saved layouts can be deleted

    @Test @MainActor
    func saveApplyRejectsEmptyAndDuplicate() async throws {
        let env = try AuditEnv.make()
        defer { env.cleanup() }
        let restoreAX = Self.auditEnableAccessibilityTree()
        defer { restoreAX() }

        let windowService = WindowManagementService(settingsStore: env.settingsStore, driver: AuditFakeWindowDriver())
        let vm = LauncherViewModel(settingsStore: env.settingsStore)
        vm.windowManagementService = WindowManagementAdapter(service: windowService)
        let tokens = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)
        let (win, host) = Self.auditMountOffscreen(
            InlineWindowManagementGridView(viewModel: vm, settingsStore: env.settingsStore, tokens: tokens, language: "en"),
            size: CGSize(width: 760, height: 460)
        )
        defer { win.orderOut(nil) }
        try await Self.auditPump(0.25)

        #expect(try await Self.auditPress("+ Custom Layout", in: host))
        #expect(try await Self.auditPress("Save & Apply", in: host))
        #expect(env.settingsStore.snapshot.customWindowLayouts.count == 1)

        // Saving the same name again must be rejected instead of appending a duplicate.
        if Self.auditFindAX(in: host, label: "Save & Apply") == nil {
            #expect(try await Self.auditPress("+ Custom Layout", in: host))
        }
        #expect(try await Self.auditPress("Save & Apply", in: host))
        #expect(env.settingsStore.snapshot.customWindowLayouts.count == 1)

        // Steps can be removed individually.
        #expect(try await Self.auditPress("Delete Step 3", in: host))
        #expect(Self.auditFindAX(in: host, label: "Delete Step 3") == nil)

        // Saved layouts can be deleted from the builder.
        let savedName = try #require(env.settingsStore.snapshot.customWindowLayouts.first?.name)
        #expect(try await Self.auditPress("Delete Layout \(savedName)", in: host))
        #expect(env.settingsStore.snapshot.customWindowLayouts.isEmpty)
    }

    // MARK: - BUG-O23: Snippet/Note delete needs confirmation; image rows cannot open the text editor

    @Test @MainActor
    func snippetAndNoteDeleteRequireConfirmOrUndo() async throws {
        let env = try AuditEnv.make()
        let container = env.makeContainer()
        defer { env.cleanup(container: container) }
        let restoreAX = Self.auditEnableAccessibilityTree()
        defer { restoreAX() }
        let tokens = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)

        // 1. Snippets: a single Delete click keeps the snippet until explicitly confirmed.
        let snippetsVM = container.uiCoordinator.snippetsViewModel
        let saved = await snippetsVM.saveSnippet(SnippetEntryDTO(title: "Audit Keep Me", content: "keep this snippet"))
        #expect(saved == true)
        try await Self.auditPump(0.15)
        snippetsVM.snippets = await snippetsVM.service?.loadSnippets(groupID: nil, query: "") ?? []
        let snippet = try #require(snippetsVM.snippets.first { $0.title == "Audit Keep Me" })
        snippetsVM.selectedSnippetID = snippet.id
        let (snipWin, snipHost) = Self.auditMountOffscreen(
            SnippetsManagerView(viewModel: snippetsVM, tokens: tokens, language: "en"),
            size: CGSize(width: 820, height: 560)
        )
        defer { snipWin.orderOut(nil) }
        try await Self.auditPump(0.25)

        #expect(try await Self.auditPress("Delete", in: snipHost))
        try await Self.auditPump(0.15)
        let afterSingleClick = await snippetsVM.service?.loadSnippets(groupID: nil, query: "") ?? []
        #expect(afterSingleClick.contains { $0.id == snippet.id })
        #expect(snippetsVM.snippets.contains { $0.id == snippet.id })

        #expect(try await Self.auditPress("Cancel", in: snipHost))
        #expect(snippetsVM.snippets.contains { $0.id == snippet.id })
        #expect(try await Self.auditPress("Delete", in: snipHost))
        #expect(try await Self.auditPress("Confirm Delete", in: snipHost))
        try await Self.auditPump(0.15)
        let afterConfirm = await snippetsVM.service?.loadSnippets(groupID: nil, query: "") ?? []
        #expect(!afterConfirm.contains { $0.id == snippet.id })

        // 2. Notes: the footer Delete button also needs confirmation.
        let notesVM = NotesViewModel()
        let note = NoteEntryDTO(title: "Audit Note", markdownBody: "# Audit Note\n\nkeep")
        notesVM.notes = [note]
        notesVM.selectedNoteID = note.id
        let (noteWin, noteHost) = Self.auditMountOffscreen(
            NotesWindowView(viewModel: notesVM, tokens: tokens, language: "en"),
            size: SecondaryPanelGeometry.notesSize
        )
        defer { noteWin.orderOut(nil) }
        try await Self.auditPump(0.25)
        #expect(try await Self.auditPress("Delete", in: noteHost))
        #expect(notesVM.notes.contains { $0.id == note.id })
        #expect(try await Self.auditPress("Confirm Delete", in: noteHost))
        #expect(!notesVM.notes.contains { $0.id == note.id })

        // 3. Clipboard: ⌘E on an image row must not open the text editor (text rows still can).
        let clipVM = ClipboardViewModel(settingsStore: env.settingsStore, service: nil)
        let imageRow = ClipboardEntryDTO(kind: .image, text: "")
        let textRow = ClipboardEntryDTO(kind: .text, text: "editable audit text")
        clipVM.items = [imageRow, textRow]
        clipVM.viewMode = .dynamicList
        clipVM.focusedItemID = imageRow.id
        let clipController = ClipboardWindowController(viewModel: clipVM, themeManager: env.themeManager, hotkeyManager: env.hotkeyManager)
        defer { clipController.hideAll() }
        clipController.show()
        try await Self.auditPump(0.2)
        clipVM.items = [imageRow, textRow]
        clipVM.focusedItemID = imageRow.id
        NSApp.sendEvent(try #require(Self.auditKey(14, chars: "e", modifiers: .command, window: NSApp.keyWindow)))
        try await Self.auditPump(0.1)
        #expect(clipVM.editingItem == nil)
        clipVM.focusedItemID = textRow.id
        NSApp.sendEvent(try #require(Self.auditKey(14, chars: "e", modifiers: .command, window: NSApp.keyWindow)))
        try await Self.auditPump(0.1)
        #expect(clipVM.editingItem?.id == textRow.id)
    }
}
