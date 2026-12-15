import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import OribarAppRuntime
@testable import OribarCapture
@testable import OribarClipboard
@testable import OribarCore
@testable import OribarExtensions
@testable import OribarSearch
@testable import OribarUI

// Black-box regressions for Batch 3 (remaining 6 P2 items: BUG-O24 … BUG-O29).
// Uses ONLY APIs that already exist on the pre-fix baseline commit so `verify_replay_swift_test.sh` compiles there and catches Red.
extension OribarAppIntegrationTests {
    private struct P2AuditEnv {
        let rootDir: URL
        let settingsStore: SettingsStore
        let themeManager: ThemeManager
        let hotkeyManager: GlobalHotkeyManager

        @MainActor
        static func make() throws -> P2AuditEnv {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-p2-audit-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let store = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: root)
            return P2AuditEnv(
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

    private struct P2TranslateFailure: LocalizedError {
        var errorDescription: String? { "synthetic translate boom" }
    }

    @MainActor
    private static func p2Pump(_ seconds: TimeInterval = 0.08) async throws {
        let steps = max(1, Int((seconds / 0.02).rounded()))
        for _ in 0..<steps {
            await Task.yield()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @MainActor
    private static func p2EnableAccessibilityTree() -> () -> Void {
        let selector = NSSelectorFromString("accessibilitySetEnhancedUserInterfaceAttribute:")
        NSApplication.shared.perform(selector, with: NSNumber(value: true))
        return { NSApplication.shared.perform(selector, with: NSNumber(value: false)) }
    }

    @MainActor
    private static func p2AXChildren(_ element: AnyObject) -> [AnyObject] {
        ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }

    @MainActor
    private static func p2FindAX(
        in root: AnyObject,
        label: String? = nil,
        role: NSAccessibility.Role? = .button,
        containsText: String? = nil,
        depth: Int = 0
    ) -> AnyObject? {
        guard depth < 80 else { return nil }
        let elementLabel = (root.accessibilityLabel?() ?? nil) ?? ""
        let elementTitle = (root.accessibilityTitle?() ?? nil) ?? ""
        let valueSelector = NSSelectorFromString("accessibilityValue")
        let elementValue: String = {
            guard let obj = root as? NSObject, obj.responds(to: valueSelector),
                  let raw = obj.perform(valueSelector)?.takeUnretainedValue() as? String else { return "" }
            return raw
        }()
        let roleMatches = (role == nil || root.accessibilityRole?() == role)
        if roleMatches {
            if let label, elementLabel == label || elementTitle == label || elementValue == label {
                return root
            }
            if let containsText,
               elementLabel.contains(containsText) || elementTitle.contains(containsText) || elementValue.contains(containsText) {
                return root
            }
        }
        for child in p2AXChildren(root) {
            if let hit = p2FindAX(in: child, label: label, role: role, containsText: containsText, depth: depth + 1) {
                return hit
            }
        }
        return nil
    }

    @MainActor
    @discardableResult
    private static func p2Press(_ label: String, in root: AnyObject) async throws -> Bool {
        guard let button = p2FindAX(in: root, label: label, role: .button) else { return false }
        let pressed = button.accessibilityPerformPress?() ?? false
        try await p2Pump(0.12)
        return pressed
    }

    @MainActor
    private static func p2MountKeyPanel<V: View>(_ view: V, size: CGSize) -> (OribarFloatingPanel, NSHostingView<V>) {
        let panel = OribarFloatingPanel(
            contentRect: CGRect(x: 140, y: 140, width: size.width, height: size.height),
            level: .normal
        )
        panel.alphaValue = 0.001
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        panel.displayIfNeeded()
        return (panel, host)
    }

    @MainActor
    private static func p2FirstEditableTextField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let tf = view as? NSTextField, tf.isEditable, tf.isEnabled { return tf }
        for sub in view.subviews {
            if let hit = p2FirstEditableTextField(in: sub) { return hit }
        }
        return nil
    }

    private static func p2MakeSolidCGImage(width: Int, height: Int) -> CGImage? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    // MARK: - BUG-O24: Settings > Clipboard Ignored Apps can be added/removed and removals stick

    @Test @MainActor
    func ignoredAppsCanBeAddedAndRemoved() async throws {
        let env = try P2AuditEnv.make()
        defer { env.cleanup() }
        let restoreAX = Self.p2EnableAccessibilityTree()
        defer { restoreAX() }

        let targetDefault = "com.1password.1password"
        #expect(env.settingsStore.snapshot.clipboardIgnoredBundleIDs.contains(targetDefault))

        let (panel, host) = Self.p2MountKeyPanel(
            SettingsRootView(settingsStore: env.settingsStore, themeManager: env.themeManager, initialTab: .clipboard),
            size: SecondaryPanelGeometry.settingsSize
        )
        defer { panel.orderOut(nil) }
        try await Self.p2Pump(0.3)

        // 1. Removing a built-in default ignored bundle ID updates settings AND ClipboardConfiguration.
        #expect(try await Self.p2Press("Remove Ignored App \(targetDefault)", in: host))
        try await Self.p2Pump(0.15)
        #expect(!env.settingsStore.snapshot.clipboardIgnoredBundleIDs.contains(targetDefault))
        let updatedConfig = ClipboardConfiguration(snapshot: env.settingsStore.snapshot)
        #expect(!updatedConfig.ignoredBundleIDs.contains(targetDefault))

        // 2. Choose App… control exists and typing a custom bundle ID + clicking Add appends once (deduplicated).
        #expect(Self.p2FindAX(in: host, label: "Choose App…", role: .button) != nil)
        let bundleField = try #require(Self.p2FirstEditableTextField(in: host))
        panel.makeFirstResponder(bundleField)
        try await Self.p2Pump(0.08)
        let editor = try #require((panel.firstResponder as? NSTextView) ?? (bundleField.currentEditor() as? NSTextView))
        editor.insertText("com.audit.secretapp", replacementRange: editor.selectedRange())
        try await Self.p2Pump(0.1)
        #expect(try await Self.p2Press("Add", in: host))
        try await Self.p2Pump(0.15)
        #expect(env.settingsStore.snapshot.clipboardIgnoredBundleIDs.contains("com.audit.secretapp"))

        let countAfterFirstAdd = env.settingsStore.snapshot.clipboardIgnoredBundleIDs.count
        panel.makeFirstResponder(bundleField)
        try await Self.p2Pump(0.08)
        let editorAgain = try #require((panel.firstResponder as? NSTextView) ?? (bundleField.currentEditor() as? NSTextView))
        editorAgain.insertText("COM.AUDIT.SECRETAPP", replacementRange: editorAgain.selectedRange())
        try await Self.p2Pump(0.1)
        #expect(try await Self.p2Press("Add", in: host))
        try await Self.p2Pump(0.1)
        #expect(env.settingsStore.snapshot.clipboardIgnoredBundleIDs.count == countAfterFirstAdd)
    }

    // MARK: - BUG-O25: Activity heatmap renders zero synthetic bars for a new user with no usage stats

    @Test @MainActor
    func heatmapIsEmptyForNewUser() async throws {
        let env = try P2AuditEnv.make()
        defer { env.cleanup() }
        let restoreAX = Self.p2EnableAccessibilityTree()
        defer { restoreAX() }

        let emptyPNG = env.rootDir.appendingPathComponent("heatmap-empty.png")
        let zeroStatsPNG = env.rootDir.appendingPathComponent("heatmap-zeros.png")
        let allZeroStats = (0..<168).map { DailyUsageStat(date: "2026-01-\($0)", counts: [:]) }

        _ = try SelfTestImageRenderer.renderSwiftUIView(
            SettingsRootView(
                settingsStore: env.settingsStore,
                themeManager: env.themeManager,
                initialTab: .about,
                usageStats: [],
                usageMilestone: 0
            ),
            pointSize: SecondaryPanelGeometry.settingsSize,
            scale: 1.0,
            to: emptyPNG
        )
        _ = try SelfTestImageRenderer.renderSwiftUIView(
            SettingsRootView(
                settingsStore: env.settingsStore,
                themeManager: env.themeManager,
                initialTab: .about,
                usageStats: allZeroStats,
                usageMilestone: 0
            ),
            pointSize: SecondaryPanelGeometry.settingsSize,
            scale: 1.0,
            to: zeroStatsPNG
        )

        #expect(try Data(contentsOf: emptyPNG) == Data(contentsOf: zeroStatsPNG))

        // Accessibility tree shows an explicit empty-state label when usageStats is empty,
        // and hides it once real activity is present.
        let (emptyPanel, emptyHost) = Self.p2MountKeyPanel(
            SettingsRootView(
                settingsStore: env.settingsStore,
                themeManager: env.themeManager,
                initialTab: .about,
                usageStats: [],
                usageMilestone: 0
            ),
            size: SecondaryPanelGeometry.settingsSize
        )
        defer { emptyPanel.orderOut(nil) }
        try await Self.p2Pump(0.25)
        #expect(Self.p2FindAX(in: emptyHost, role: nil, containsText: "No activity recorded yet") != nil)

        let activeStats = [DailyUsageStat(date: "2026-12-15", counts: [.launcher: 4])]
        let (activePanel, activeHost) = Self.p2MountKeyPanel(
            SettingsRootView(
                settingsStore: env.settingsStore,
                themeManager: env.themeManager,
                initialTab: .about,
                usageStats: activeStats,
                usageMilestone: 4
            ),
            size: SecondaryPanelGeometry.settingsSize
        )
        defer { activePanel.orderOut(nil) }
        try await Self.p2Pump(0.25)
        #expect(Self.p2FindAX(in: activeHost, role: nil, containsText: "No activity recorded yet") == nil)
    }

    // MARK: - BUG-O26: Repeatedly clicking New Note reuses the existing untouched blank note

    @Test @MainActor
    func notesCreateNewDeduplicatesBlankNotes() async throws {
        let vm = NotesViewModel()
        for _ in 0..<10 {
            vm.createNewNote()
        }
        #expect(vm.notes.count == 1)
        let firstID = try #require(vm.selectedNoteID)

        // Once the note has real user content, creating a new note adds a second note,
        // and repeated clicks again reuse that second blank note.
        vm.updateBody("# Real Note\n\nNon-empty body")
        vm.createNewNote()
        #expect(vm.notes.count == 2)
        let secondID = try #require(vm.selectedNoteID)
        #expect(secondID != firstID)

        for _ in 0..<5 {
            vm.createNewNote()
        }
        #expect(vm.notes.count == 2)
        #expect(vm.selectedNoteID == secondID)
    }

    // MARK: - BUG-O27: OCR & Screenshot Translate errors are surfaced distinctly from "No recognizable text"

    @Test @MainActor
    func ocrErrorIsDistinctFromNoText() async throws {
        let env = try P2AuditEnv.make()
        let container = env.makeContainer()
        defer {
            container.captureAdapter.dismissCapturePanels()
            env.cleanup(container: container)
        }

        let tinyFailImage = try #require(Self.p2MakeSolidCGImage(width: 20, height: 20))
        let adapter = container.captureAdapter
        adapter.skipSystemPasteboardForTesting = true
        adapter.lastOverlayCanvasSize = CGSize(width: 20, height: 20)
        container.uiCoordinator.captureViewModel.originalImage = NSImage(cgImage: tinyFailImage, size: CGSize(width: 20, height: 20))

        // 1. OCR failing with Vision Code=13 (2x2 image too small) must report the real error,
        //    never "No recognizable text found in selection.".
        adapter.confirmCapture(rect: CGRect(x: 2, y: 2, width: 2, height: 2), annotations: [], action: "ocr")
        for _ in 0..<100 {
            if !container.uiCoordinator.captureViewModel.isOCRLoading { break }
            try await Self.p2Pump(0.03)
        }
        let ocrText = container.uiCoordinator.captureViewModel.ocrRecognizedText
        #expect(!ocrText.isEmpty)
        #expect(ocrText != "No recognizable text found in selection.")
        #expect(ocrText != "选区内未识别到有效文字。")
        #expect(ocrText.lowercased().contains("failed") || ocrText.contains("失败"))

        // 2. Screenshot Translate throwing must also report failure instead of "No recognizable text".
        let failingModule = OribarCaptureModule(
            settingsStore: env.settingsStore,
            translator: { _ in throw P2TranslateFailure() }
        )
        let failingVM = CaptureSessionViewModel()
        let failingPin = PinImageWindowController()
        let failingAdapter = CaptureAdapter(
            captureModule: failingModule,
            pinManager: failingModule.makePinManager(),
            clotheslineManager: failingModule.makeClotheslineManager(),
            dragShelfManager: failingModule.makeDragShelfManager(),
            captureViewModel: failingVM,
            themeManager: env.themeManager,
            pinImageController: failingPin,
            screenCaptureDirectory: env.rootDir
        )
        defer { failingAdapter.dismissCapturePanels() }
        failingAdapter.skipSystemPasteboardForTesting = true
        failingAdapter.lastOverlayCanvasSize = CGSize(width: 20, height: 20)
        failingVM.originalImage = NSImage(cgImage: tinyFailImage, size: CGSize(width: 20, height: 20))
        failingAdapter.confirmCapture(rect: CGRect(x: 2, y: 2, width: 2, height: 2), annotations: [], action: "screenshotTranslate")
        for _ in 0..<100 {
            if !failingVM.isOCRLoading { break }
            try await Self.p2Pump(0.03)
        }
        let translateText = failingVM.ocrRecognizedText
        #expect(!translateText.isEmpty)
        #expect(translateText != "No recognizable text found in selection.")
        #expect(translateText != "选区内未识别到有效文字。")
        #expect(translateText.lowercased().contains("failed") || translateText.contains("失败"))
    }

    // MARK: - BUG-O28: FileNavigationProvider builds previews only for the top sorted maxResults rows

    @Test
    func fileNavigationBuildsPreviewOnlyForTopResults() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-filenav-top-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        for i in 1...5 {
            let fileURL = dir.appendingPathComponent(String(format: "aaa_%02d.txt", i))
            try Data("hello \(i)".utf8).write(to: fileURL)
        }
        // Zero-byte .tar files fall back to spawning `/usr/bin/tar` whenever `buildPreview` is called
        // before slicing to `maxResults`. Keeping them outside the top 5 makes eager preview building slow.
        for i in 1...80 {
            let tarURL = dir.appendingPathComponent(String(format: "zzz_%03d.tar", i))
            try Data().write(to: tarURL)
        }

        let nav = FileNavigationProvider(homeDirectory: dir.path)
        let started = Date()
        let items = nav.listDirectory(directoryPath: dir.path, maxResults: 5)
        let elapsed = Date().timeIntervalSince(started)

        #expect(items.count == 5)
        for item in items {
            #expect(item.title.hasPrefix("aaa_"))
            if case let .text(_, body, _) = item.preview {
                #expect(body.contains("hello"))
            } else {
                Issue.record("Expected text preview for \(item.title)")
            }
        }
        #expect(elapsed < 0.15, "listDirectory built off-slice previews (elapsed=\(elapsed)s)")
    }

    // MARK: - BUG-O29: URL routing respects pinned Launcher and hide() resets Launcher pin state

    @Test @MainActor
    func launcherPinRespectedByRoutingAndResetOnHide() async throws {
        let env = try P2AuditEnv.make()
        let container = env.makeContainer()
        let coordinator = container.uiCoordinator
        defer {
            coordinator.launcherController.hide()
            coordinator.translateController.hide()
            env.cleanup(container: container)
        }

        // 1. Pinned Launcher stays visible when another panel route opens; hide() resets isPinned.
        coordinator.launcherController.show()
        coordinator.launcherViewModel.isPinned = true
        try await Self.p2Pump(0.1)
        #expect(coordinator.launcherController.isVisible == true)

        coordinator.urlRouter.handle(try #require(URL(string: "oribar://translate")))
        try await Self.p2Pump(0.15)
        #expect(coordinator.launcherController.isVisible == true)
        #expect(coordinator.translateController.isVisible == true)

        coordinator.launcherController.hide()
        coordinator.translateController.hide()
        #expect(coordinator.launcherController.isVisible == false)
        #expect(coordinator.launcherViewModel.isPinned == false)

        // 2. Unpinned Launcher still hides automatically when routing elsewhere.
        coordinator.launcherController.show()
        #expect(coordinator.launcherViewModel.isPinned == false)
        try await Self.p2Pump(0.1)
        coordinator.urlRouter.handle(try #require(URL(string: "oribar://translate")))
        try await Self.p2Pump(0.15)
        #expect(coordinator.launcherController.isVisible == false)
        #expect(coordinator.translateController.isVisible == true)
    }
}
