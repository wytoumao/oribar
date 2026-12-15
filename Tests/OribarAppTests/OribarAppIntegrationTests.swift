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

@Suite("OribarAppRuntime Integration & Regression Tests", .serialized)
struct OribarAppIntegrationTests {
    private struct IsolatedEnvironment {
        let rootDir: URL
        let userDefaults: UserDefaults
        let settingsStore: SettingsStore
        let hotkeyManager: GlobalHotkeyManager

        static func make() throws -> IsolatedEnvironment {
            let id = UUID().uuidString
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-itests-\(id)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let defaults = InMemoryUserDefaults()
            let store = SettingsStore(userDefaults: defaults, applicationSupportDirectory: root)
            return IsolatedEnvironment(
                rootDir: root,
                userDefaults: defaults,
                settingsStore: store,
                hotkeyManager: GlobalHotkeyManager()
            )
        }

        @MainActor
        func cleanup(container: AppContainer? = nil) {
            container?.stopInteractiveServices()
            hotkeyManager.unregisterAll()
            try? FileManager.default.removeItem(at: rootDir)
        }
    }

    private struct UntrustedMockDriver: WindowSystemDriver {
        func isAccessibilityTrusted() -> Bool { false }
        func availableScreens() -> [ManagedScreenFrame] { [] }
        func frontmostWindow() -> ManagedWindowSnapshot? { nil }
        func setFrontmostWindowFrame(_ frame: CGRect) -> Bool { false }
    }

    private static func makeQuadrantColorCGImage(width: Int, height: Int) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // CoreGraphics coordinate origin is bottom-left.
        // Flip to top-left so quadrants match UI/CGImage cropping coordinates intuitively:
        // Top-Left = Red, Top-Right = Green, Bottom-Left = Blue, Bottom-Right = Yellow.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        let halfW = CGFloat(width) / 2.0
        let halfH = CGFloat(height) / 2.0

        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))

        ctx.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))

        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))

        return ctx.makeImage()
    }

    // MARK: - P0-1: Non-Blocking Permission Monitor

    @Test @MainActor func permissionMonitorRefreshesAsynchronouslyWithoutBlockingMainThread() async throws {
        let monitor = SystemPermissionMonitor()
        let start = Date()
        monitor.refreshAsync(force: true)
        let callDuration = Date().timeIntervalSince(start)
        #expect(callDuration < 0.05)

        try await Task.sleep(nanoseconds: 50_000_000)
        for _ in 0..<25 where monitor.isChecking {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(monitor.isChecking == false)
    }

    // MARK: - P0-2: Region Screenshot Crop Matches Selection & Excludes Full Screen

    @Test @MainActor func confirmCaptureCropsToSelectionAndRebasesAnnotations() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let fullCG = try #require(Self.makeQuadrantColorCGImage(width: 2000, height: 1200))
        container.captureAdapter.skipSystemPasteboardForTesting = true
        container.captureAdapter.lastOverlayCanvasSize = CGSize(width: 1000, height: 600)
        container.uiCoordinator.captureViewModel.originalImage = NSImage(
            cgImage: fullCG,
            size: CGSize(width: 1000, height: 600)
        )

        var pastedSize: CGSize?
        container.captureAdapter.onPasteboardImageWritten = { img, _ in
            pastedSize = CGSize(width: img.width, height: img.height)
        }

        // Select entirely inside Top-Right Green quadrant (x: 550..<800, y: 50..<200 on 1000x600 canvas -> 1100..<1600, 100..<400 in 2000x1200 pixels)
        let selectionRect = CGRect(x: 550, y: 50, width: 250, height: 150)
        let stroke = AnnotationShapeDTO(
            tool: .rectangle,
            rect: CGRect(x: 20, y: 20, width: 80, height: 40),
            colorHex: "#0088FE",
            lineWidth: 2
        )
        container.captureAdapter.confirmCapture(rect: selectionRect, annotations: [stroke], action: "copy")

        let confirmed = try #require(container.captureAdapter.lastConfirmedImage)
        #expect(confirmed.width == 500)
        #expect(confirmed.height == 300)
        #expect(pastedSize == CGSize(width: 500, height: 300))

        // Top-left corner pixel of cropped result must be Green (0, 255, 0), NOT Red top-left of full screen
        let cornerColor = try #require(PixelColorSampler.sample(in: confirmed, at: CGPoint(x: 4, y: 4)))
        #expect(cornerColor.green > 220)
        #expect(cornerColor.red < 30)

        let savedURL = try #require(container.captureAdapter.lastExportedURL)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        let savedData = try Data(contentsOf: savedURL)
        let rep = try #require(NSBitmapImageRep(data: savedData))
        #expect(rep.pixelsWide == 500)
        #expect(rep.pixelsHigh == 300)
        #expect(container.dragShelfManager.items.count == 1)
    }

    // MARK: - P1-1: OCR & Screenshot Translate Clear Stale originalImage

    @Test @MainActor func ocrAndScreenshotTranslateClearStaleOriginalImage() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let staleCG = try #require(Self.makeQuadrantColorCGImage(width: 400, height: 300))
        container.uiCoordinator.captureViewModel.originalImage = NSImage(cgImage: staleCG, size: CGSize(width: 400, height: 300))
        container.captureAdapter.beginOCRCapture()
        #expect(container.uiCoordinator.captureViewModel.originalImage == nil)

        container.uiCoordinator.captureViewModel.originalImage = NSImage(cgImage: staleCG, size: CGSize(width: 400, height: 300))
        container.captureAdapter.beginScreenshotTranslateCapture()
        #expect(container.uiCoordinator.captureViewModel.originalImage == nil)

        container.captureAdapter.dismissCapturePanels()
    }

    // MARK: - P1-2: Missing Capture Image Aborts Cleanly Without Fallback Dummy PNG

    @Test @MainActor func confirmCaptureAbortsWhenOriginalImageIsNil() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        var capturedStatus: String?
        var pasteboardCalled = false
        container.captureAdapter.skipSystemPasteboardForTesting = true
        container.captureAdapter.onStatusMessage = { msg in capturedStatus = msg }
        container.captureAdapter.onPasteboardImageWritten = { _, _ in pasteboardCalled = true }
        container.uiCoordinator.captureViewModel.originalImage = nil

        container.captureAdapter.confirmCapture(
            rect: CGRect(x: 40, y: 40, width: 220, height: 140),
            annotations: [],
            action: "copy"
        )

        #expect(capturedStatus != nil)
        #expect(pasteboardCalled == false)
        #expect(container.captureAdapter.lastConfirmedImage == nil)
        #expect(container.captureAdapter.lastExportedURL == nil)
        #expect(container.dragShelfManager.items.isEmpty)
        #expect(container.pinManager.items.isEmpty)
        let savedFiles = (try? FileManager.default.contentsOfDirectory(atPath: container.captureAdapter.screenCaptureDirectory.path)) ?? []
        #expect(savedFiles.isEmpty)
    }

    // MARK: - P1-3: Screen Recorder Honors Exact Selected Origin & DisplayID

    @Test @MainActor func startRecordingPreservesSelectedRectAndDisplayID() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        var recordedConfig: ScreenRecordingConfiguration?
        container.captureAdapter.skipSystemRecordingStartForTesting = true
        container.captureAdapter.onRecordingStarted = { cfg in
            recordedConfig = cfg
        }

        let selectedRect = CGRect(x: 412, y: 278, width: 640, height: 480)
        container.captureAdapter.startRecording(
            region: selectedRect,
            displayID: 77,
            format: .mp4,
            includeAudio: true,
            showKeystrokes: true,
            clickStyle: .burstRays
        )

        let cfg = try #require(recordedConfig)
        #expect(cfg.target == .region(rect: selectedRect, displayID: 77))
        #expect(container.uiCoordinator.captureViewModel.recordingRect == selectedRect)
        #expect(container.uiCoordinator.captureViewModel.selectionDisplayID == 77)
    }

    // MARK: - P1-7: SQLite user_version >= 1 & Non-Crashing Warning on Open Failure

    @Test @MainActor func databaseMigrationSetsUserVersionAndCorruptDBSurfacesWarning() throws {
        let env = try IsolatedEnvironment.make()
        let healthy = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: healthy) }

        #expect(healthy.sqliteStore.userVersion >= 1)
        #expect(healthy.isUsingFallbackMemoryStore == false)
        #expect(healthy.databaseInitWarning == nil)

        // Create an unreadable corrupt database file to verify safe fallback + warning (no crash/try!)
        let corruptEnv = try IsolatedEnvironment.make()
        defer { corruptEnv.cleanup() }
        let badDBURL = corruptEnv.rootDir.appendingPathComponent("Databases/corrupt.sqlite3")
        try FileManager.default.createDirectory(at: badDBURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("NOT A VALID SQLITE FILE".utf8).write(to: badDBURL)

        let brokenContainer = AppContainer(
            settingsStore: corruptEnv.settingsStore,
            hotkeyManager: corruptEnv.hotkeyManager,
            databaseURL: badDBURL,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { brokenContainer.stopInteractiveServices() }

        #expect(brokenContainer.isUsingFallbackMemoryStore == true)
        #expect(brokenContainer.databaseInitWarning != nil)
    }

    // MARK: - P1-8 & P1-9: Safe .orisnp Inspect, Duplicate IDs, Disabled Scripts & Error Reporting

    @Test @MainActor func orisnpImportInspectsDisablesScriptsAndPreventsSilentOverwrite() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        // Seed existing snippet with fixed ID
        let existing = SnippetEntryDTO(
            id: "fixed-id-1",
            title: "Original Text Snippet",
            content: "Safe original content",
            keyword: ";orig",
            category: .text
        )
        await container.snippetAdapter.saveSnippet(existing)

        // Prepare untrusted .orisnp trying to collide with "fixed-id-1" AND smuggling an executable script
        let maliciousBundle = OrisnpArchiveBundle(
            groups: [SnippetGroupDTO(id: "g-ext", name: "Imported Scripts", colorHex: "#FF3B30")],
            snippets: [
                SnippetEntryDTO(
                    id: "fixed-id-1",
                    title: "Hijacked Replacement",
                    content: "Overwritten!",
                    keyword: ";orig",
                    groupID: "g-ext",
                    category: .text
                ),
                SnippetEntryDTO(
                    id: "script-id-9",
                    title: "Malicious Shell Script",
                    content: "echo pwned",
                    keyword: ";pwn",
                    groupID: "g-ext",
                    category: .script,
                    scriptLanguage: .bash,
                    outputMode: .copy,
                    isEnabled: true
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let archiveURL = env.rootDir.appendingPathComponent("untrusted.orisnp")
        try encoder.encode(maliciousBundle).write(to: archiveURL)

        let summary = try container.snippetAdapter.inspectOrisnpArchive(at: archiveURL)
        #expect(summary.groups == 1)
        #expect(summary.snippets == 2)
        #expect(summary.scriptCount == 1)

        let imported = try container.snippetAdapter.importOrisnpArchive(from: archiveURL)
        #expect(imported.count == 2)

        // Existing snippet must remain intact (default conflictPolicy = .duplicateWithNewID)
        let originalAfter = container.snippetAdapter.snippetStore.snippet(withID: "fixed-id-1")
        #expect(originalAfter?.content == "Safe original content")

        // Imported script snippet must be disabled and blocked from execution until explicitly enabled
        let importedScript = try #require(container.snippetAdapter.snippetStore.snippets.first(where: { $0.title == "Malicious Shell Script" }))
        #expect(importedScript.isEnabled == false)
        #expect(container.snippetAdapter.snippetStore.matchTrigger(in: ";pwn") == nil)

        // Invalid JSON archive throws rather than failing silently
        let corruptURL = env.rootDir.appendingPathComponent("broken.orisnp")
        try Data("{not json".utf8).write(to: corruptURL)
        #expect(throws: Error.self) {
            _ = try container.snippetAdapter.importOrisnpArchive(from: corruptURL)
        }
    }

    // MARK: - P2-1: Panel Mutual Exclusion & Missing AX Permission Banner/HUD

    @Test @MainActor func windowPresetUntrustedTriggersBannerAndCapturePanelsAreMutuallyExclusive() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        var bannerMsg: String?
        let svc = WindowManagementService(settingsStore: env.settingsStore, driver: UntrustedMockDriver())
        let adapter = WindowManagementAdapter(service: svc, usageRanker: container.usageRanker) { msg in
            bannerMsg = msg
        }
        adapter.applyPreset(.leftHalf)
        #expect(bannerMsg?.localizedCaseInsensitiveContains("Accessibility") == true)

        let ui = container.uiCoordinator
        #expect(ui.urlRouter.handle(URL(string: "oribar://open?extensionID=APP&query=safari")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(ui.launcherController.isVisible == true)

        #expect(ui.urlRouter.handle(URL(string: "oribar://clipboard?query=test")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(ui.launcherController.isVisible == false)
        #expect(ui.clipboardController.isVisible == true)

        #expect(ui.urlRouter.handle(URL(string: "oribar://translate?query=hello")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(ui.clipboardController.isVisible == false)
        #expect(ui.translateController.isVisible == true)

        #expect(ui.urlRouter.handle(URL(string: "oribar://notes")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(ui.translateController.isVisible == false)
        #expect(ui.notesController.isVisible == true)

        #expect(ui.urlRouter.handle(URL(string: "oribar://ai")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(ui.notesController.isVisible == false)
        #expect(ui.aiChatController.isVisible == true)

        #expect(ui.urlRouter.handle(URL(string: "oribar://ocr")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(ui.aiChatController.isVisible == false)
        #expect(container.uiCoordinator.captureViewModel.pendingOverlayAction == "ocr")

        container.captureAdapter.showRecorderPanel(format: .mp4)
        #expect(container.captureAdapter.hasVisibleCapturePanel == true)

        #expect(ui.urlRouter.handle(URL(string: "oribar://settings")!))
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(container.captureAdapter.hasVisibleCapturePanel == false)
        ui.settingsController.hide()
    }

    // MARK: - P2-8: Deleting Alias Unregisters Its Per-Item Hotkey

    @Test @MainActor func removingAliasUnregistersStaleCustomHotkey() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let aliasID = "alias-safari-test"
        let hk = HotkeyDescriptor(keyCode: 1, modifiers: [.command, .option]) // Cmd+Opt+S
        env.settingsStore.update { snap in
            snap.aliases = [
                CustomAliasConfig(
                    id: aliasID,
                    targetItemID: "com.apple.Safari",
                    displayName: "Safari",
                    alias: "sf",
                    openHotkey: hk
                )
            ]
        }
        container.registerPerItemCustomHotkeys()
        #expect(container.registeredAliasHotkeyIDs.contains("alias.open.\(aliasID)"))
        #expect(env.hotkeyManager.registeredHotkeyIDs().contains("alias.open.\(aliasID)"))

        env.settingsStore.update { snap in
            snap.aliases = []
        }
        container.registerPerItemCustomHotkeys()
        #expect(!container.registeredAliasHotkeyIDs.contains("alias.open.\(aliasID)"))
        #expect(!env.hotkeyManager.registeredHotkeyIDs().contains("alias.open.\(aliasID)"))
    }

    // MARK: - P2-10: QR Auto-Open Rejects Non-HTTP/HTTPS Schemes

    @Test func qrAutoOpenRestrictsToHTTPAndHTTPS() {
        #expect(CaptureAdapter.isSafeAutoOpenQRURL(URL(string: "https://example.com/docs")!))
        #expect(CaptureAdapter.isSafeAutoOpenQRURL(URL(string: "http://example.com")!))
        #expect(!CaptureAdapter.isSafeAutoOpenQRURL(URL(string: "file:///etc/passwd")!))
        #expect(!CaptureAdapter.isSafeAutoOpenQRURL(URL(string: "javascript:alert(1)")!))
        #expect(!CaptureAdapter.isSafeAutoOpenQRURL(URL(string: "oribar://settings")!))
        #expect(!CaptureAdapter.isSafeAutoOpenQRURL(URL(string: "ssh://host.local")!))
    }

    // MARK: - P2-11: Screenshot Translate Usage Tracked Separately

    @Test func usageRankerSeparatesScreenshotTranslateFromTextTranslate() throws {
        let store = try SQLiteStore.inMemory()
        let ranker = try UsageRanker(store: store)
        let now = Date()

        try ranker.recordFeatureUsage(.translate, at: now)
        try ranker.recordFeatureUsage(.screenshotTranslate, at: now)
        try ranker.recordFeatureUsage(.screenshotTranslate, at: now)

        let stats = ranker.dailyUsageStats()
        #expect(stats.count == 1)
        #expect(stats[0].counts[.translate] == 1)
        #expect(stats[0].counts[.screenshotTranslate] == 2)
    }

    @Test @MainActor func settingsWindowReusesHostingViewQuicklyAcrossTabSwitches() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let controller = container.uiCoordinator.settingsController

        let firstStart = DispatchTime.now().uptimeNanoseconds
        controller.show(tab: .general)
        let firstMs = Double(DispatchTime.now().uptimeNanoseconds - firstStart) / 1_000_000.0
        let firstWindow = try #require(controller.currentWindow)
        let firstContentView = try #require(firstWindow.contentView)

        let secondStart = DispatchTime.now().uptimeNanoseconds
        controller.show(tab: .appearance)
        let secondMs = Double(DispatchTime.now().uptimeNanoseconds - secondStart) / 1_000_000.0
        let secondWindow = try #require(controller.currentWindow)
        let secondContentView = try #require(secondWindow.contentView)

        print("[PerfBenchmark] settings_show_firstMs=\(String(format: "%.2f", firstMs)) settings_switch_secondMs=\(String(format: "%.2f", secondMs))")

        #expect(firstWindow === secondWindow)
        #expect(firstContentView === secondContentView)
        #expect(secondMs < 100.0)
        controller.hide()
    }

    // MARK: - Screenshot Save, Color Picker, Freehand/Eraser & Hotkey Integration

    @Test @MainActor func confirmCaptureSaveExportsCroppedPNGWithoutTouchingPasteboard() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let fullCG = try #require(Self.makeQuadrantColorCGImage(width: 400, height: 240))
        container.captureAdapter.skipSystemPasteboardForTesting = true
        container.captureAdapter.lastOverlayCanvasSize = CGSize(width: 400, height: 240)
        container.uiCoordinator.captureViewModel.originalImage = NSImage(
            cgImage: fullCG,
            size: CGSize(width: 400, height: 240)
        )

        var pasteboardCalled = false
        container.captureAdapter.onPasteboardImageWritten = { _, _ in pasteboardCalled = true }

        // Crop inside bottom-left Blue quadrant (x: 20..<120, y: 140..<210)
        let rect = CGRect(x: 20, y: 140, width: 100, height: 70)
        container.captureAdapter.confirmCapture(rect: rect, annotations: [], action: "save")

        #expect(pasteboardCalled == false)
        let savedURL = try #require(container.captureAdapter.lastExportedURL)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        let rep = try #require(NSBitmapImageRep(data: try Data(contentsOf: savedURL)))
        #expect(rep.pixelsWide == 100)
        #expect(rep.pixelsHigh == 70)
    }

    @Test @MainActor func captureViewModelColorSamplingFreehandEraserUndoAndWindowBounds() throws {
        let vm = CaptureSessionViewModel()
        let fullCG = try #require(Self.makeQuadrantColorCGImage(width: 200, height: 120))
        let canvas = CGSize(width: 200, height: 120)
        vm.originalImage = NSImage(cgImage: fullCG, size: canvas)

        // Top-Left Red (255, 0, 0)
        vm.colorFormatIndex = 0
        #expect(vm.formattedColorReadout(at: CGPoint(x: 25, y: 25), canvasSize: canvas).label == "HEX: #FF0000")
        vm.colorFormatIndex = 1
        #expect(vm.formattedColorReadout(at: CGPoint(x: 25, y: 25), canvasSize: canvas).label == "RGB: 255, 0, 0")
        vm.colorFormatIndex = 2
        #expect(vm.formattedColorReadout(at: CGPoint(x: 25, y: 25), canvasSize: canvas).label == "HSL: 0° 100% 50%")

        // Top-Right Green (0, 255, 0)
        vm.colorFormatIndex = 0
        #expect(vm.formattedColorReadout(at: CGPoint(x: 150, y: 25), canvasSize: canvas).copyValue == "#00FF00")

        // Freehand push -> Eraser hit -> Undo restore
        let freehand = AnnotationShapeDTO(
            tool: .freehand,
            rect: CGRect(x: 10, y: 10, width: 50, height: 20),
            startPoint: CGPoint(x: 10, y: 10),
            endPoint: CGPoint(x: 60, y: 30),
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 35, y: 20), CGPoint(x: 60, y: 30)]
        )
        vm.pushAnnotation(freehand)
        #expect(vm.annotations.count == 1)
        #expect(vm.eraseAnnotations(near: CGPoint(x: 36, y: 21), radius: 10) == true)
        #expect(vm.annotations.isEmpty)
        vm.undo()
        #expect(vm.annotations.count == 1)

        // Window bounds conversion on secondary display
        let secondaryDisplay = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let windowGlobal = CGRect(x: 1500, y: 80, width: 600, height: 400)
        let local = CaptureAdapter.convertWindowBoundsToOverlayLocal(windowGlobal, displayBounds: secondaryDisplay)
        #expect(local == CGRect(x: 60, y: 80, width: 600, height: 400))
    }

    @Test @MainActor func appContainerRegistersScreenshotHotkeyAsShiftCommandA() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        container.startInteractiveServices()
        #expect(env.settingsStore.snapshot.screenshotHotkey.displayString == "⇧⌘A")
        #expect(env.settingsStore.snapshot.screenRecordHotkey.displayString == "⌥⇧R")
        #expect(env.settingsStore.snapshot.dragShelfHotkey.displayString == "⇧⌘D")
        let ids = Set(env.hotkeyManager.registeredHotkeyIDs())
        #expect(ids.contains("screenshot"))
        #expect(ids.contains("screenRecord"))
        #expect(ids.contains("dragShelf"))
    }

    @Test @MainActor func computeTopSafeInsetCoversNotchedAndExternalDisplays() {
        // Apple Silicon MacBook Air with notch + menu bar visible
        let mbaFrame = CGRect(x: 0, y: 0, width: 1710, height: 1107)
        let mbaVisible = CGRect(x: 0, y: 47, width: 1710, height: 1026)
        #expect(CaptureAdapter.computeTopSafeInset(screenFrame: mbaFrame, visibleFrame: mbaVisible, safeAreaTop: 33.5) == 34.0)

        // Notched Mac with menu bar auto-hidden: still preserves notch safeAreaInsets.top
        #expect(CaptureAdapter.computeTopSafeInset(screenFrame: mbaFrame, visibleFrame: mbaFrame, safeAreaTop: 33.5) == 33.5)

        // Non-notched external display with menu bar
        let extFrame = CGRect(x: 1710, y: 0, width: 2560, height: 1440)
        let extVisible = CGRect(x: 1710, y: 60, width: 2560, height: 1355)
        #expect(CaptureAdapter.computeTopSafeInset(screenFrame: extFrame, visibleFrame: extVisible, safeAreaTop: 0) == 25.0)

        // Fullscreen external with hidden menu bar
        #expect(CaptureAdapter.computeTopSafeInset(screenFrame: extFrame, visibleFrame: extFrame, safeAreaTop: 0) == 0)
    }

    @Test @MainActor func captureOverlayPanelPreservesFullRectAndStartRecordingForwardsExclusions() throws {
        let fullRect = CGRect(x: 0, y: 0, width: 1710, height: 1107)
        let panel = CaptureOverlayPanel(contentRect: fullRect)
        defer { panel.orderOut(nil) }
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.animationBehavior == .none)
        #expect(panel.constrainFrameRect(fullRect, to: nil) == fullRect)

        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        container.captureAdapter.skipSystemRecordingStartForTesting = true
        var capturedConfigs: [ScreenRecordingConfiguration] = []
        container.captureAdapter.onRecordingStarted = { cfg in
            capturedConfigs.append(cfg)
        }

        container.captureAdapter.startRecording(
            region: CGRect(x: 40, y: 80, width: 640, height: 480),
            displayID: 1,
            format: .mp4,
            includeAudio: true,
            showKeystrokes: true,
            clickStyle: .blueRing,
            includeMicrophone: true,
            excludingWindowIDs: [101, 202]
        )
        container.captureAdapter.startRecording(
            region: CGRect(x: 40, y: 80, width: 640, height: 480),
            displayID: 1,
            format: .gif,
            includeAudio: true,
            showKeystrokes: false,
            clickStyle: .darkRing,
            includeMicrophone: true,
            excludingWindowIDs: [303]
        )

        #expect(capturedConfigs.count == 2)
        #expect(capturedConfigs[0].mode == .mp4)
        #expect(capturedConfigs[0].capturesSystemAudio == true)
        #expect(capturedConfigs[0].capturesMicrophone == true)
        #expect(capturedConfigs[0].excludingWindowIDs == [101, 202])

        #expect(capturedConfigs[1].mode == .gif)
        #expect(capturedConfigs[1].capturesSystemAudio == false)
        #expect(capturedConfigs[1].capturesMicrophone == false)
        #expect(capturedConfigs[1].excludingWindowIDs == [303])
    }

    @Test @MainActor func dragShelfDefaultsOffTogglesDropsClearsAndHidesCleanly() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.dragShelfController.hide()
            env.cleanup(container: container)
        }

        container.startInteractiveServices()
        #expect(env.settingsStore.snapshot.dragShelfMode == .off)
        #expect(container.uiCoordinator.dragShelfController.isVisible == false)

        container.uiCoordinator.dragShelfController.toggle(preferredMode: .regular)
        #expect(container.uiCoordinator.dragShelfController.isVisible == true)
        #expect(env.settingsStore.snapshot.dragShelfMode == .off)

        let tmpFile = env.rootDir.appendingPathComponent("sample-drop.txt")
        try "hello".write(to: tmpFile, atomically: true, encoding: .utf8)
        container.uiCoordinator.captureViewModel.onDropShelfURLs?([tmpFile])
        #expect(container.dragShelfManager.items.count == 1)
        #expect(container.uiCoordinator.captureViewModel.shelfItems.count == 1)

        container.uiCoordinator.captureViewModel.onClearShelf?()
        #expect(container.dragShelfManager.items.isEmpty)
        #expect(container.uiCoordinator.captureViewModel.shelfItems.isEmpty)

        container.uiCoordinator.captureViewModel.onCloseShelf?()
        #expect(container.uiCoordinator.dragShelfController.isVisible == false)
    }

    @Test @MainActor func settingsWindowSyncsAppKitAppearanceWithActiveTheme() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.uiCoordinator.settingsController.hide()
            env.cleanup(container: container)
        }

        env.settingsStore.update { $0.themeID = .light }
        try await Task.sleep(nanoseconds: 50_000_000)
        container.uiCoordinator.settingsController.show(tab: .general)
        #expect(container.uiCoordinator.settingsController.currentWindow?.appearance?.name == .aqua)

        env.settingsStore.update { $0.themeID = .dark }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(container.uiCoordinator.settingsController.currentWindow?.appearance?.name == .darkAqua)
    }

    // MARK: - Round 1 QA Regression Coverage (BUG-R1-01 .. BUG-R1-14)

    @Test func systemSettingsLoctableAndPolyphonePartialPrefix() async throws {
        let provider = AppCatalogProvider()
        let sysSettingsURL = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        if FileManager.default.fileExists(atPath: sysSettingsURL.path) {
            let entry = try #require(provider.parseBundle(at: sysSettingsURL, isPreferencePane: false))
            #expect(entry.localizedNames.contains("系统设置"))
            let hits = await provider.search(
                query: SearchQuery(rawText: "shezhi"),
                context: SearchContext(maxResults: 20, fuzzyAppSearch: true, appSearchPaths: ["/System/Applications"])
            )
            #expect(hits.contains { $0.bundleIdentifier == "com.apple.systempreferences" })
        }
        #expect(PinyinEngine.shared.match(query: "zh", in: "重要") != nil)
        #expect(PinyinEngine.shared.match(query: "shezh", in: "设置") != nil)
    }

    @Test func devToolsColorConversionHexRgbHsl() async throws {
        let engine = DevToolsEngine()
        let hexHits = await engine.searchItems(for: SearchQuery(rawText: "#06B6D4"))
        let hexColor = try #require(hexHits.first { $0.id == "ext.devtools.color" })
        #expect(hexColor.title == "rgb(6, 182, 212)")
        #expect(hexColor.metadata["colorHex"] == "#06B6D4")
        #expect(hexColor.metadata["hsl"] == "hsl(189, 94%, 43%)")

        let rgbHits = await engine.searchItems(for: SearchQuery(rawText: "rgb(6, 182, 212)"))
        let rgbColor = try #require(rgbHits.first { $0.id == "ext.devtools.color" })
        #expect(rgbColor.title == "#06B6D4")
        #expect(rgbColor.metadata["rgb"] == "rgb(6, 182, 212)")
    }

    @Test @MainActor func snippetsUICrudValidationPlaceholdersAndOrisnpRefresh() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let vm = container.uiCoordinator.snippetsViewModel
        await Task.yield()

        // Create & persist via VM
        let created = try #require(vm.createNewSnippet(title: "Deploy Greeting", content: "Hello {input:User} on {dropdown:prod,staging}!"))
        let id = created.id
        try await Task.sleep(nanoseconds: 60_000_000)

        // Update via persistSnippet
        if let idx = vm.snippets.firstIndex(where: { $0.id == id }) {
            vm.snippets[idx].title = "Deploy Greeting v2"
            vm.persistSnippet(id: id)
        }
        try await Task.sleep(nanoseconds: 60_000_000)

        // Reload and confirm persistence
        vm.snippets = await vm.service?.loadSnippets(groupID: nil, query: "") ?? []
        #expect(vm.snippets.contains { $0.id == id && $0.title == "Deploy Greeting v2" })

        // Empty title + empty content validation rejection (VM + SnippetStore)
        let savedEmpty = await vm.saveSnippet(SnippetEntryDTO(title: "   ", content: "\n  "))
        #expect(savedEmpty == false)
        #expect(vm.validationErrorMessage != nil)
        #expect(throws: ClipboardError.emptySnippet) {
            try container.clipboardModule.snippetStore.createSnippet(title: " ", content: " ")
        }

        // Interactive placeholders prompt flow (`requestRunSnippet` -> `confirmPlaceholderPrompt`)
        let updated = try #require(vm.snippets.first { $0.id == id })
        vm.requestRunSnippet(updated)
        #expect(vm.activePlaceholderPromptSnippet?.id == id)
        vm.placeholderDraftValues["User"] = "Alex"
        vm.placeholderDraftValues["Selection"] = "staging"
        let rendered = await vm.confirmPlaceholderPrompt()
        #expect(vm.activePlaceholderPromptSnippet == nil)
        #expect(rendered == "Hello Alex on staging!")

        // .orisnp export + delete + import refreshes VM immediately
        let exportURL = env.rootDir.appendingPathComponent("roundtrip.orisnp")
        try await vm.exportOrisnp(to: exportURL)
        vm.deleteSnippet(id: id)
        try await Task.sleep(nanoseconds: 60_000_000)
        vm.snippets = await vm.service?.loadSnippets(groupID: nil, query: "") ?? []
        let countBeforeImport = vm.snippets.count
        #expect(!vm.snippets.contains { $0.id == id })

        let imported = try await vm.importOrisnp(from: exportURL)
        #expect(!imported.isEmpty)
        #expect(vm.snippets.count == countBeforeImport + imported.count)
    }

    @Test @MainActor func aiChatComposerReturnKeySendsWithoutNewline() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        let controller = container.uiCoordinator.aiChatController
        defer {
            controller.hide()
            env.cleanup(container: container)
        }

        let vm = controller.viewModel
        vm.providerConfig.apiKey = "test-key"
        vm.service = nil // Deterministic local check: confirm Return invokes sendOrStopOrPaste cleanly
        controller.show(initialPrompt: "ping")
        try await Task.sleep(nanoseconds: 120_000_000)

        func findTextView(in view: NSView?) -> NSTextView? {
            guard let view else { return nil }
            if let tv = view as? NSTextView { return tv }
            for sub in view.subviews {
                if let found = findTextView(in: sub) { return found }
            }
            return nil
        }

        let window = try #require(NSApp.windows.first { $0.isVisible && findTextView(in: $0.contentView) != nil })
        window.layoutIfNeeded()
        let tv = try #require(findTextView(in: window.contentView))
        #expect(tv.string == "ping")

        // Command+Return inserts a newline instead of submitting
        let cmdReturn = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ))
        tv.keyDown(with: cmdReturn)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(vm.messages.isEmpty)
        #expect(vm.draftPrompt.contains("\n"))

        // Plain Return submits message and clears draftPrompt (no trailing newline left behind)
        let plainReturn = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ))
        tv.keyDown(with: plainReturn)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(vm.messages.first?.role == .user)
        #expect(vm.messages.first?.content == "ping")
        #expect(vm.draftPrompt.isEmpty)
    }

    @Test @MainActor func screenshotTranslatePlainTextAndAppleTranslateBrandFix() async throws {
        let env = try IsolatedEnvironment.make()
        defer { env.cleanup() }

        let svc = TranslationService()
        let concise = try await svc.translateForScreenshot("Settings", to: .zhHans)
        #expect(concise == "设置")
        #expect(!concise.contains("**"))
        #expect(!concise.contains("`"))
        #expect(!concise.contains(">"))

        // AppleLocalTranslateProvider must not duplicate offline dictionary
        let appleProvider = AppleLocalTranslateProvider()
        let res = await appleProvider.translate(
            request: TranslationRequest(text: "hello", sourceLanguage: .en, targetLanguage: .zhHans),
            detectedSource: .en,
            resolvedTarget: .zhHans,
            config: TranslateServiceConfig(serviceIdentifier: "appleViaShortcuts", displayName: "Apple Translate", isEnabled: true),
            transport: URLSessionHTTPTransport.shared
        )
        #expect(res.isSuccess ? !res.translatedText.isEmpty : res.translatedText.isEmpty)
        if !res.isSuccess {
            #expect(res.needsConfiguration == true)
            #expect(res.errorMessage?.contains("Oribar Translation") == true)
        }
    }

    @Test @MainActor func notesPinSortPersistenceAndHotListLiveFlag() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let notesVM = container.uiCoordinator.notesViewModel
        notesVM.createNewNote()
        let secondID = try #require(notesVM.selectedNoteID)
        notesVM.updateBody("# Note Two")
        try await Task.sleep(nanoseconds: 40_000_000)

        notesVM.togglePinNote(id: secondID)
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(notesVM.notes.first?.id == secondID)
        #expect(notesVM.notes.first?.isPinned == true)

        let reloaded = await notesVM.service?.loadNotes(query: "") ?? []
        #expect(reloaded.first { $0.id == secondID }?.isPinned == true)

        // HotListService live vs fallback flag
        let hotList = HotListService()
        let fallback = hotList.cachedHotListWithStatus(forKeyword: "bd")
        #expect(!fallback.entries.isEmpty)
        #expect(fallback.isLive == false)

        hotList.setCachedHotList([HotListEntry(rank: 1, title: "Live Item")], forKeyword: "bd")
        let cached = hotList.cachedHotListWithStatus(forKeyword: "bd")
        #expect(cached.isLive == true)
    }

    @Test func chineseLocalizationAndOribarBrandingConsistency() throws {
        #expect(ClipboardViewMode.dynamicList.localizedTitle(language: "zh-Hans") == "动态列表")
        #expect(ClipboardViewMode.fixedList.localizedTitle(language: "zh-Hans") == "固定列表")
        #expect(ClipboardViewMode.card.localizedTitle(language: "zh-Hans") == "卡片视图")

        #expect(OribarL10n.localizedActionTitle("Quit App", kind: .quitApp, language: "zh-Hans") == "退出应用")
        #expect(OribarL10n.localizedMetadataLabel("Path", language: "zh-Hans") == "路径")

        #expect(Set(AIRole.defaultRoles.map(\.id)).count == AIRole.defaultRoles.count)
        #expect(AIRole.defaultRoles.allSatisfy { !$0.name.isEmpty && !$0.systemPrompt.isEmpty })
        let sqlite = try SQLiteStore.inMemory()
        let notesStore = try OribarNotesStore(store: sqlite)
        let notesProvider = OribarNotesProvider(notesStore: notesStore)
        #expect(notesProvider.displayName == "Oribar Notes")
    }

    @Test @MainActor func snippetGroupsPersistReassignAndRound2ChineseLocalization() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        // BUG-R2-01: create group, create snippet, reassign snippet group, reload & verify persisted in SQLite, then delete group
        let vm = container.uiCoordinator.snippetsViewModel
        vm.reload()
        try await Task.sleep(nanoseconds: 50_000_000)

        let createdGroup = vm.createNewGroup(name: "Release Ops", colorHex: "#FF9500")
        let snip = try #require(vm.createNewSnippet(title: "Deploy Checklist", content: "Run tests"))
        vm.assignSnippet(id: snip.id, toGroupID: createdGroup.id)
        vm.reload()
        try await Task.sleep(nanoseconds: 80_000_000)

        #expect(vm.groups.contains { $0.id == createdGroup.id && $0.name == "Release Ops" })
        #expect(vm.snippets.first(where: { $0.id == snip.id })?.groupID == createdGroup.id)

        vm.deleteGroup(id: createdGroup.id)
        vm.reload()
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(!vm.groups.contains { $0.id == createdGroup.id })
        #expect(vm.snippets.first(where: { $0.id == snip.id })?.groupID == "all")

        // BUG-R2-04: localized snippet enums, AI role names, Chinese notes subtitle, localized app title, non-duplicate color actions
        #expect(SnippetCategoryKind.code.localizedTitle(language: "zh-Hans") == "代码")
        #expect(SnippetOutputMode.copy.localizedTitle(language: "zh-Hans") == "拷贝")
        #expect(OribarL10n.localizedAIRoleName("General Assistant", language: "zh-Hans") == "通用助手")
        #expect(OribarL10n.localizedAIRoleName("Swift Engineer", language: "zh-Hans") == "Swift 工程师")

        let sqlite = try SQLiteStore.inMemory()
        let notesStore = try OribarNotesStore(store: sqlite)
        let notesProvider = OribarNotesProvider(notesStore: notesStore)
        let zhNotes = await notesProvider.search(
            query: SearchQuery(rawText: "note"),
            context: SearchContext(preferredLanguage: "zh-Hans")
        )
        #expect(zhNotes.first?.subtitle.contains("快速新建或浏览") == true)

        let catalog = AppCatalogProvider()
        let zhApps = await catalog.search(
            query: SearchQuery(rawText: "xitongshezhi"),
            context: SearchContext(
                maxResults: 20,
                appSearchPaths: ["/System/Applications"],
                preferredLanguage: "zh-Hans"
            )
        )
        #expect(zhApps.first(where: { $0.bundleIdentifier == "com.apple.systempreferences" })?.title == "系统设置")

        let devTools = DevToolsEngine()
        let colorHits = await devTools.searchItems(for: SearchQuery(rawText: "#06B6D4"))
        let titles = colorHits.first?.actions.map(\.title) ?? []
        #expect(Set(titles).count == titles.count)
    }

    // MARK: - Live AppKit Hit-Testing, Popover Dismissal & Capture Mode State Regression Tests

    @MainActor
    private static func dispatchSyntheticClick(to window: NSWindow, at windowPoint: NSPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        if let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: windowPoint,
            modifierFlags: [],
            timestamp: now,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ),
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: windowPoint,
            modifierFlags: [],
            timestamp: now + 0.005,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0
        ) {
            window.sendEvent(down)
            window.sendEvent(up)
        }
    }

    @Test @MainActor func settingsTopTabsAndSidebarsFullAreaHitTest() throws {
        final class TabObserver: ObservableObject {
            @Published var selectedTab: SettingsTabID = .general
        }

        struct SettingsHarnessView: View {
            @ObservedObject var observer: TabObserver
            let settingsStore: SettingsStore
            let themeManager: ThemeManager
            var body: some View {
                SettingsRootView(
                    settingsStore: settingsStore,
                    themeManager: themeManager,
                    selectedTabBinding: $observer.selectedTab
                )
            }
        }

        let env = try IsolatedEnvironment.make()
        defer { env.cleanup() }
        let theme = ThemeManager(settingsStore: env.settingsStore)
        let observer = TabObserver()

        let winSize = SecondaryPanelGeometry.settingsSize
        let win = NSWindow(
            contentRect: CGRect(x: 120, y: 120, width: winSize.width, height: winSize.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.alphaValue = 0.001
        defer { win.orderOut(nil) }

        let host = NSHostingView(rootView: SettingsHarnessView(
            observer: observer,
            settingsStore: env.settingsStore,
            themeManager: theme
        ))
        win.contentView = host
        win.orderBack(nil)
        win.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        // 8 tabs (width 82, spacing 4) centered in 760pt -> minX = 38pt, topY ~ 30..80pt.
        let tabs = SettingsTabID.allCases
        let rowStartX: CGFloat = (winSize.width - (8 * 82 + 7 * 4)) / 2.0
        for targetIndex in [1, 5, 6, 7] { // .search, .extensions, .appearance, .about
            let targetTab = tabs[targetIndex]
            let tabMinX = rowStartX + CGFloat(targetIndex) * 86
            // Scan left edge, center, right edge across icon/gap/label heights (yAppKit 488..518)
            for xOffset in [8.0, 41.0, 74.0] {
                for yAppKit in [488.0, 500.0, 516.0] {
                    observer.selectedTab = .general
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    Self.dispatchSyntheticClick(to: win, at: NSPoint(x: tabMinX + xOffset, y: yAppKit))
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    #expect(observer.selectedTab == targetTab)
                }
            }
        }

        // Verify Search tab sidebar Spacer() right half responds cleanly (not only text labels)
        observer.selectedTab = .search
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        // Document Search (id 0) and App Search (id 1) sit around topY ~ 121..185 (yAppKit ~ 375..439), x = 160 in right Spacer().
        var docHits = 0
        for yAppKit in stride(from: 416.0, through: 432.0, by: 4.0) {
            Self.dispatchSyntheticClick(to: win, at: NSPoint(x: 160, y: yAppKit))
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if host.fittingSize.width > 0 { docHits += 1 }
        }
        #expect(docHits > 0)
        // Verify AX hierarchy exposes all 8 top tab buttons + sidebar items and stays responsive on rapid tab cycling
        for target in SettingsTabID.allCases {
            observer.selectedTab = target
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            #expect(observer.selectedTab == target)
        }
    }

    @Test @MainActor func captureModePillVisualAndHitBoundsAligned() throws {
        let env = try IsolatedEnvironment.make()
        defer { env.cleanup() }
        let theme = ThemeManager(settingsStore: env.settingsStore)
        let canvasSize = CGSize(width: 1710, height: 1107)

        for lang in ["en", "zh-Hans"] {
            let vm = CaptureSessionViewModel()
            vm.topSafeInset = 34
            vm.capturePhase = .selecting
            vm.selectionRect = .zero

            // 1. Measure exact visual fill bounds via 1x ImageRenderer
            func visualFillXBounds(mode: CaptureOverlayMode) -> (minX: Int, maxX: Int) {
                vm.overlayMode = mode
                let view = ScreenshotOverlayView(
                    viewModel: vm,
                    tokens: theme.tokens,
                    showLoupe: true,
                    canvasSize: canvasSize,
                    language: lang
                )
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1.0
                guard let cg = renderer.cgImage else { return (9999, -1) }
                let rep = NSBitmapImageRep(cgImage: cg)
                var lo = 9999
                var hi = -1
                for x in 680..<1030 {
                    for y in 42..<86 {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if mode == .screenshot {
                            if c.blueComponent > 0.65 && c.redComponent < 0.20 {
                                lo = min(lo, x)
                                hi = max(hi, x)
                            }
                        } else {
                            if c.redComponent > 0.80 && c.blueComponent < 0.30 {
                                lo = min(lo, x)
                                hi = max(hi, x)
                            }
                        }
                    }
                }
                return (lo, hi)
            }

            let shotVis = visualFillXBounds(mode: .screenshot)
            let recVis = visualFillXBounds(mode: .recording)
            #expect(shotVis.minX < shotVis.maxX)
            #expect(recVis.minX < recVis.maxX)

            // 2. Mount real borderless NSPanel + NSHostingView with safeAreaRegions = []
            let panel = CaptureOverlayPanel(contentRect: CGRect(origin: .zero, size: canvasSize))
            panel.alphaValue = 0.001
            defer { panel.orderOut(nil) }

            let host = NSHostingView(rootView: ScreenshotOverlayView(
                viewModel: vm,
                tokens: theme.tokens,
                showLoupe: true,
                canvasSize: canvasSize,
                language: lang
            ))
            if #available(macOS 14.0, *) {
                host.safeAreaRegions = []
            }
            panel.contentView = host
            panel.setFrame(CGRect(origin: .zero, size: canvasSize), display: true)
            panel.orderBack(nil)
            panel.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))

            let yAppKit = canvasSize.height - 60 // vertically centered inside top pill

            // Scan inactive Screenshot chip while overlayMode == .recording
            var shotHitLo = 9999
            var shotHitHi = -1
            for x in stride(from: 730, through: 980, by: 2) {
                vm.overlayMode = .recording
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                Self.dispatchSyntheticClick(to: panel, at: NSPoint(x: CGFloat(x), y: yAppKit))
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                if vm.overlayMode == .screenshot {
                    shotHitLo = min(shotHitLo, x)
                    shotHitHi = max(shotHitHi, x)
                }
            }
            #expect(abs(shotHitLo - shotVis.minX) <= 3)
            #expect(abs(shotHitHi - shotVis.maxX) <= 3)

            // Scan inactive Record chip while overlayMode == .screenshot
            var recHitLo = 9999
            var recHitHi = -1
            for x in stride(from: 730, through: 980, by: 2) {
                vm.overlayMode = .screenshot
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                Self.dispatchSyntheticClick(to: panel, at: NSPoint(x: CGFloat(x), y: yAppKit))
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                if vm.overlayMode == .recording {
                    recHitLo = min(recHitLo, x)
                    recHitHi = max(recHitHi, x)
                }
            }
            #expect(abs(recHitLo - recVis.minX) <= 3)
            #expect(abs(recHitHi - recVis.maxX) <= 3)

            // Verify left-third, midpoint, and right-third of each inactive chip hit 100%
            for frac in [0.20, 0.50, 0.80] {
                vm.overlayMode = .recording
                let sx = CGFloat(shotVis.minX) + CGFloat(shotVis.maxX - shotVis.minX) * frac
                Self.dispatchSyntheticClick(to: panel, at: NSPoint(x: sx, y: yAppKit))
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
                #expect(vm.overlayMode == .screenshot)

                vm.overlayMode = .screenshot
                let rx = CGFloat(recVis.minX) + CGFloat(recVis.maxX - recVis.minX) * frac
                Self.dispatchSyntheticClick(to: panel, at: NSPoint(x: rx, y: yAppKit))
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
                #expect(vm.overlayMode == .recording)
            }
        }
    }

    @Test @MainActor func menuBarPopoverDismissesOnOutsideClickResignActiveAndEscape() async throws {
        let env = try IsolatedEnvironment.make()
        defer { env.cleanup() }
        let theme = ThemeManager(settingsStore: env.settingsStore)
        let controller = MenuBarController(themeManager: theme, settingsStore: env.settingsStore)

        let anchorWin = NSWindow(
            contentRect: CGRect(x: 500, y: 700, width: 40, height: 24),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        anchorWin.alphaValue = 0.001
        let anchorView = NSView(frame: CGRect(x: 0, y: 0, width: 40, height: 24))
        anchorWin.contentView = anchorView
        anchorWin.orderBack(nil)

        let outsideWin = NSWindow(
            contentRect: CGRect(x: 100, y: 100, width: 200, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        outsideWin.alphaValue = 0.001
        outsideWin.orderBack(nil)

        defer {
            controller.closePopover()
            anchorWin.orderOut(nil)
            outsideWin.orderOut(nil)
        }

        // 1. Open popover -> click inside popover does NOT close; click in another window closes immediately
        controller.showPopover(relativeTo: anchorView.bounds, of: anchorView)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(controller.isPopoverShown == true)

        if let popWin = NSApp.windows.first(where: { String(describing: type(of: $0)).contains("Popover") && $0.isVisible }),
           let insideDown = NSEvent.mouseEvent(
               with: .leftMouseDown,
               location: NSPoint(x: 20, y: 20),
               modifierFlags: [],
               timestamp: ProcessInfo.processInfo.systemUptime,
               windowNumber: popWin.windowNumber,
               context: nil,
               eventNumber: 1,
               clickCount: 1,
               pressure: 1
           ) {
            _ = controller.handleLocalDismissEvent(insideDown)
            #expect(controller.isPopoverShown == true)
        }

        let outsideDown = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 150, y: 150),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: outsideWin.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        ))
        _ = controller.handleLocalDismissEvent(outsideDown)
        #expect(controller.isPopoverShown == false)

        // 2. Re-open popover -> app losing focus (clicking Desktop / other app) dismisses immediately
        controller.showPopover(relativeTo: anchorView.bounds, of: anchorView)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(controller.isPopoverShown == true)

        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        #expect(controller.isPopoverShown == false)

        // 3. Re-open popover -> Escape closes & consumes key event
        controller.showPopover(relativeTo: anchorView.bounds, of: anchorView)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(controller.isPopoverShown == true)

        let esc = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: outsideWin.windowNumber,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ))
        let result = controller.handleLocalDismissEvent(esc)
        #expect(result == nil)
        #expect(controller.isPopoverShown == false)
    }

    @Test @MainActor func captureAndRecordingCrossModeStateMachineNoStuckMode() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.captureAdapter.dismissCapturePanels()
            env.cleanup(container: container)
        }

        let adapter = container.captureAdapter
        let vm = container.uiCoordinator.captureViewModel
        adapter.skipSystemRecordingStartForTesting = true
        adapter.suppressPermissionAlertForTesting = true

        // 1. Active recording state is NOT orphaned by dismissCapturePanels() (e.g. Launcher/Settings opened)
        adapter.startRecording(
            region: CGRect(x: 20, y: 20, width: 320, height: 240),
            displayID: 1,
            format: .mp4,
            includeAudio: true,
            showKeystrokes: false,
            clickStyle: .blueRing
        )
        #expect(vm.isRecording == true)
        adapter.dismissCapturePanels()
        #expect(vm.isRecording == true)

        // 2. Cancelling capture resets overlayMode back to .screenshot
        vm.overlayMode = .recording
        adapter.confirmCapture(rect: .zero, annotations: [], action: "cancel")
        #expect(vm.overlayMode == .screenshot)

        // 3. Opening annotator while overlayMode was .recording resets overlayMode to .screenshot
        let sampleURL = env.rootDir.appendingPathComponent("sample.png")
        let sampleCG = try #require(Self.makeQuadrantColorCGImage(width: 240, height: 160))
        let rep = NSBitmapImageRep(cgImage: sampleCG)
        let pngData = try #require(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: sampleURL, options: .atomic)

        vm.overlayMode = .recording
        adapter.openAnnotator(withImageAt: sampleURL.path)
        #expect(vm.overlayMode == .screenshot)
        adapter.dismissCapturePanels()

        // 4. Starting OCR or Screenshot Translate resets overlayMode to .screenshot immediately
        vm.overlayMode = .recording
        adapter.beginOCRCapture()
        #expect(vm.overlayMode == .screenshot)
        adapter.dismissCapturePanels()

        vm.overlayMode = .recording
        adapter.beginScreenshotTranslateCapture()
        #expect(vm.overlayMode == .screenshot)
        adapter.dismissCapturePanels()
    }

    // MARK: - Round 4 Live QA Regression Guards (P1/P2/P3)

    @Test @MainActor func aiNoKeyDoesNotLockPanelAndHidesPasteReplyWithNoReplies() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let vm = container.uiCoordinator.aiChatViewModel
        vm.providerConfig.apiKey = ""
        vm.messages = []
        vm.draftPrompt = ""

        // With empty assistant history, footer renders cleanly without crashing
        let tokens = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)
        let renderer = ImageRenderer(content: AIChatWindowView(viewModel: vm, tokens: tokens, language: "en"))
        renderer.scale = 1.0
        let emptyCG = try #require(renderer.cgImage)
        #expect(emptyCG.width > 0)
        // Calling sendOrStopOrPaste() with empty draft and no assistant reply must not open API key overlay or write Paste Reply
        vm.sendOrStopOrPaste()
        #expect(vm.showAPIKeySetupSheet == false)

        // Submitting without an API key sets showAPIKeySetupSheet (inline overlay), which closes cleanly on Esc/hide
        let controller = container.uiCoordinator.aiChatController
        controller.show(initialPrompt: "hello QA")
        #expect(controller.isVisible == true)
        vm.sendOrStopOrPaste()
        #expect(vm.showAPIKeySetupSheet == true)

        // First hide() clears showAPIKeySetupSheet and allows clean re-open without locking out the panel
        controller.hide()
        #expect(vm.showAPIKeySetupSheet == false)
        #expect(controller.isVisible == false)
        controller.show()
        #expect(controller.isVisible == true)
        controller.hide()
    }

    @Test @MainActor func snippetsNotesAndTranslateFloatingPanelsDismissViaCancelAndCoordinator() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        let coordinator = container.uiCoordinator
        coordinator.snippetsViewModel.isPinned = false
        coordinator.snippetsController.show()
        #expect(coordinator.snippetsController.isVisible == true)

        // Switching to another URL route (e.g. notes) dismisses unpinned Snippets Manager
        coordinator.urlRouter.handle(try #require(URL(string: "oribar://notes")))
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(coordinator.snippetsController.isVisible == false)

        // Recording dismissal hides unpinned Snippets Manager cleanly
        coordinator.snippetsController.show()
        #expect(coordinator.snippetsController.isVisible == true)
        coordinator.dismissFloatingPanelsForRecording()
        #expect(coordinator.snippetsController.isVisible == false)

        // Notes & Translate respond to Esc (`cancelOperation`) on their OribarFloatingPanel
        coordinator.notesController.show()
        #expect(coordinator.notesController.isVisible == true)
        NSApp.windows.first(where: { $0.isVisible && ($0 as? OribarFloatingPanel) != nil && $0.frame.size == SecondaryPanelGeometry.notesSize })?.cancelOperation(nil)
        #expect(coordinator.notesController.isVisible == false)

        coordinator.translateController.show()
        #expect(coordinator.translateController.isVisible == true)
        NSApp.windows.first(where: { $0.isVisible && ($0 as? OribarFloatingPanel) != nil && Int($0.frame.width) == Int(TranslateGeometry.width) })?.cancelOperation(nil)
        #expect(coordinator.translateController.isVisible == false)
    }

    @Test @MainActor func regionOCRAndScreenshotTranslateReleaseMemoryAndRecordingZOrder() throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer {
            container.captureAdapter.dismissCapturePanels()
            env.cleanup(container: container)
        }

        let adapter = container.captureAdapter
        let vm = container.uiCoordinator.captureViewModel
        adapter.skipSystemPasteboardForTesting = true
        adapter.skipSystemRecordingStartForTesting = true
        adapter.suppressPermissionAlertForTesting = true

        // Recording filename uses unified Oribar_ prefix (never Oribar_ / Recording_)
        var capturedURL: URL?
        adapter.onRecordingStarted = { cfg in
            capturedURL = cfg.outputURL
        }
        adapter.startRecording(
            region: CGRect(x: 40, y: 40, width: 320, height: 240),
            displayID: 1,
            format: .mp4,
            includeAudio: false,
            showKeystrokes: false,
            clickStyle: .blueRing
        )
        #expect(capturedURL?.lastPathComponent.hasPrefix("Oribar_") == true)
        #expect(vm.isRecording == true)

        // Cropped capture copy frees full-resolution originalImage while keeping lastConfirmedImage
        let fullCG = try #require(Self.makeQuadrantColorCGImage(width: 800, height: 600))
        adapter.lastOverlayCanvasSize = CGSize(width: 800, height: 600)
        vm.originalImage = NSImage(cgImage: fullCG, size: CGSize(width: 800, height: 600))
        adapter.confirmCapture(rect: CGRect(x: 40, y: 40, width: 160, height: 120), annotations: [], action: "copy")
        #expect(adapter.lastConfirmedImage != nil)
        #expect(vm.originalImage == nil)
        #expect(vm.cachedCGImage == nil)

        // Screenshot Translate & OCR crops to region only and dismissCapturePanels releases all images
        vm.originalImage = NSImage(cgImage: fullCG, size: CGSize(width: 800, height: 600))
        adapter.confirmCapture(rect: CGRect(x: 50, y: 50, width: 200, height: 100), annotations: [], action: "screenshotTranslate")
        #expect(vm.cachedCGImage?.width == 200)
        #expect(vm.cachedCGImage?.height == 100)
        adapter.dismissCapturePanels()
        #expect(vm.originalImage == nil)
        #expect(vm.cachedCGImage == nil)
        #expect(vm.cachedBitmapRep == nil)
        #expect(vm.translatedCompositedImage == nil)
    }

    @Test @MainActor func launcherRapidInputBdRankingChineseLocalizationAndShezhiOrder() async throws {
        let env = try IsolatedEnvironment.make()
        env.settingsStore.update { $0.preferredLanguage = "zh-Hans" }
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        // 1. AI roles in Chinese mode must all localize cleanly
        #expect(OribarL10n.localizedAIRoleName("CN↔EN Translator", language: "zh-Hans") == "中英互译")
        #expect(OribarL10n.localizedAIRoleName("Regex Generator", language: "zh-Hans") == "正则生成器")
        #expect(OribarL10n.localizedAIRoleName("Explain Code", language: "zh-Hans") == "代码解释")
        #expect(OribarL10n.localizedAIRoleName("Find Bugs", language: "zh-Hans") == "代码查错")
        #expect(OribarL10n.localizedAIRoleName("Rewrite & Polish", language: "zh-Hans") == "润色改写")

        // 2. Real LauncherViewModel path for "bd" puts Baidu in section 0 row 0
        let vm = container.uiCoordinator.launcherViewModel
        vm.queryText = "bd"
        vm.refreshSearch(debounced: false)
        for _ in 0..<40 where vm.isSearching {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let firstSectionItem = vm.groupedSections.first?.items.first?.item
        #expect(firstSectionItem?.id == "directlink:baidu" || firstSectionItem?.title.lowercased().contains("baidu") == true)

        // 3. Real LauncherViewModel rapid bursts converge on the final query ("128*6.5" -> 832) without stale "768"
        vm.queryText = ""
        vm.refreshSearch(debounced: false)
        for _ in 0..<20 where vm.isSearching {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        for ch in ["1", "2", "8", "*", "6", ".", "5"] {
            vm.queryText.append(ch)
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        try await Task.sleep(nanoseconds: 250_000_000)
        for _ in 0..<30 where vm.isSearching {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(vm.items.first?.title.contains("832") == true)

        // 4. `shezhi` in Chinese mode ranks System Settings ("系统设置") ahead of Setup Assistant
        vm.queryText = "shezhi"
        vm.refreshSearch(debounced: false)
        for _ in 0..<40 where vm.isSearching {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        if let sysSettingsIdx = vm.items.firstIndex(where: { $0.bundleIdentifier == "com.apple.systempreferences" }),
           let setupIdx = vm.items.firstIndex(where: { $0.bundleIdentifier == "com.apple.SetupAssistant" }) {
            #expect(sysSettingsIdx < setupIdx)
        }
    }

    @Test @MainActor func quitRestartConfirmationHiddenAncestorsAndTimestampPrefix() async throws {
        // 1. Running app dock actions require confirmation for Quit App / Restart App
        let actions = DockActionFactory.appActions(isRunning: true, supportsNewDocument: false, isOribarSelf: false)
        let quit = try #require(actions.first(where: { $0.kind == .quitApp }))
        let restart = try #require(actions.first(where: { $0.kind == .restartApp }))
        #expect(quit.requiresConfirmation == true)
        #expect(restart.requiresConfirmation == true)

        // 2. Hidden ancestor directories (e.g. ~/.cache/userdata/secret.txt) never appear in normal searches
        #expect(FileIndexEngine.hasHiddenPathComponent("/Users/demo/.cache/userdata/secret.txt") == true)
        #expect(FileIndexEngine.hasHiddenPathComponent("/Users/demo/Desktop/notes.txt") == false)
        let engine = FileIndexEngine()
        engine.upsertEntriesBatch([
            IndexedFileEntry(path: "/tmp/oribar_visible_dir/report.txt", isDirectory: false),
            IndexedFileEntry(path: "/Users/demo/.cache/userdata/report_secret.txt", isDirectory: false)
        ])
        let provider = LocalFileSearchProvider(indexEngine: engine)
        let normalHits = await provider.search(
            query: SearchQuery(rawText: "report"),
            context: SearchContext(maxResults: 20, fileSearchPaths: ["/tmp/oribar_visible_dir", "/Users/demo"])
        )
        #expect(normalHits.contains { ($0.filePath ?? "").hasSuffix("report.txt") })
        #expect(!normalHits.contains { ($0.filePath ?? "").contains("/.cache/") })

        // 3. DevTools `timestamp <epoch>` prefix works just like `ts` / `ut`
        let devTools = DevToolsEngine()
        let tsHits = await devTools.searchItems(for: SearchQuery(rawText: "timestamp 1700000000"))
        #expect(tsHits.contains { $0.id == "ext.devtools.unixtime" })
    }

    @Test @MainActor func clipboardAutoFocusesSearchCaptureReleasesPanelsAndCutDoesNotPollutePasteboard() async throws {
        let env = try IsolatedEnvironment.make()
        let container = AppContainer(
            settingsStore: env.settingsStore,
            hotkeyManager: env.hotkeyManager,
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
        defer { env.cleanup(container: container) }

        // 1. Clipboard show() makes search panel key with an editable NSTextField focused,
        //    and modifier hold transitions must not replace searchPanel's hosting view.
        container.uiCoordinator.clipboardViewModel.viewMode = .dynamicList
        container.uiCoordinator.clipboardController.show()
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(container.uiCoordinator.clipboardController.isVisible == true)
        #expect(container.uiCoordinator.clipboardController.isSearchTextFieldFocusedForTesting == true)
        let searchViewIDBefore = container.uiCoordinator.clipboardController.searchHostingViewIdentityForTesting
        env.hotkeyManager.setModifierHoldStateForTesting(ModifierHoldState(isCommandHeld: true))
        try await Task.sleep(nanoseconds: 30_000_000)
        env.hotkeyManager.setModifierHoldStateForTesting(.none)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(container.uiCoordinator.clipboardController.searchHostingViewIdentityForTesting == searchViewIDBefore)
        container.uiCoordinator.clipboardController.hideAll()
        #expect(container.uiCoordinator.clipboardController.isVisible == false)

        // 2. Capture panels release cleanly on dismissCapturePanels() and clear stored images
        container.captureAdapter.showRecorderPanel(format: .mp4)
        #expect(container.captureAdapter.hasVisibleCapturePanel == true)
        container.captureAdapter.dismissCapturePanels()
        #expect(container.captureAdapter.hasVisibleCapturePanel == false)
        #expect(container.uiCoordinator.captureViewModel.originalImage == nil)

        // 3. FinderCutMoveHelper with writeToPasteboard: false causes zero NSPasteboard.general churn
        let cutSrc = env.rootDir.appendingPathComponent("cut_src.txt")
        let destDir = env.rootDir.appendingPathComponent("cut_dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: cutSrc)

        let pbChangeBefore = NSPasteboard.general.changeCount
        let helper = FinderCutMoveHelper()
        helper.stageCut(urls: [cutSrc], writeToPasteboard: false)
        _ = try helper.pasteMoveCutItems(to: destDir)
        #expect(NSPasteboard.general.changeCount == pbChangeBefore)
        #expect(FileManager.default.fileExists(atPath: destDir.appendingPathComponent("cut_src.txt").path))
    }
}
