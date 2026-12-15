import AppKit
import Foundation
import OribarCore
import SwiftUI

public struct UISnapshotResult: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let fileURL: URL
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scale: Double

    public init(name: String, fileURL: URL, pixelWidth: Int, pixelHeight: Int, scale: Double = 2.0) {
        self.name = name
        self.fileURL = fileURL
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
    }
}

/// Deterministic 2x Retina offscreen snapshot runner rendering real SwiftUI views with
/// `.environment(\.oribarIsOffscreenSnapshot, true)` so every PNG renders crisply even on a locked display.
@MainActor
public final class LauncherSelfTestCaptureRunner: SelfTestCaptureProviding {
    public let themeManager: ThemeManager
    public let settingsStore: SettingsStore

    private let demoSuiteName = "io.oribar.selftest.views.\(UUID().uuidString)"
    private let demoRootDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("oribar-snapshot-cfg-\(UUID().uuidString)", isDirectory: true)
    private var demoStores: [String: SettingsStore] = [:]

    public init(
        themeManager: ThemeManager = .shared,
        settingsStore: SettingsStore = .shared
    ) {
        self.themeManager = themeManager
        self.settingsStore = settingsStore
    }

    /// Removes isolated demo stores and temporary config directories.
    public func cleanupDemoResources() {
        demoStores.removeAll()
        try? FileManager.default.removeItem(at: demoRootDirectory)
    }

    // MARK: - SelfTestCaptureProviding (11 canonical SelfTestScreenIDs)

    public func captureSnapshots(
        to outputDirectory: URL,
        screens: [SelfTestScreenID] = SelfTestScreenID.allCases
    ) async throws -> [SelfTestCaptureResult] {
        var results: [SelfTestCaptureResult] = []
        for screen in screens {
            let (view, size) = makeViewAndSize(for: screen)
            let outURL = outputDirectory.appendingPathComponent("\(screen.rawValue).png")
            let dims = try SelfTestImageRenderer.renderSwiftUIView(
                view,
                pointSize: size,
                scale: 2.0,
                to: outURL
            )
            results.append(SelfTestCaptureResult(
                screenID: screen,
                fileURL: outURL,
                pixelWidth: dims.pixelWidth,
                pixelHeight: dims.pixelHeight,
                scale: 2.0
            ))
        }
        return results
    }

    // MARK: - Comprehensive 26-Screen UI Snapshot Suite

    public func captureAllUISnapshots(to outputDirectory: URL) async throws -> [UISnapshotResult] {
        let specs = buildAllUISnapshotSpecs()
        var results: [UISnapshotResult] = []
        for spec in specs {
            let outURL = outputDirectory.appendingPathComponent("\(spec.name).png")
            let dims = try SelfTestImageRenderer.renderSwiftUIView(
                spec.view,
                pointSize: spec.size,
                scale: 2.0,
                to: outURL
            )
            results.append(UISnapshotResult(
                name: spec.name,
                fileURL: outURL,
                pixelWidth: dims.pixelWidth,
                pixelHeight: dims.pixelHeight,
                scale: 2.0
            ))
        }
        return results
    }

    private struct UISnapshotSpec {
        let name: String
        let size: CGSize
        let view: AnyView
    }

    private func makeViewAndSize(for screen: SelfTestScreenID) -> (AnyView, CGSize) {
        let light = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)
        let dark = ThemeTokens.resolve(themeID: .dark, style: .classic, systemIsDark: true)
        let glass = ThemeTokens.resolve(themeID: .light, style: .glass, systemIsDark: false)

        switch screen {
        case .launcherEmpty:
            let vm = makeEmptyLauncherVM()
            return (AnyView(LauncherRootView(viewModel: vm, settingsStore: demoSettings(language: "en"), tokens: light)), LauncherGeometry.mainSize)

        case .launcherSearch:
            let vm = makePinyinSearchLauncherVM()
            return (AnyView(LauncherRootView(viewModel: vm, settingsStore: demoSettings(language: "zh-Hans"), tokens: light)), LauncherGeometry.mainSize)

        case .launcherModifierHints:
            let vm = makePinyinSearchLauncherVM()
            return (
                AnyView(LauncherRootView(
                    viewModel: vm,
                    settingsStore: demoSettings(language: "zh-Hans"),
                    tokens: light,
                    modifierState: ModifierHoldState(isCommandHeld: true)
                )),
                LauncherGeometry.mainSize
            )

        case .launcherDockExpanded:
            let vm = makeFilePreviewLauncherVM()
            vm.isDockExpanded = true
            return (
                AnyView(LauncherRootView(
                    viewModel: vm,
                    settingsStore: demoSettings(language: "en"),
                    tokens: light,
                    modifierState: ModifierHoldState(isOptionHeld: true)
                )),
                LauncherGeometry.mainSize
            )

        case .clipboardList:
            let vm = makeDemoClipboardVM()
            vm.isPreviewPopoverVisible = true
            let size = CGSize(
                width: ClipboardGeometry.listPanelSize.width + ClipboardGeometry.previewPopoverSize.width + 10,
                height: ClipboardGeometry.groupPillSize.height + 6 + ClipboardGeometry.searchPillSize.height + ClipboardGeometry.stackGap + ClipboardGeometry.listPanelSize.height
            )
            return (AnyView(ClipboardCompositeSnapshotView(viewModel: vm, tokens: light, language: "zh-Hans")), size)

        case .clipboardCard:
            let vm = makeDemoClipboardVM()
            vm.viewMode = .card
            return (
                AnyView(ClipboardCardStripView(viewModel: vm, tokens: light, language: "zh-Hans", forceShowFilterMenu: true)),
                ClipboardGeometry.cardStripSize
            )

        case .translate:
            let vm = makeDemoTranslateVM()
            return (AnyView(TranslateWindowView(viewModel: vm, tokens: light, language: "zh-Hans")), CGSize(width: TranslateGeometry.width, height: 590))

        case .notes:
            let vm = makeDemoNotesVM()
            return (AnyView(NotesWindowView(viewModel: vm, tokens: light, language: "en")), SecondaryPanelGeometry.notesSize)

        case .settingsAppearance:
            return (
                AnyView(SettingsRootView(
                    settingsStore: demoSettings(language: "zh-Hans"),
                    themeManager: ThemeManager(settingsStore: demoSettings(language: "zh-Hans")),
                    initialTab: .appearance,
                    usageStats: makeDemoUsageStats(),
                    usageMilestone: 100
                )),
                SecondaryPanelGeometry.settingsSize
            )

        case .launcherDarkTheme:
            let vm = makePinyinSearchLauncherVM(language: "en")
            return (AnyView(LauncherRootView(viewModel: vm, settingsStore: demoSettings(language: "en"), tokens: dark)), LauncherGeometry.mainSize)

        case .launcherGlassTheme:
            let vm = makePinyinSearchLauncherVM()
            return (AnyView(LauncherRootView(viewModel: vm, settingsStore: demoSettings(language: "zh-Hans"), tokens: glass)), LauncherGeometry.mainSize)
        }
    }

    private func buildAllUISnapshotSpecs() -> [UISnapshotSpec] {
        let light = ThemeTokens.resolve(themeID: .light, style: .classic, systemIsDark: false)
        let dark = ThemeTokens.resolve(themeID: .dark, style: .classic, systemIsDark: true)
        let glass = ThemeTokens.resolve(themeID: .light, style: .glass, systemIsDark: false)
        let beige = ThemeTokens.resolve(themeID: .beigeYellow, style: .classic, systemIsDark: false)
        let greenGrad = ThemeTokens.resolve(themeID: .greenGradient, style: .classic, systemIsDark: true)

        var specs: [UISnapshotSpec] = []

        // 1. Minimal Mode (61pt)
        let minimalSettings = demoSettings(language: "en", minimal: true)
        let minimalVM = LauncherViewModel(settingsStore: minimalSettings)
        specs.append(UISnapshotSpec(
            name: "01_launcher_minimal",
            size: LauncherGeometry.minimalSize,
            view: AnyView(LauncherRootView(viewModel: minimalVM, settingsStore: minimalSettings, tokens: light))
        ))

        // 2. Empty state + Filter menu
        specs.append(UISnapshotSpec(
            name: "02_launcher_empty_filter",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(
                viewModel: makeEmptyLauncherVM(),
                settingsStore: demoSettings(language: "zh-Hans"),
                tokens: light,
                forceShowFilterPopover: true
            ))
        ))

        // 3. Pinyin Search (3 grouped sections + match highlights)
        specs.append(UISnapshotSpec(
            name: "03_launcher_pinyin_search",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makePinyinSearchLauncherVM(), settingsStore: demoSettings(language: "zh-Hans"), tokens: light))
        ))

        // 4. Modifier Hold Hints (CMD 1..9 + O/N/C/D)
        specs.append(UISnapshotSpec(
            name: "04_launcher_modifier_cmd",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(
                viewModel: makePinyinSearchLauncherVM(),
                settingsStore: demoSettings(language: "zh-Hans"),
                tokens: light,
                modifierState: ModifierHoldState(isCommandHeld: true)
            ))
        ))

        // 5. File Preview + Expanded Dock + Option 1..8 Hints
        let fileVM = makeFilePreviewLauncherVM()
        fileVM.isDockExpanded = true
        specs.append(UISnapshotSpec(
            name: "05_launcher_file_preview_dock",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(
                viewModel: fileVM,
                settingsStore: demoSettings(language: "en"),
                tokens: light,
                modifierState: ModifierHoldState(isOptionHeld: true)
            ))
        ))

        // 6. File Navigation Breadcrumb Drill-down
        let navVM = makeFileNavigationLauncherVM()
        specs.append(UISnapshotSpec(
            name: "06_launcher_file_navigation",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: navVM, settingsStore: demoSettings(language: "en"), tokens: light))
        ))

        // 7. Clipboard List + Floating Preview Popover
        let cbVM = makeDemoClipboardVM()
        cbVM.isPreviewPopoverVisible = true
        specs.append(UISnapshotSpec(
            name: "07_clipboard_list_preview",
            size: CGSize(
                width: ClipboardGeometry.listPanelSize.width + ClipboardGeometry.previewPopoverSize.width + 10,
                height: ClipboardGeometry.groupPillSize.height + 6 + ClipboardGeometry.searchPillSize.height + ClipboardGeometry.stackGap + ClipboardGeometry.listPanelSize.height
            ),
            view: AnyView(ClipboardCompositeSnapshotView(viewModel: cbVM, tokens: light, language: "zh-Hans"))
        ))

        // 8. Clipboard Fixed-Row + Sequential Pasteboard side-by-side
        let fixedCB = makeDemoClipboardVM(language: "zh-Hans")
        fixedCB.viewMode = .fixedList
        fixedCB.showGroupBar = false
        specs.append(UISnapshotSpec(
            name: "08_clipboard_fixed_sequential",
            size: CGSize(width: 764, height: 590),
            view: AnyView(
                HStack(alignment: .top, spacing: 14) {
                    ClipboardCompositeSnapshotView(viewModel: fixedCB, tokens: light, modifierState: ModifierHoldState(isCommandHeld: true), language: "zh-Hans")
                    SequentialPasteboardView(viewModel: fixedCB, tokens: light, language: "zh-Hans")
                }
            )
        ))

        // 9. Clipboard Card Strip + Filter Menu
        let cardVM = makeDemoClipboardVM()
        cardVM.viewMode = .card
        specs.append(UISnapshotSpec(
            name: "09_clipboard_card",
            size: ClipboardGeometry.cardStripSize,
            view: AnyView(ClipboardCardStripView(viewModel: cardVM, tokens: light, language: "zh-Hans", forceShowFilterMenu: true))
        ))

        // 10. Snippets Manager + 8-Component Placeholder Popover
        specs.append(UISnapshotSpec(
            name: "10_snippets_manager",
            size: CGSize(width: 780, height: 520),
            view: AnyView(SnippetsManagerView(viewModel: makeDemoSnippetsVM(), tokens: light, language: "zh-Hans", forceShowPlaceholderMenu: true))
        ))

        // 11. Aggregate Translate (Markdown)
        specs.append(UISnapshotSpec(
            name: "11_translate_markdown",
            size: CGSize(width: TranslateGeometry.width, height: 520),
            view: AnyView(TranslateWindowView(viewModel: makeDemoTranslateVM(), tokens: light, language: "zh-Hans"))
        ))

        // 12. GPT AI / DeepSeek Chat
        specs.append(UISnapshotSpec(
            name: "12_ai_chat_deepseek",
            size: SecondaryPanelGeometry.aiChatSize,
            view: AnyView(AIChatWindowView(viewModel: makeDemoAIChatVM(), tokens: dark, language: "en"))
        ))

        // 13. Oribar Notes
        specs.append(UISnapshotSpec(
            name: "13_notes_window",
            size: SecondaryPanelGeometry.notesSize,
            view: AnyView(NotesWindowView(viewModel: makeDemoNotesVM(), tokens: light, language: "en"))
        ))

        // 14. Calculator & 150-Currency Converter
        specs.append(UISnapshotSpec(
            name: "14_calculator_currency",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makeCalculatorLauncherVM(), settingsStore: demoSettings(language: "zh-Hans"), tokens: light))
        ))

        // 15. DevTools JSON Formatter
        specs.append(UISnapshotSpec(
            name: "15_devtools_json",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makeDevToolsLauncherVM(), settingsStore: demoSettings(language: "en"), tokens: light))
        ))

        // 16. System Commands & Terminal Execution
        specs.append(UISnapshotSpec(
            name: "16_system_commands_terminal",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(
                viewModel: makeTerminalLauncherVM(),
                settingsStore: demoSettings(language: "en"),
                tokens: light,
                inlinePanelOverride: .terminal
            ))
        ))

        // 17. Direct Links Hotlist, Bookmarks & Tabs
        specs.append(UISnapshotSpec(
            name: "17_directlinks_bookmarks",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makeDirectLinksLauncherVM(), settingsStore: demoSettings(language: "zh-Hans"), tokens: light))
        ))

        // 18. Window Management 33-Preset Grid
        specs.append(UISnapshotSpec(
            name: "18_window_management_grid",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(
                viewModel: makeWindowMgmtLauncherVM(),
                settingsStore: demoSettings(language: "en"),
                tokens: light,
                inlinePanelOverride: .windowManagement
            ))
        ))

        // 19. Screenshot Overlay, Magnifier, Highlighter & Mosaic Toolbar
        specs.append(UISnapshotSpec(
            name: "19_screenshot_overlay_toolbar",
            size: CGSize(width: 960, height: 600),
            view: AnyView(ScreenshotOverlayView(viewModel: makeDemoCaptureVM(), tokens: light, showLoupe: true))
        ))

        // 20. Background Removal Split Comparison
        let bgRemoveVM = makeDemoCaptureVM()
        bgRemoveVM.activeTool = .removeBackground
        specs.append(UISnapshotSpec(
            name: "20_screenshot_remove_bg",
            size: CGSize(width: 680, height: 480),
            view: AnyView(BackgroundRemovalCompareView(viewModel: bgRemoveVM, tokens: light))
        ))

        // 21. Clothesline & Drag Shelf & Pin
        specs.append(UISnapshotSpec(
            name: "21_clothesline_drag_shelf",
            size: CGSize(width: 820, height: 340),
            view: AnyView(
                VStack(spacing: 14) {
                    ClotheslineShelfView(items: makeDemoCaptureVM().shelfItems, ropeStyle: .classic, tokens: light)
                    HStack(spacing: 24) {
                        DragShelfView(viewModel: makeDemoCaptureVM(), mode: .regular, tokens: light)
                        PinImageWindowView(title: "Oribar Release Notes.png", image: makeReleaseNotesDemoImage())
                    }
                }
                .padding(12)
                .background(OribarStudioBackdrop(showOrigamiFacets: true))
            )
        ))

        // 22. OCR / QR & Screenshot Translate
        specs.append(UISnapshotSpec(
            name: "22_ocr_screenshot_translate",
            size: CGSize(width: 560, height: 720),
            view: AnyView(
                VStack(spacing: 14) {
                    OCRResultPopoverView(viewModel: makeDemoCaptureVM(), tokens: light, language: "zh-Hans")
                    ScreenshotTranslateOverlayView(viewModel: makeDemoCaptureVM(), tokens: light, language: "zh-Hans")
                }
            )
        ))

        // 23. Screen & GIF Recorder Control
        specs.append(UISnapshotSpec(
            name: "23_screen_gif_recorder",
            size: CGSize(width: 340, height: 420),
            view: AnyView(
                ScreenRecorderControlView(viewModel: makeDemoCaptureVM(), tokens: light, language: "zh-Hans")
                    .padding(20)
                    .background(OribarStudioBackdrop(showOrigamiFacets: true))
            )
        ))

        // 24. Settings Appearance (9 Classic + 9 Glass) & Extensions
        specs.append(UISnapshotSpec(
            name: "24_settings_appearance",
            size: SecondaryPanelGeometry.settingsSize,
            view: AnyView(SettingsRootView(
                settingsStore: demoSettings(language: "zh-Hans"),
                themeManager: ThemeManager(settingsStore: demoSettings(language: "zh-Hans")),
                initialTab: .appearance,
                usageStats: makeDemoUsageStats(),
                usageMilestone: 100
            ))
        ))

        specs.append(UISnapshotSpec(
            name: "25_settings_extensions_finder",
            size: SecondaryPanelGeometry.settingsSize,
            view: AnyView(SettingsRootView(
                settingsStore: demoSettings(language: "zh-Hans"),
                themeManager: ThemeManager(settingsStore: demoSettings(language: "zh-Hans")),
                initialTab: .extensions,
                initialExtensionDetail: .finderMenu
            ))
        ))

        // 26. Menu Bar Popover & Theme Showcase (Dark / Glass / Beige / Green Gradient)
        specs.append(UISnapshotSpec(
            name: "26_menubar_popover",
            size: CGSize(width: 280, height: 462),
            view: AnyView(MenuBarPopoverView(tokens: light, settings: demoSettings(language: "en").snapshot, milestone: 100).padding(6))
        ))

        specs.append(UISnapshotSpec(
            name: "27_theme_dark",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makePinyinSearchLauncherVM(), settingsStore: demoSettings(language: "en"), tokens: dark))
        ))

        specs.append(UISnapshotSpec(
            name: "28_theme_glass",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makePinyinSearchLauncherVM(), settingsStore: demoSettings(language: "zh-Hans"), tokens: glass))
        ))

        specs.append(UISnapshotSpec(
            name: "29_theme_beige_comfort",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makePinyinSearchLauncherVM(), settingsStore: demoSettings(language: "zh-Hans"), tokens: beige))
        ))

        specs.append(UISnapshotSpec(
            name: "30_theme_green_gradient",
            size: LauncherGeometry.mainSize,
            view: AnyView(LauncherRootView(viewModel: makePinyinSearchLauncherVM(), settingsStore: demoSettings(language: "zh-Hans"), tokens: greenGrad))
        ))

        // 31. Onboarding Welcome (Oribar Brand)
        let onboardingSnap = demoSettings(language: "en").snapshot
        specs.append(UISnapshotSpec(
            name: "31_onboarding_welcome",
            size: SecondaryPanelGeometry.onboardingSize,
            view: AnyView(OnboardingWizardView(
                tokens: light,
                launchHotkey: onboardingSnap.launchHotkey,
                preferredLanguage: onboardingSnap.preferredLanguage,
                appIconVariant: onboardingSnap.appIconVariant
            ))
        ))

        // 32. Settings Usage & About (Oribar Prism Card)
        specs.append(UISnapshotSpec(
            name: "32_settings_about",
            size: SecondaryPanelGeometry.settingsSize,
            view: AnyView(SettingsRootView(
                settingsStore: demoSettings(language: "zh-Hans"),
                themeManager: ThemeManager(settingsStore: demoSettings(language: "zh-Hans")),
                initialTab: .about,
                usageStats: makeDemoUsageStats(),
                usageMilestone: 100
            ))
        ))

        // 33. Local Encrypted Vault — Locked (Titles Visible + 14-Day Mandatory Password Banner)
        let lockedVaultVM = makeDemoVaultVM(unlocked: false, mandatoryExpired: true)
        specs.append(UISnapshotSpec(
            name: "33_vault_locked_14d",
            size: SecondaryPanelGeometry.vaultSize,
            view: AnyView(VaultWindowView(viewModel: lockedVaultVM, tokens: light, language: "zh-Hans"))
        ))

        // 34. Local Encrypted Vault — Unlocked Detail View
        let unlockedVaultVM = makeDemoVaultVM(unlocked: true, mandatoryExpired: false)
        specs.append(UISnapshotSpec(
            name: "34_vault_unlocked",
            size: SecondaryPanelGeometry.vaultSize,
            view: AnyView(VaultWindowView(viewModel: unlockedVaultVM, tokens: light, language: "zh-Hans"))
        ))

        return specs
    }

    private func makeDemoVaultVM(unlocked: Bool, mandatoryExpired: Bool) -> VaultViewModel {
        let vm = VaultViewModel(settingsStore: demoSettings(language: "zh-Hans"))
        let sampleSummaries: [VaultItemSummary] = [
            VaultItemSummary(id: "demo-1", kind: .apiKey, title: "DeepSeek Production API", subtitle: "api.deepseek.com", tags: ["ai", "prod"], isPinned: true, hasSecondaryAccount: true),
            VaultItemSummary(id: "demo-2", kind: .login, title: "GitHub 个人开发账号", subtitle: "github.com", tags: ["dev"], hasSecondaryAccount: true),
            VaultItemSummary(id: "demo-3", kind: .server, title: "Staging Edge Node", subtitle: "root@edge-west", tags: ["ops", "ssh"], hasSecondaryAccount: true),
            VaultItemSummary(id: "demo-4", kind: .cardAndID, title: "个人银行卡备忘", subtitle: "•••• 8842", tags: ["finance"], hasSecondaryAccount: true),
            VaultItemSummary(id: "demo-5", kind: .secureNote, title: "服务器恢复备忘", subtitle: "Encrypted note", tags: ["backup"])
        ]
        vm.summaries = sampleSummaries
        vm.selectedItemID = "demo-1"
        vm.status = VaultStatusSnapshot(
            phase: unlocked ? .unlocked : .locked,
            touchIDHardwareAvailable: true,
            touchIDEnabled: true,
            requiresMandatoryMasterPassword: mandatoryExpired,
            mandatoryPasswordIntervalDays: 14,
            daysSinceLastMasterPassword: mandatoryExpired ? 14 : 3,
            daysUntilMandatoryPassword: mandatoryExpired ? 0 : 11,
            lastMasterPasswordVerifiedAt: Date().addingTimeInterval(mandatoryExpired ? -14 * 86_400 : -3 * 86_400),
            itemCount: sampleSummaries.count
        )
        if unlocked {
            vm.decryptedItem = VaultItem(
                summary: sampleSummaries[0],
                payload: VaultSecretPayload(
                    username: "alex@example.com",
                    primarySecret: "demo-vault-api-token-placeholder",
                    url: "https://api.deepseek.com/v1",
                    notes: "仅本地 AES-256-GCM 加密保存，不跨设备同步。"
                )
            )
        }
        return vm
    }

    // MARK: - Deterministic Demo Fixtures

    private func demoSettings(language: String, minimal: Bool = false) -> SettingsStore {
        let key = "\(language)-\(minimal)"
        if let cached = demoStores[key] {
            return cached
        }
        let dir = demoRootDirectory.appendingPathComponent(key, isDirectory: true)
        let isolatedDefaults = InMemoryUserDefaults()
        let store = SettingsStore(userDefaults: isolatedDefaults, applicationSupportDirectory: dir)
        store.update {
            $0.preferredLanguage = language
            $0.minimalMode = minimal
        }
        demoStores[key] = store
        return store
    }

    private func makeEmptyLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "zzzznonexistent"
        vm.items = []
        return vm
    }

    private func makePinyinSearchLauncherVM(language: String = "zh-Hans") -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "wyy"
        vm.searchMode = .appsFirst
        let isZh = OribarL10n.isChinese(language)

        let wyy = SearchItem(
            id: "app-netease",
            title: isZh ? "网易云音乐" : "NetEase Music",
            subtitle: "/Applications/NeteaseMusic.app",
            category: .app,
            iconName: "music.note.list",
            filePath: "/Applications/NeteaseMusic.app",
            matchRanges: [MatchRange(location: 0, length: isZh ? 3 : 0)],
            actions: [
                ActionItem(id: "open", kind: .open, title: OribarL10n.pick(en: "Open", zh: "打开", language: language), iconName: "arrow.up.forward.app.fill", isPrimary: true),
                ActionItem(id: "newDoc", kind: .newDocument, title: OribarL10n.pick(en: "New Document", zh: "新建文档", language: language), iconName: "doc.badge.plus"),
                ActionItem(id: "copy", kind: .copy, title: OribarL10n.pick(en: "Copy", zh: "拷贝", language: language), iconName: "doc.on.doc"),
                ActionItem(id: "finder", kind: .showInFinder, title: OribarL10n.pick(en: "Show in Finder", zh: "在访达中显示", language: language), iconName: "folder"),
                ActionItem(id: "info", kind: .getInfo, title: OribarL10n.pick(en: "Get Info", zh: "显示简介", language: language), iconName: "info.circle")
            ],
            preview: .metadata(
                title: isZh ? "网易云音乐" : "NetEase Music",
                subtitle: isZh ? "音乐 · 218.4 MB" : "Music · 218.4 MB",
                iconPath: nil,
                rows: [
                    MetadataRow(label: OribarL10n.pick(en: "Path", zh: "文件路径", language: language), value: "/Applications/NeteaseMusic.app"),
                    MetadataRow(label: OribarL10n.pick(en: "Version", zh: "应用版本", language: language), value: "3.0.8"),
                    MetadataRow(label: OribarL10n.pick(en: "Created", zh: "创建时间", language: language), value: "2026/08/18 15:57"),
                    MetadataRow(label: OribarL10n.pick(en: "Last Opened", zh: "上次打开时间", language: language), value: "2026/12/13 09:16")
                ]
            )
        )
        let youdaoDict = SearchItem(
            id: "app-youdao-dict",
            title: isZh ? "网易有道词典" : "Youdao Dictionary",
            subtitle: "/Applications/YoudaoDict.app",
            category: .app,
            iconName: "character.book.closed.fill",
            supportsSecondaryMode: true,
            alias: "wyy",
            actions: wyy.actions
        )
        let webPreview = SearchItem(
            id: "app-web-preview",
            title: isZh ? "网页预览工具" : "Web Preview",
            subtitle: "/Applications/Utilities/WebPreview.app",
            category: .app,
            iconName: "safari.fill",
            supportsSecondaryMode: true,
            alias: "wyy",
            actions: wyy.actions
        )
        let doc = SearchItem(
            id: "doc-plan",
            title: isZh ? "wyy_文档设计规范.md" : "wyy_UI_Spec.md",
            subtitle: "~/Desktop/Workspace",
            category: .file,
            iconName: "doc.richtext",
            filePath: "~/Desktop/Workspace/wyy_UI_Spec.md",
            actions: DefaultLauncherSearchService.defaultActions(isDirectory: false)
        )
        let web = SearchItem(
            id: "web-bd",
            title: isZh ? "使用百度搜索 \"wyy\"" : "Search Google for \"wyy\"",
            subtitle: isZh ? "https://www.baidu.com/s?wd=wyy" : "https://www.google.com/search?q=wyy",
            category: .webSuggestion,
            iconName: "magnifyingglass.circle.fill",
            actions: [
                ActionItem(id: "openLink", kind: .openLink, title: OribarL10n.pick(en: "Open Link", zh: "打开链接", language: language), iconName: "safari", isPrimary: true),
                ActionItem(id: "copyLink", kind: .copyLink, title: OribarL10n.pick(en: "Copy Link", zh: "复制链接", language: language), iconName: "link")
            ]
        )

        vm.items = [wyy, youdaoDict, webPreview, doc, web]
        return vm
    }

    private func makeFilePreviewLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "oribar zip"
        let zipItem = SearchItem(
            id: "file-zip",
            title: "Oribar-v1.0-Assets.zip",
            subtitle: "~/Desktop/Archive",
            category: .file,
            iconName: "doc.zipper",
            filePath: "~/Desktop/Archive/Oribar-v1.0-Assets.zip",
            supportsSecondaryMode: true,
            actions: DefaultLauncherSearchService.defaultActions(isDirectory: false),
            preview: .archiveTree(
                path: "~/Desktop/Archive/Oribar-v1.0-Assets.zip",
                nodes: [
                    PreviewTreeNode(id: "1", name: "Resources", isDirectory: true, children: [
                        PreviewTreeNode(id: "1a", name: "Layout.json", isDirectory: false, sizeBytes: 12_400),
                        PreviewTreeNode(id: "1b", name: "PinyinDuoyinzi.plist", isDirectory: false, sizeBytes: 18_900),
                        PreviewTreeNode(id: "1c", name: "LiquidGlass.metallib", isDirectory: false, sizeBytes: 245_000)
                    ]),
                    PreviewTreeNode(id: "2", name: "README.md", isDirectory: false, sizeBytes: 4_820),
                    PreviewTreeNode(id: "3", name: "Oribar.app", isDirectory: true, children: [
                        PreviewTreeNode(id: "3a", name: "Info.plist", isDirectory: false, sizeBytes: 3_100)
                    ])
                ]
            )
        )
        let mdItem = SearchItem(
            id: "file-md",
            title: "DESIGN_NOTES.md",
            subtitle: "~/Projects/Oribar/docs",
            category: .file,
            iconName: "doc.text",
            actions: DefaultLauncherSearchService.defaultActions(isDirectory: false)
        )
        vm.items = [zipItem, mdItem]
        return vm
    }

    private func makeFileNavigationLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "~/Desktop/Oribar/"
        vm.inlineFilePath = NSHomeDirectory() + "/Desktop/Oribar"
        vm.items = [
            SearchItem(
                id: "nav-1",
                title: "Sources",
                subtitle: "~/Desktop/Oribar",
                category: .folder,
                iconName: "folder.fill",
                filePath: NSHomeDirectory() + "/Desktop/Oribar/Sources",
                supportsSecondaryMode: true,
                actions: DefaultLauncherSearchService.defaultActions(isDirectory: true),
                preview: .folderTree(path: "Sources", nodes: [
                    PreviewTreeNode(id: "s1", name: "OribarCore", isDirectory: true),
                    PreviewTreeNode(id: "s2", name: "OribarUI", isDirectory: true),
                    PreviewTreeNode(id: "s3", name: "OribarSearch", isDirectory: true),
                    PreviewTreeNode(id: "s4", name: "OribarClipboard", isDirectory: true)
                ])
            ),
            SearchItem(
                id: "nav-2",
                title: "Package.swift",
                subtitle: "~/Desktop/Oribar",
                category: .file,
                iconName: "swift",
                actions: DefaultLauncherSearchService.defaultActions(isDirectory: false)
            )
        ]
        return vm
    }

    private func makeCalculatorLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "100 usd > cny"
        vm.items = [
            SearchItem(
                id: "calc-1",
                title: "¥724.65 CNY",
                subtitle: "100 USD → CNY · Rate 7.2465",
                category: .currency,
                iconName: "dollarsign.arrow.circlepath",
                actions: [
                    ActionItem(id: "copyRes", kind: .copyResult, title: "复制结果", iconName: "doc.on.doc", isPrimary: true),
                    ActionItem(id: "copyExpr", kind: .copyExpression, title: "复制算式", iconName: "equal.square")
                ],
                preview: .calculator(
                    expression: "100 USD → CNY",
                    result: "¥724.65",
                    uppercaseChinese: "柒佰贰拾肆元陆角伍分"
                )
            ),
            SearchItem(
                id: "calc-2",
                title: "2,880",
                subtitle: "1,000 * 2.5 + 380",
                category: .calculator,
                iconName: "equal.square.fill"
            )
        ]
        return vm
    }

    private func makeDevToolsLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "json"
        let sampleJSON = """
        {
          "app": "Oribar",
          "version": "1.0.0",
          "build": 100,
          "features": ["Pinyin", "Clipboard", "LiquidGlass", "Capture"]
        }
        """
        vm.items = [
            SearchItem(
                id: "dev-json",
                title: "JSON Formatter & Validator",
                subtitle: "Pretty-print, minify, sort keys",
                category: .devTool,
                iconName: "curlybraces",
                actions: [ActionItem(id: "copy", kind: .copy, title: "Copy JSON", iconName: "doc.on.doc", isPrimary: true)],
                preview: .json(raw: sampleJSON, formatted: sampleJSON)
            ),
            SearchItem(
                id: "dev-ip",
                title: "192.168.1.42 · IP Lookup",
                subtitle: "Local & Public IPv4/IPv6 + GeoIP",
                category: .devTool,
                iconName: "network"
            ),
            SearchItem(
                id: "dev-uts",
                title: "1797141845 · Unix Timestamp",
                subtitle: "2026-12-13T15:44:05Z",
                category: .devTool,
                iconName: "clock.badge.checkmark"
            )
        ]
        return vm
    }

    private func makeTerminalLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "> swift test --scratch-path .build-ui"
        vm.terminalCommand = "swift test --scratch-path .build-ui"
        vm.terminalOutput = """
        $ swift test --scratch-path .build-ui
        Building for debugging...
        Test Suite 'OribarCoreTests' passed (28/28 tests in 0.14s).
        """
        return vm
    }

    private func makeDirectLinksLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "bd "
        vm.activeExtensionTitle = "bd"
        vm.items = [
            SearchItem(
                id: "dl-baidu",
                title: "百度搜索",
                subtitle: "https://www.baidu.com/s?wd={query}",
                category: .directLink,
                iconName: "globe",
                supportsSecondaryMode: true,
                actions: [
                    ActionItem(id: "openLink", kind: .openLink, title: "打开链接", iconName: "safari", isPrimary: true),
                    ActionItem(id: "copyLink", kind: .copyLink, title: "复制链接", iconName: "link")
                ],
                preview: .hotList(
                    source: "百度热搜榜",
                    items: [
                        HotListEntry(rank: 1, title: "macOS 26 Liquid Glass 设计语言解析", tag: "热"),
                        HotListEntry(rank: 2, title: "Swift 6 并发与原生桌面效率工具实战", tag: "新"),
                        HotListEntry(rank: 3, title: "Oribar（折羽）v1.0 窗口管理与剪贴板升级", tag: "热"),
                        HotListEntry(rank: 4, title: "本地多音字拼音首字母极速索引原理"),
                        HotListEntry(rank: 5, title: "Vision OCR 与智能抠图实测对比")
                    ],
                    isLive: true
                )
            ),
            SearchItem(
                id: "bm-github",
                title: "Oribar Repository · Safari Bookmark",
                subtitle: "https://github.com/wytoumao/oribar",
                category: .bookmark,
                iconName: "bookmark.fill"
            )
        ]
        return vm
    }

    private func makeWindowMgmtLauncherVM() -> LauncherViewModel {
        let vm = LauncherViewModel()
        vm.queryText = "window"
        return vm
    }

    private func makeDemoClipboardVM(language: String = "zh-Hans") -> ClipboardViewModel {
        let vm = ClipboardViewModel()
        let isZh = OribarL10n.isChinese(language)
        vm.groups = [
            ClipboardGroupDTO(id: "g1", name: isZh ? "剪贴板" : "Clipboard", colorHex: "#FF9500"),
            ClipboardGroupDTO(id: "g2", name: isZh ? "常用代码" : "Snippets", colorHex: "#34C759"),
            ClipboardGroupDTO(id: "g3", name: isZh ? "回复模版" : "Templates", colorHex: "#FF3B30")
        ]
        vm.items = [
            ClipboardEntryDTO(
                id: "c1",
                kind: .text,
                text: "《红楼梦》，别名《石头记》，中国古典四大名著之一。其通行本共120回。",
                sourceAppName: "Google Chrome",
                isPinned: true
            ),
            ClipboardEntryDTO(
                id: "c2",
                kind: .color,
                text: "#06B6D4",
                sourceAppName: "Color Picker",
                colorHex: "#06B6D4"
            ),
            ClipboardEntryDTO(
                id: "c3",
                kind: .text,
                text: "h1 { font-weight: 300; font-size: 1.8em; margin-top: 0; }",
                sourceAppName: "Sublime Text",
                groupID: "g2"
            ),
            ClipboardEntryDTO(
                id: "c4",
                kind: .image,
                text: "Oribar_Logo_1024.png",
                sourceAppName: "Screenshot"
            ),
            ClipboardEntryDTO(
                id: "c5",
                kind: .file,
                text: "Oribar_v1.0.0.dmg",
                sourceAppName: "Finder"
            ),
            ClipboardEntryDTO(
                id: "c6",
                kind: .link,
                text: "https://github.com/wytoumao/oribar",
                sourceAppName: "Safari"
            )
        ]
        vm.focusedItemID = "c1"
        vm.selectedItemIDs = ["c1"]
        vm.sequentialQueue = [
            ClipboardEntryDTO(id: "sq1", kind: .text, text: isZh ? "第一条复制项（A 行）" : "First copied item (Row A)"),
            ClipboardEntryDTO(id: "sq2", kind: .text, text: isZh ? "第二条复制项（B 行）" : "Second copied item (Row B)"),
            ClipboardEntryDTO(id: "sq3", kind: .text, text: isZh ? "第三条复制项（C 行）" : "Third copied item (Row C)")
        ]
        return vm
    }

    private func makeDemoSnippetsVM() -> SnippetsViewModel {
        let vm = SnippetsViewModel()
        vm.groups = [
            SnippetGroupDTO(id: "all", name: "All Snippets", colorHex: "#0284C7"),
            SnippetGroupDTO(id: "code", name: "Code", colorHex: "#34C759"),
            SnippetGroupDTO(id: "reply", name: "Templates", colorHex: "#FF3B30")
        ]
        vm.selectedGroupID = "all"
        vm.snippets = [
            SnippetEntryDTO(
                id: "sn1",
                title: "Bug Triage Report",
                content: "Date: {date:yyyy-MM-dd} {time:HH:mm}\nReporter: {input:Name}\nPriority: {dropdown:P0|P1|P2}\nClipboard Context:\n{clipboard}\n{cursor}",
                keyword: ";bug",
                groupID: "reply",
                category: .text
            ),
            SnippetEntryDTO(
                id: "sn2",
                title: "SwiftUI Preview Boilerplate",
                content: "struct PreviewCard: View {\n    var body: some View { Text(\"Hello\") }\n}",
                keyword: ";swview",
                groupID: "code",
                category: .code
            ),
            SnippetEntryDTO(
                id: "sn3",
                title: "Clean DerivedData (Bash)",
                content: "rm -rf ~/Library/Developer/Xcode/DerivedData/*",
                keyword: ";cleandd",
                groupID: "code",
                category: .script,
                scriptLanguage: .bash,
                outputMode: .notification
            )
        ]
        vm.selectedSnippetID = "sn1"
        return vm
    }

    private func makeDemoTranslateVM() -> TranslateViewModel {
        let vm = TranslateViewModel()
        vm.sourceText = "happy"
        vm.sourceLanguage = "English"
        vm.targetLanguage = "Simplified Chinese"
        vm.results = [
            TranslateResultCardDTO(
                serviceIdentifier: "aiDictionary",
                engineName: "AI 单词翻译",
                iconSymbol: "sparkles",
                accentHex: "#10A37F",
                markdownOrText: """
                **美式音标:** /ˈhæpi/
                **英式音标:** /ˈhæpi/

                ## 中文释义
                1. **形容词:** 快乐的，幸福的
                  - 例句: She felt happy when she received the good news.
                  (当她收到好消息时，她感到很快乐。)
                2. **形容词:** 乐意的，高兴的
                  - 例句: I would be happy to help you with your project.
                """
            ),
            TranslateResultCardDTO(
                serviceIdentifier: "deepL",
                engineName: "DeepL",
                iconSymbol: "d.square.fill",
                accentHex: "#0F2B46",
                markdownOrText: "快乐的；幸福的；令人满意的"
            ),
            TranslateResultCardDTO(
                serviceIdentifier: "youdao",
                engineName: "有道翻译",
                iconSymbol: "book.closed.fill",
                accentHex: "#E60012",
                markdownOrText: "adj. 幸福的；高兴的；巧妙的"
            )
        ]
        return vm
    }

    private func makeDemoAIChatVM() -> AIChatViewModel {
        let vm = AIChatViewModel()
        vm.providerConfig.apiKey = "sk-demo-configured"
        vm.selectModel("deepseek-reasoner")
        vm.selectedRoleID = "coder"
        vm.messages = [
            AIChatMessageDTO(role: .user, content: "Write a concise SwiftUI floating non-activating panel initializer."),
            AIChatMessageDTO(
                id: "ai-reply-1",
                role: .assistant,
                content: """
                Use `NSPanel` with `.nonactivatingPanel` and `.popUpMenu` window level (`101`):

                ```swift
                let panel = NSPanel(
                    contentRect: frame,
                    styleMask: [.nonactivatingPanel, .borderless],
                    backing: .buffered, defer: false
                )
                panel.level = .popUpMenu
                ```
                """,
                reasoningContent: "Checked macOS AppKit window levels: NSPopUpMenuWindowLevel equals 101, floating cleanly above full-screen spaces without activating the owning process."
            )
        ]
        vm.expandedReasoningIDs = ["ai-reply-1"]
        return vm
    }

    private func makeDemoNotesVM() -> NotesViewModel {
        let vm = NotesViewModel()
        vm.notes = [
            NoteEntryDTO(
                id: "n1",
                title: "Oribar v1.0.0 Launch Checklist",
                markdownBody: "# Oribar（折羽）v1.0.0 Launch Checklist\n\n- [x] Verify **Liquid Glass** corner radii (`18 pt`)\n- [x] Validate `33` Window Management presets\n- [ ] Capture 2x Retina snapshots via `--self-test-capture`",
                isPinned: true
            ),
            NoteEntryDTO(
                id: "n2",
                title: "Pinyin Polyphone Notes",
                markdownBody: "重庆 (`cq`/`zq`), 银行 (`yh`/`yx`), 音乐 (`yy`/`yl`)."
            )
        ]
        vm.selectedNoteID = "n1"
        return vm
    }

    private func makeDemoCaptureVM() -> CaptureSessionViewModel {
        let vm = CaptureSessionViewModel()
        vm.activeTool = .highlighter
        vm.cursorPoint = CGPoint(x: 728, y: 260)
        vm.annotations = [
            AnnotationShapeDTO(
                tool: .highlighter,
                rect: CGRect(x: 90, y: 112, width: 340, height: 64),
                colorHex: "#FF3B30",
                highlighterVariant: .textSnap
            ),
            AnnotationShapeDTO(
                tool: .mosaic,
                rect: CGRect(x: 90, y: 205, width: 160, height: 42),
                mosaicVariant: .dotPattern
            ),
            AnnotationShapeDTO(
                tool: .counter,
                startPoint: CGPoint(x: 72, y: 144),
                colorHex: "#0088FE",
                counterNumber: 1
            )
        ]
        vm.ocrBlocks = [
            OCRBoundingTextBlock(normalizedRect: .zero, text: "Oribar Capture · OCR & QR", translatedText: "Oribar 截图 · 文字识别与二维码"),
            OCRBoundingTextBlock(normalizedRect: .zero, text: "Instant translation with AI Dictionary", translatedText: "支持 AI 单词翻译与即时划词")
        ]
        vm.ocrRecognizedText = "Oribar Capture · OCR & QR\nInstant translation with AI Dictionary"
        vm.shelfItems = [
            ShelfItemDTO(title: "Launcher.png", thumbnailData: makeDemoThumbnailPNG(kind: .launcher)),
            ShelfItemDTO(title: "Clipboard.png", thumbnailData: makeDemoThumbnailPNG(kind: .clipboard)),
            ShelfItemDTO(title: "Settings.png", thumbnailData: makeDemoThumbnailPNG(kind: .settings)),
            ShelfItemDTO(title: "Highlighter.png", thumbnailData: makeDemoThumbnailPNG(kind: .highlighter))
        ]
        return vm
    }

    private enum DemoThumbKind {
        case launcher
        case clipboard
        case settings
        case highlighter
    }

    private func makeDemoThumbnailPNG(kind: DemoThumbKind) -> Data? {
        let thumbView: AnyView = {
            switch kind {
            case .launcher:
                return AnyView(
                    ZStack {
                        OribarStudioBackdrop(showOrigamiFacets: true)
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.92))
                                .frame(height: 12)
                                .overlay(
                                    HStack(spacing: 4) {
                                        Circle().fill(Color(hex: "#0284C7")).frame(width: 6, height: 6)
                                        RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.25)).frame(width: 56, height: 4)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 5)
                                )
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color(hex: "#0284C7"))
                                .frame(height: 14)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.85)).frame(width: 64, height: 4).padding(.leading, 6),
                                    alignment: .leading
                                )
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.76))
                                .frame(height: 12)
                        }
                        .padding(10)
                    }
                    .frame(width: 112, height: 50)
                )
            case .clipboard:
                return AnyView(
                    ZStack {
                        LinearGradient(colors: [Color(hex: "#E0F2FE"), Color(hex: "#CCFBF1")], startPoint: .topLeading, endPoint: .bottomTrailing)
                        HStack(spacing: 5) {
                            ForEach(0..<3, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.white)
                                    .overlay(
                                        VStack(alignment: .leading, spacing: 4) {
                                            Circle()
                                                .fill(i == 0 ? Color(hex: "#0284C7") : (i == 1 ? Color(hex: "#06B6D4") : Color(hex: "#10B981")))
                                                .frame(width: 7, height: 7)
                                            RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.22)).frame(height: 3)
                                            RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.14)).frame(width: 18, height: 3)
                                        }
                                        .padding(5),
                                        alignment: .topLeading
                                    )
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 112, height: 50)
                )
            case .settings:
                return AnyView(
                    ZStack {
                        Color(hex: "#F1F5F9")
                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 4).fill(Color(hex: "#0284C7")).frame(width: 24, height: 14)
                                RoundedRectangle(cornerRadius: 4).fill(Color(hex: "#0F172A")).frame(width: 24, height: 14)
                                RoundedRectangle(cornerRadius: 4).fill(Color(hex: "#BAE6FD")).frame(width: 24, height: 14)
                            }
                            HStack(spacing: 12) {
                                Capsule().fill(Color(hex: "#0284C7")).frame(width: 26, height: 12)
                                    .overlay(Circle().fill(.white).frame(width: 8, height: 8).padding(.trailing, 2), alignment: .trailing)
                                Capsule().fill(Color(hex: "#06B6D4")).frame(width: 26, height: 12)
                                    .overlay(Circle().fill(.white).frame(width: 8, height: 8).padding(.trailing, 2), alignment: .trailing)
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 112, height: 50)
                )
            case .highlighter:
                return AnyView(
                    ZStack {
                        OribarStudioBackdrop(variant: 1, showOrigamiFacets: true)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.95))
                            .frame(width: 86, height: 34)
                            .overlay(
                                HStack(spacing: 5) {
                                    Circle().fill(Color(hex: "#0284C7")).frame(width: 12, height: 12)
                                        .overlay(Text("1").font(.system(size: 7, weight: .bold)).foregroundColor(.white))
                                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: "#FF3B30").opacity(0.45)).frame(width: 52, height: 12)
                                        .overlay(Rectangle().stroke(Color(hex: "#FF3B30"), lineWidth: 1))
                                }
                            )
                    }
                    .frame(width: 112, height: 50)
                )
            }
        }()

        let renderer = ImageRenderer(content: thumbView)
        renderer.scale = 2.0
        renderer.colorMode = .nonLinear
        renderer.proposedSize = ProposedViewSize(width: 112, height: 50)
        guard let cg = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    private func makeReleaseNotesDemoImage() -> NSImage? {
        let size = CGSize(width: 248, height: 148)
        let card = ZStack {
            OribarStudioBackdrop(showOrigamiFacets: true)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.95))
                .padding(14)
                .overlay(
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            OribarBrandIcon(size: 20, variant: 0, showShadow: false)
                            Text("Oribar 1.0 Release")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color(hex: "#0F172A"))
                        }
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(hex: "#06B6D4").opacity(0.18))
                            .frame(height: 16)
                            .overlay(
                                HStack(spacing: 4) {
                                    Circle().fill(Color(hex: "#10B981")).frame(width: 5, height: 5)
                                    Text("Origami Identity · Liquid Glass")
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundColor(Color(hex: "#0284C7"))
                                }
                                .padding(.horizontal, 6),
                                alignment: .leading
                            )
                        RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.14)).frame(width: 150, height: 5)
                        RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.10)).frame(width: 116, height: 5)
                    }
                    .padding(24),
                    alignment: .topLeading
                )
        }
        .frame(width: size.width, height: size.height)

        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        renderer.colorMode = .nonLinear
        renderer.proposedSize = ProposedViewSize(size)
        guard let cg = renderer.cgImage else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: size.width, height: size.height))
    }

    private func makeDemoUsageStats() -> [DailyUsageStat] {
        var stats: [DailyUsageStat] = []
        let cal = Calendar(identifier: .gregorian)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        for offset in 0..<140 {
            let d = cal.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            stats.append(DailyUsageStat(date: df.string(from: d), counts: [.launcher: (offset % 7) + 1]))
        }
        return stats
    }
}
