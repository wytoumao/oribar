import AppKit
import Foundation
import OribarAppRuntime
import OribarCapture
import OribarClipboard
import OribarCore
import OribarExtensions
import OribarSearch
import OribarUI
import SwiftUI

private struct SelfTestManifestEntry: Codable {
    let category: String
    let name: String
    let path: String
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: Double
}

@main
final class OribarAppDelegate: NSObject, NSApplicationDelegate {
    private var appContainer: AppContainer?

    static func main() {
        let args = CommandLine.arguments
        if let flagIdx = args.firstIndex(of: "--self-test-capture"), flagIdx + 1 < args.count {
            let outputDir = URL(fileURLWithPath: args[flagIdx + 1], isDirectory: true)
            runSelfTestCapture(to: outputDir)
            return
        }

        let app = NSApplication.shared
        let delegate = OribarAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        StandardMainMenuInstaller.installEditMenuIfNeeded()
        ensureContainerInitialized()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let container = ensureContainerInitialized()
        let variant = container.settingsStore.snapshot.appIconVariant
        if variant != 0, let dynamicIcon = OribarAppIconRenderer.makeNSImage(variant: variant) {
            NSApp.applicationIconImage = dynamicIcon
        }
        container.startInteractiveServices()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appContainer?.stopInteractiveServices()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let container = ensureContainerInitialized()
        for url in urls {
            _ = container.uiCoordinator.urlRouter.handle(url)
        }
    }

    @MainActor
    @discardableResult
    private func ensureContainerInitialized() -> AppContainer {
        if let existing = appContainer {
            return existing
        }
        let created = AppContainer()
        appContainer = created
        return created
    }

    // MARK: - Deterministic `--self-test-capture` Runner (Strict Isolation)

    private static func runSelfTestCapture(to outputDir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        Task { @MainActor in
            let tempRunID = UUID().uuidString
            let isolatedSupportDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-selftest-\(tempRunID)", isDirectory: true)
            let isolatedDefaults = InMemoryUserDefaults()
            var runnerToClean: LauncherSelfTestCaptureRunner?

            @MainActor func cleanupIsolatedRun() {
                runnerToClean?.cleanupDemoResources()
                try? FileManager.default.removeItem(at: isolatedSupportDir)
            }

            do {
                try FileManager.default.createDirectory(at: isolatedSupportDir, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
                let screensDir = outputDir.appendingPathComponent("screens", isDirectory: true)
                let liveDir = outputDir.appendingPathComponent("live", isDirectory: true)
                try FileManager.default.createDirectory(at: screensDir, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: liveDir, withIntermediateDirectories: true)

                // Initialize strictly isolated AppContainer so real UserDefaults, config.json,
                // pasteboard, and SQLite database are NEVER touched during self-test capture.
                let isolatedSettings = SettingsStore(
                    userDefaults: isolatedDefaults,
                    applicationSupportDirectory: isolatedSupportDir
                )
                let isolatedTheme = ThemeManager(settingsStore: isolatedSettings)
                let container = AppContainer(
                    settingsStore: isolatedSettings,
                    themeManager: isolatedTheme,
                    hotkeyManager: GlobalHotkeyManager(),
                    vaultSecretStore: InMemorySecretStore(),
                    vaultBiometricAuthenticator: StubBiometricAuthenticator(),
                    vaultPBKDF2Iterations: 10_000,
                    vaultPasteboardWriter: InMemoryConcealedPasteboardWriter(),
                    pasteboardClient: InMemoryPasteboardClient(),
                    presentInitAlerts: false
                )
                runnerToClean = container.uiCoordinator.snapshotRunner

                var manifest: [SelfTestManifestEntry] = []

                // 1. Canonical 11 SelfTestScreenIDs in <outputDir>/01_...png .. 11_...png
                let canonicalResults = try await container.uiCoordinator.captureSnapshots(to: outputDir)
                for item in canonicalResults {
                    print("Captured [canonical] \(item.screenID.rawValue): \(item.pixelWidth)x\(item.pixelHeight) -> \(item.fileURL.path)")
                    manifest.append(SelfTestManifestEntry(
                        category: "canonical",
                        name: item.screenID.rawValue,
                        path: item.fileURL.lastPathComponent,
                        pixelWidth: item.pixelWidth,
                        pixelHeight: item.pixelHeight,
                        scale: item.scale
                    ))
                }

                // 2. Comprehensive 32-screen UI snapshots in <outputDir>/screens/01_...png .. 32_...png
                let screenResults = try await container.uiCoordinator.captureAllUISnapshots(to: screensDir)
                for item in screenResults {
                    print("Captured [screens] \(item.name): \(item.pixelWidth)x\(item.pixelHeight) -> \(item.fileURL.path)")
                    manifest.append(SelfTestManifestEntry(
                        category: "screens",
                        name: item.name,
                        path: "screens/\(item.fileURL.lastPathComponent)",
                        pixelWidth: item.pixelWidth,
                        pixelHeight: item.pixelHeight,
                        scale: item.scale
                    ))
                }

                // 3. Real-adapter Live Integration Captures in <outputDir>/live/
                let liveResults = try await captureLiveAdapterSnapshots(
                    container: container,
                    settingsStore: isolatedSettings,
                    tokens: isolatedTheme.tokens,
                    to: liveDir
                )
                for item in liveResults {
                    print("Captured [live] \(item.name): \(item.pixelWidth)x\(item.pixelHeight) -> \(outputDir.appendingPathComponent(item.path).path)")
                    manifest.append(item)
                }

                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let manifestData = try encoder.encode(manifest)
                try manifestData.write(to: outputDir.appendingPathComponent("manifest.json"), options: .atomic)

                container.stopInteractiveServices()
                cleanupIsolatedRun()

                print("Self-test capture complete: \(canonicalResults.count) canonical + \(screenResults.count) screens + \(liveResults.count) live PNGs.")
                exit(0)
            } catch {
                cleanupIsolatedRun()
                fputs("Self-test capture failed: \(error)\n", stderr)
                exit(1)
            }
        }

        RunLoop.main.run()
    }

    @MainActor
    private static func captureLiveAdapterSnapshots(
        container: AppContainer,
        settingsStore: SettingsStore,
        tokens: ThemeTokens,
        to liveDir: URL
    ) async throws -> [SelfTestManifestEntry] {
        var entries: [SelfTestManifestEntry] = []

        // 3a. Live SearchAdapter -> LauncherRootView
        _ = container.searchModule.appCatalog.refreshCatalog(paths: settingsStore.snapshot.appSearchPaths)
        let safariItems = await container.searchAdapter.search(
            query: SearchQuery(rawText: "safari", mode: .appsFirst, activeExtensionID: nil),
            context: container.searchModule.aggregator.makeSearchContext()
        )
        let launcherVM = container.uiCoordinator.launcherViewModel
        launcherVM.queryText = "safari"
        launcherVM.items = safariItems
        launcherVM.selectedItemIndex = 0
        let launcherURL = liveDir.appendingPathComponent("01_live_launcher_safari.png")
        let launcherDims = try SelfTestImageRenderer.renderSwiftUIView(
            LauncherRootView(viewModel: launcherVM, settingsStore: settingsStore, tokens: tokens),
            pointSize: LauncherGeometry.mainSize,
            scale: 2.0,
            to: launcherURL
        )
        entries.append(SelfTestManifestEntry(
            category: "live",
            name: "01_live_launcher_safari",
            path: "live/\(launcherURL.lastPathComponent)",
            pixelWidth: launcherDims.pixelWidth,
            pixelHeight: launcherDims.pixelHeight,
            scale: 2.0
        ))

        // 3b. Live ClipboardStore + ClipboardAdapter -> ClipboardCompositeSnapshotView
        _ = try container.clipboardModule.clipboardStore.addText(
            "https://github.com/wytoumao/oribar/releases/tag/v1.0.0",
            sourceBundleID: "com.apple.Safari",
            sourceAppName: "Safari"
        )
        _ = try container.clipboardModule.clipboardStore.addText(
            "#06B6D4",
            sourceBundleID: "com.apple.DigitalColorMeter",
            sourceAppName: "Digital Color Meter"
        )
        _ = try container.clipboardModule.clipboardStore.addText(
            "swift test --filter OribarAppTests",
            sourceBundleID: "com.apple.Terminal",
            sourceAppName: "Terminal"
        )
        await container.clipboardAdapter.createGroup(name: "Live Group", colorHex: "#0088FE")
        let cbVM = container.uiCoordinator.clipboardViewModel
        cbVM.groups = await container.clipboardAdapter.loadGroups()
        cbVM.items = await container.clipboardAdapter.loadItems(query: "", kind: .all, groupID: nil)
        cbVM.focusedItemID = cbVM.items.first?.id
        cbVM.isPreviewPopoverVisible = true
        let cbSize = CGSize(
            width: ClipboardGeometry.listPanelSize.width + ClipboardGeometry.previewPopoverSize.width + 10,
            height: ClipboardGeometry.groupPillSize.height + 6 + ClipboardGeometry.searchPillSize.height + ClipboardGeometry.stackGap + ClipboardGeometry.listPanelSize.height
        )
        let cbURL = liveDir.appendingPathComponent("02_live_clipboard_real.png")
        let cbDims = try SelfTestImageRenderer.renderSwiftUIView(
            ClipboardCompositeSnapshotView(viewModel: cbVM, tokens: tokens, language: settingsStore.snapshot.preferredLanguage),
            pointSize: cbSize,
            scale: 2.0,
            to: cbURL
        )
        entries.append(SelfTestManifestEntry(
            category: "live",
            name: "02_live_clipboard_real",
            path: "live/\(cbURL.lastPathComponent)",
            pixelWidth: cbDims.pixelWidth,
            pixelHeight: cbDims.pixelHeight,
            scale: 2.0
        ))

        // 3c. Live TranslateAdapter -> TranslateWindowView
        let translateVM = container.uiCoordinator.translateViewModel
        translateVM.sourceText = "hello"
        translateVM.sourceLanguage = "English"
        translateVM.targetLanguage = "Simplified Chinese"
        translateVM.results = await container.translateAdapter.translate(
            text: "hello",
            from: "English",
            to: "Simplified Chinese"
        )
        let transURL = liveDir.appendingPathComponent("03_live_translate_real.png")
        let transDims = try SelfTestImageRenderer.renderSwiftUIView(
            TranslateWindowView(viewModel: translateVM, tokens: tokens, language: settingsStore.snapshot.preferredLanguage),
            pointSize: CGSize(width: TranslateGeometry.width, height: 520),
            scale: 2.0,
            to: transURL
        )
        entries.append(SelfTestManifestEntry(
            category: "live",
            name: "03_live_translate_real",
            path: "live/\(transURL.lastPathComponent)",
            pixelWidth: transDims.pixelWidth,
            pixelHeight: transDims.pixelHeight,
            scale: 2.0
        ))

        return entries
    }
}
