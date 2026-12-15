import AppKit
import Combine
import Foundation
import OribarCore
import SwiftUI

/// Central UI coordinator for `OribarUI` managing all window controllers, hotkeys, URL routes,
/// menu bar status item, and deterministic 2x Retina offscreen snapshot capture.
@MainActor
public final class OribarUICoordinator: SelfTestCaptureProviding {
    public let themeManager: ThemeManager
    public let settingsStore: SettingsStore
    public let hotkeyManager: GlobalHotkeyManager
    public let urlRouter: URLSchemeRouter

    public let launcherViewModel: LauncherViewModel
    public let clipboardViewModel: ClipboardViewModel
    public let snippetsViewModel: SnippetsViewModel
    public let translateViewModel: TranslateViewModel
    public let aiChatViewModel: AIChatViewModel
    public let notesViewModel: NotesViewModel
    public let vaultViewModel: VaultViewModel
    public let captureViewModel: CaptureSessionViewModel

    public let launcherController: LauncherPanelController
    public let clipboardController: ClipboardWindowController
    public let snippetsController: SnippetsWindowController
    public let translateController: TranslateWindowController
    public let aiChatController: AIChatWindowController
    public let notesController: NotesWindowController
    public let vaultController: VaultWindowController
    public let settingsController: SettingsWindowController
    public let menuBarController: MenuBarController
    public let onboardingController: OnboardingWindowController
    public let dragShelfController: DragShelfWindowController
    public let pinImageController: PinImageWindowController
    public let snapshotRunner: LauncherSelfTestCaptureRunner
    public var onOpenRecorder: ((RecordingOutputFormat) -> Void)?

    private lazy var toastHUDController = ToastHUDController(themeManager: themeManager)
    private var cancellables: Set<AnyCancellable> = []

    public init(
        themeManager: ThemeManager = .shared,
        settingsStore: SettingsStore = .shared,
        hotkeyManager: GlobalHotkeyManager = .shared,
        urlRouter: URLSchemeRouter = URLSchemeRouter()
    ) {
        self.themeManager = themeManager
        self.settingsStore = settingsStore
        self.hotkeyManager = hotkeyManager
        self.urlRouter = urlRouter

        self.launcherViewModel = LauncherViewModel(settingsStore: settingsStore)
        self.clipboardViewModel = ClipboardViewModel(settingsStore: settingsStore)
        self.snippetsViewModel = SnippetsViewModel()
        self.translateViewModel = TranslateViewModel()
        self.aiChatViewModel = AIChatViewModel()
        self.notesViewModel = NotesViewModel()
        self.vaultViewModel = VaultViewModel(settingsStore: settingsStore)
        self.captureViewModel = CaptureSessionViewModel()

        self.launcherController = LauncherPanelController(
            viewModel: launcherViewModel,
            themeManager: themeManager,
            settingsStore: settingsStore,
            hotkeyManager: hotkeyManager
        )
        self.clipboardController = ClipboardWindowController(
            viewModel: clipboardViewModel,
            themeManager: themeManager,
            hotkeyManager: hotkeyManager
        )
        self.snippetsController = SnippetsWindowController(
            viewModel: snippetsViewModel,
            themeManager: themeManager
        )
        self.translateController = TranslateWindowController(
            viewModel: translateViewModel,
            themeManager: themeManager
        )
        self.aiChatController = AIChatWindowController(
            viewModel: aiChatViewModel,
            themeManager: themeManager
        )
        self.notesController = NotesWindowController(
            viewModel: notesViewModel,
            themeManager: themeManager
        )
        self.vaultController = VaultWindowController(
            viewModel: vaultViewModel,
            themeManager: themeManager
        )
        self.settingsController = SettingsWindowController(
            settingsStore: settingsStore,
            themeManager: themeManager
        )
        self.menuBarController = MenuBarController(
            themeManager: themeManager,
            settingsStore: settingsStore
        )
        self.onboardingController = OnboardingWindowController()
        self.dragShelfController = DragShelfWindowController(
            viewModel: captureViewModel,
            themeManager: themeManager
        )
        self.pinImageController = PinImageWindowController()
        self.snapshotRunner = LauncherSelfTestCaptureRunner(
            themeManager: themeManager,
            settingsStore: settingsStore
        )

        wireInternalCallbacks()
        setupURLRoutes()
    }

    // MARK: - Service Binding Hooks for `OribarApp` Integrator

    public func bind(
        searchService: LauncherSearchServicing? = nil,
        clipboardService: ClipboardServicing? = nil,
        snippetService: SnippetServicing? = nil,
        translateService: TranslateServicing? = nil,
        aiChatService: AIChatServicing? = nil,
        notesService: NotesServicing? = nil,
        vaultService: VaultServicing? = nil,
        captureService: CaptureServicing? = nil,
        windowManagementService: WindowManagementServicing? = nil,
        systemToolsService: SystemToolsServicing? = nil
    ) {
        if let searchService { launcherViewModel.searchService = searchService }
        if let clipboardService { clipboardViewModel.service = clipboardService }
        if let snippetService { snippetsViewModel.service = snippetService }
        if let translateService { translateViewModel.service = translateService }
        if let aiChatService {
            aiChatViewModel.service = aiChatService
            aiChatViewModel.providerConfig = aiChatService.providerConfig()
        }
        if let notesService { notesViewModel.service = notesService }
        if let vaultService { vaultViewModel.service = vaultService }
        if let captureService { captureViewModel.service = captureService }
        if let windowManagementService { launcherViewModel.windowManagementService = windowManagementService }
        if let systemToolsService { launcherViewModel.systemToolsService = systemToolsService }
    }

    public func startInteractiveSession(registerHotkeys: Bool = true, installMenuBar: Bool = true) {
        if installMenuBar {
            menuBarController.install()
        }
        if registerHotkeys {
            registerConfiguredHotkeys()
            hotkeyManager.startMonitoring()
        }
    }

    public func registerConfiguredHotkeys() {
        let snap = settingsStore.snapshot
        hotkeyManager.register(id: "launcher", descriptor: snap.launchHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "launcher")
                self?.launcherController.toggle()
            }
        }
        hotkeyManager.register(id: "clipboard", descriptor: snap.clipboardHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "clipboard")
                self?.clipboardController.toggle()
            }
        }
        hotkeyManager.register(id: "snippets", descriptor: snap.snippetHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "snippets")
                self?.snippetsController.show()
            }
        }
        hotkeyManager.register(id: "translate", descriptor: snap.translateHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "translate")
                self?.translateController.show()
            }
        }
        hotkeyManager.register(id: "notes", descriptor: snap.quickNoteHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "notes")
                self?.notesController.show()
            }
        }
        hotkeyManager.register(id: "aiChat", descriptor: snap.gptAIHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "aiChat")
                self?.aiChatController.show()
            }
        }
        hotkeyManager.register(id: "screenshot", descriptor: snap.screenshotHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "capture")
                self?.captureViewModel.service?.beginRegionCapture()
            }
        }
        hotkeyManager.register(id: "ocr", descriptor: snap.ocrHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "capture")
                self?.captureViewModel.service?.beginOCRCapture()
            }
        }
        hotkeyManager.register(id: "screenshotTranslate", descriptor: snap.screenshotTranslateHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "capture")
                self?.captureViewModel.service?.beginScreenshotTranslateCapture()
            }
        }
        hotkeyManager.register(id: "menuSearch", descriptor: snap.menuSearchHotkey) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.dismissOtherFloatingPanels(except: "launcher")
                self.launcherViewModel.activeExtensionID = nil
                self.launcherViewModel.activeExtensionTitle = nil
                self.launcherViewModel.inlineFilePath = nil
                self.launcherController.show(initialQuery: "cd ")
            }
        }
        hotkeyManager.register(id: "screenRecord", descriptor: snap.screenRecordHotkey) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.dismissOtherFloatingPanels(except: "capture")
                self.onOpenRecorder?(self.captureViewModel.recordingFormat)
            }
        }
        hotkeyManager.register(id: "dragShelf", descriptor: snap.dragShelfHotkey) { [weak self] in
            Task { @MainActor in
                self?.dragShelfController.toggle(preferredMode: .regular)
            }
        }
        hotkeyManager.register(id: "vault", descriptor: snap.vaultHotkey) { [weak self] in
            Task { @MainActor in
                self?.dismissOtherFloatingPanels(except: "vault")
                self?.vaultController.toggle()
            }
        }
    }

    // MARK: - SelfTestCaptureProviding & UI Snapshot Suite

    public func captureSnapshots(
        to outputDirectory: URL,
        screens: [SelfTestScreenID] = SelfTestScreenID.allCases
    ) async throws -> [SelfTestCaptureResult] {
        try await snapshotRunner.captureSnapshots(to: outputDirectory, screens: screens)
    }

    public func captureAllUISnapshots(to outputDirectory: URL) async throws -> [UISnapshotResult] {
        try await snapshotRunner.captureAllUISnapshots(to: outputDirectory)
    }

    // MARK: - Private Wiring

    private func wireInternalCallbacks() {
        launcherViewModel.onOpenSettings = { [weak self] in
            self?.settingsController.show(tab: .general)
        }
        launcherViewModel.onOpenSecondaryWindow = { [weak self] mode in
            self?.openExtensionMode(mode)
        }
        clipboardViewModel.onOpenSettings = { [weak self] in
            self?.settingsController.show(tab: .clipboard)
        }
        clipboardViewModel.onPinToDesktop = { [weak self] entry in
            self?.pinImageController.pin(title: entry.sourceAppName, text: entry.text)
        }
        clipboardViewModel.onCreateSnippet = { [weak self] entry in
            let snippet = SnippetEntryDTO(title: String(entry.text.prefix(24)), content: entry.text)
            self?.snippetsViewModel.snippets.insert(snippet, at: 0)
            self?.snippetsViewModel.selectedSnippetID = snippet.id
            self?.snippetsController.show()
        }
        clipboardViewModel.onSaveToVault = { [weak self] entry in
            guard let self else { return }
            self.dismissOtherFloatingPanels(except: "vault")
            self.vaultController.show(
                quickAdd: true,
                prefillText: entry.text,
                sourceAppName: entry.sourceAppName,
                sourceClipboardItemID: entry.id
            )
        }
        vaultViewModel.onToastMessage = { [weak self] msg in
            self?.showToastHUD(msg)
        }
        settingsController.onOpenVault = { [weak self] in
            self?.dismissOtherFloatingPanels(except: "vault")
            self?.vaultController.show()
        }
        translateViewModel.onOpenSettings = { [weak self] in
            self?.settingsController.show(tab: .extensions)
        }
        captureViewModel.onTranslateText = { [weak self] text in
            self?.translateController.show(query: text)
        }
        captureViewModel.onPinText = { [weak self] text, image in
            self?.pinImageController.pin(title: "OCR Result", image: image, text: text)
        }
        settingsController.onOpenSnippetsManager = { [weak self] in
            self?.snippetsController.show()
        }
        settingsController.onImportOrisnp = { [weak self] in
            self?.snippetsViewModel.presentImportOrisnpPanel()
        }
        settingsController.onExportOrisnp = { [weak self] in
            self?.snippetsViewModel.presentExportOrisnpPanel()
        }
        menuBarController.onAction = { [weak self] action in
            self?.handleMenuBarAction(action)
        }
    }

    private func setupURLRoutes() {
        urlRouter.addHandler { [weak self] route in
            Task { @MainActor [weak self] in
                self?.handleURLRoute(route)
            }
        }
    }

    private func dismissOtherFloatingPanels(except activePanel: String) {
        if activePanel != "launcher" && !launcherViewModel.isPinned { launcherController.hide() }
        if activePanel != "clipboard" && !clipboardViewModel.isPinned { clipboardController.hideAll() }
        if activePanel != "snippets" && !snippetsViewModel.isPinned { snippetsController.hide() }
        if activePanel != "translate" && !translateViewModel.isPinned { translateController.hide() }
        if activePanel != "notes" && !notesViewModel.isPinned { notesController.hide() }
        if activePanel != "vault" && !vaultViewModel.isPinned && !vaultViewModel.isSystemModalActive { vaultController.hide() }
        if activePanel != "aiChat" && !aiChatViewModel.isPinned { aiChatController.hide() }
        if activePanel != "capture" { captureViewModel.service?.dismissCapturePanels() }
    }

    public func dismissFloatingPanelsForRecording() {
        dismissOtherFloatingPanels(except: "capture")
    }

    private func handleURLRoute(_ route: URLRoute) {
        switch route {
        case .openExtension(let extID, let query):
            switch extID.uppercased() {
            case "CLIPBOARD":
                dismissOtherFloatingPanels(except: "clipboard")
                clipboardViewModel.query = query
                clipboardController.show()
            case "TRANSLATE":
                dismissOtherFloatingPanels(except: "translate")
                translateController.show(query: query)
            case "NOTES":
                dismissOtherFloatingPanels(except: "notes")
                notesViewModel.searchQuery = query
                notesController.show()
            case "VAULT", "PW", "PASSWORDS":
                dismissOtherFloatingPanels(except: "vault")
                vaultViewModel.searchQuery = query
                vaultController.show()
            case "AI", "GPT":
                dismissOtherFloatingPanels(except: "aiChat")
                aiChatController.show(initialPrompt: query)
            case "FILE":
                dismissOtherFloatingPanels(except: "launcher")
                launcherViewModel.activeExtensionID = nil
                launcherViewModel.activeExtensionTitle = nil
                launcherViewModel.inlineFilePath = nil
                launcherViewModel.searchMode = .docsFirst
                launcherController.show(initialQuery: query)
            case "WINDOW":
                dismissOtherFloatingPanels(except: "launcher")
                launcherViewModel.inlineFilePath = nil
                launcherViewModel.activeExtensionID = "windowManagement"
                launcherViewModel.activeExtensionTitle = "Window"
                launcherController.show(initialQuery: query)
            default:
                dismissOtherFloatingPanels(except: "launcher")
                launcherViewModel.activeExtensionID = nil
                launcherViewModel.activeExtensionTitle = nil
                launcherViewModel.inlineFilePath = nil
                launcherViewModel.searchMode = .appsFirst
                launcherController.show(initialQuery: query)
            }
        case .clipboard(let query):
            dismissOtherFloatingPanels(except: "clipboard")
            if let query { clipboardViewModel.query = query }
            clipboardController.show()
        case .translate(let query):
            dismissOtherFloatingPanels(except: "translate")
            translateController.show(query: query)
        case .notes(let query):
            dismissOtherFloatingPanels(except: "notes")
            if let query { notesViewModel.searchQuery = query }
            notesController.show()
        case .vault(let action, let query):
            dismissOtherFloatingPanels(except: "vault")
            if let query { vaultViewModel.searchQuery = query }
            let isQuickAdd = ["new", "add", "save"].contains((action ?? "").lowercased())
            vaultController.show(quickAdd: isQuickAdd)
        case .aiChat(let query):
            dismissOtherFloatingPanels(except: "aiChat")
            aiChatController.show(initialPrompt: query)
        case .screenRecord(let format):
            dismissOtherFloatingPanels(except: "capture")
            let resolved: RecordingOutputFormat = (format?.lowercased() == "gif") ? .gif : .mp4
            captureViewModel.recordingFormat = resolved
            onOpenRecorder?(resolved)
        case .toggleDragShelf:
            dragShelfController.toggle(preferredMode: .regular)
        case .screenshot:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginRegionCapture()
        case .screenshotTranslate:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginScreenshotTranslateCapture()
        case .ocr:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginOCRCapture()
        case .windowPreset(let presetID):
            if let preset = WindowLayoutPreset(rawValue: presetID) {
                launcherViewModel.windowManagementService?.applyPreset(preset)
            } else {
                showToastHUD("Unknown window preset: \(presetID)")
            }
        case .settings(let tab):
            dismissOtherFloatingPanels(except: "settings")
            let resolvedTab = tab.flatMap { SettingsTabID(rawValue: $0.lowercased()) } ?? .general
            settingsController.show(tab: resolvedTab)
        case .search(let query):
            dismissOtherFloatingPanels(except: "launcher")
            launcherViewModel.activeExtensionID = nil
            launcherViewModel.activeExtensionTitle = nil
            launcherViewModel.inlineFilePath = nil
            launcherViewModel.searchMode = settingsStore.snapshot.searchMode
            launcherController.show(initialQuery: query)
        }
    }

    private func openExtensionMode(_ mode: ExtensionMode) {
        switch mode {
        case .launcher:
            dismissOtherFloatingPanels(except: "launcher")
            launcherController.show()
        case .inAppSearch(let extID, let title):
            dismissOtherFloatingPanels(except: "launcher")
            launcherViewModel.activeExtensionID = extID
            launcherViewModel.activeExtensionTitle = title
            launcherController.show()
        case .fileNavigation(let path):
            dismissOtherFloatingPanels(except: "launcher")
            launcherViewModel.inlineFilePath = path
            launcherController.show(initialQuery: path)
        case .clipboardList:
            dismissOtherFloatingPanels(except: "clipboard")
            clipboardViewModel.viewMode = .dynamicList
            clipboardController.show()
        case .clipboardCard:
            dismissOtherFloatingPanels(except: "clipboard")
            clipboardViewModel.viewMode = .card
            clipboardController.show()
        case .sequentialPasteboard:
            dismissOtherFloatingPanels(except: "clipboard")
            clipboardViewModel.isSequentialModeActive = true
            clipboardController.show()
        case .snippets:
            dismissOtherFloatingPanels(except: "snippets")
            snippetsController.show()
        case .translate:
            dismissOtherFloatingPanels(except: "translate")
            translateController.show()
        case .screenshot:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginRegionCapture()
        case .screenshotTranslate:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginScreenshotTranslateCapture()
        case .ocr:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginOCRCapture()
        case .gptAI:
            dismissOtherFloatingPanels(except: "aiChat")
            aiChatController.show()
        case .notes:
            dismissOtherFloatingPanels(except: "notes")
            notesController.show()
        case .vault(let itemID, let quickAdd):
            dismissOtherFloatingPanels(except: "vault")
            vaultController.show(selectItemID: itemID, quickAdd: quickAdd)
        case .windowManagement:
            dismissOtherFloatingPanels(except: "launcher")
            launcherViewModel.activeExtensionID = "windowManagement"
            launcherController.show()
        case .settings(let tab):
            dismissOtherFloatingPanels(except: "settings")
            let resolvedTab = tab.flatMap { SettingsTabID(rawValue: $0.lowercased()) } ?? .general
            settingsController.show(tab: resolvedTab)
        }
    }

    private func handleMenuBarAction(_ action: MenuBarAction) {
        switch action {
        case .openSearch:
            dismissOtherFloatingPanels(except: "launcher")
            launcherController.show()
        case .openClipboard:
            dismissOtherFloatingPanels(except: "clipboard")
            clipboardController.show()
        case .openSnippets:
            dismissOtherFloatingPanels(except: "snippets")
            snippetsController.show()
        case .openScreenshot:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginRegionCapture()
        case .openScreenRecord:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.recordingFormat = .mp4
            onOpenRecorder?(.mp4)
        case .openGIFRecord:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.recordingFormat = .gif
            onOpenRecorder?(.gif)
        case .toggleDragShelf:
            dragShelfController.toggle(preferredMode: .regular)
        case .openTranslate:
            dismissOtherFloatingPanels(except: "translate")
            translateController.show()
        case .openOCR:
            dismissOtherFloatingPanels(except: "capture")
            captureViewModel.service?.beginOCRCapture()
        case .openAIChat:
            dismissOtherFloatingPanels(except: "aiChat")
            aiChatController.show()
        case .openNotes:
            dismissOtherFloatingPanels(except: "notes")
            notesController.show()
        case .openVault:
            dismissOtherFloatingPanels(except: "vault")
            vaultController.show()
        case .openSettings:
            dismissOtherFloatingPanels(except: "settings")
            settingsController.show(tab: .general)
        case .quit: NSApplication.shared.terminate(nil)
        }
    }

    public func showToastHUD(_ message: String) {
        toastHUDController.show(message: message)
    }
}

/// Lightweight floating HUD pill for out-of-launcher notifications (e.g. URL window preset permission prompts).
@MainActor
public final class ToastHUDController {
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?
    private var dismissWork: DispatchWorkItem?

    public init(themeManager: ThemeManager = .shared) {
        self.themeManager = themeManager
    }

    public func show(message: String, duration: TimeInterval = 2.6) {
        guard !message.isEmpty else { return }
        dismissWork?.cancel()

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let tokens = themeManager.tokens
        let width: CGFloat = min(460, max(260, CGFloat(message.count) * 7.5 + 64))
        let height: CGFloat = 44
        let frame = CGRect(
            x: visible.midX - width / 2,
            y: visible.minY + 72,
            width: width,
            height: height
        )

        let p = panel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.setFrame(frame, display: true)
        p.contentView = NSHostingView(
            rootView: HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(tokens.accent.swiftUIColor)
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .lineLimit(2)
            }
            .padding(.horizontal, 16)
            .frame(width: width, height: height)
            .oribarSurface(tokens: tokens, cornerRadius: 22)
        )
        panel = p
        p.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
