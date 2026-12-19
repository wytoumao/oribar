import AppKit
import Combine
import Foundation
import OribarCapture
import OribarClipboard
import OribarCore
import OribarExtensions
import OribarSearch
import OribarUI
import SwiftUI

/// Composition root instantiating persistent SQLite storage under `~/Library/Application Support/Oribar/`,
/// all 5 backend modules (`OribarCore`, `OribarSearch`, `OribarClipboard`, `OribarExtensions`, `OribarCapture`),
/// all concrete `OribarUI` service adapters, and `OribarUICoordinator`.
@MainActor
public final class AppContainer {
    public let settingsStore: SettingsStore
    public let themeManager: ThemeManager
    public let hotkeyManager: GlobalHotkeyManager
    public let sqliteStore: SQLiteStore
    public let vaultStore: VaultStore?
    public let vaultPasteboardWriter: ConcealedPasteboardWriting
    public let usageRanker: UsageRanker?
    public let isUsingFallbackMemoryStore: Bool
    public let databaseInitWarning: String?

    public let searchModule: OribarSearchModule
    public let clipboardModule: OribarClipboardModule
    public let extensionsModule: OribarExtensionsModule
    public let captureModule: OribarCaptureModule

    public let pinManager: PinManager
    public let clotheslineManager: ClotheslineManager
    public let dragShelfManager: DragShelfManager

    public let searchAdapter: LauncherSearchAdapter
    public let clipboardAdapter: ClipboardAdapter
    public let snippetAdapter: SnippetAdapter
    public let translateAdapter: TranslateAdapter
    public let aiChatAdapter: AIChatAdapter?
    public let notesAdapter: NotesAdapter?
    public let vaultAdapter: VaultAdapter?
    public let captureAdapter: CaptureAdapter
    public let windowManagementAdapter: WindowManagementAdapter
    public let systemToolsAdapter: SystemToolsAdapter

    public let uiCoordinator: OribarUICoordinator

    /// nil for an app copy that must not manage the login list (see `SystemLoginItemService.canManage`).
    public let loginItemService: LoginItemServicing?
    private let loginItemRecords: LoginItemRecordStore
    /// The Launch at Login value last handed to `loginItemService`; the settings sink acts only when it changes.
    private var appliedLaunchAtLogin = false

    private let keyboardCleanController = KeyboardCleanOverlayController()
    private var cancellables: Set<AnyCancellable> = []
    private var vaultLockObservers: [NSObjectProtocol] = []
    private var vaultIdleTimer: Timer?
    private var lastRegisteredHotkeys: [HotkeyDescriptor] = []
    private var lastRegisteredAliasHotkeys: [String: HotkeyDescriptor] = [:]
    private var lastDragShelfMode: DragShelfMode = .off
    public private(set) var registeredAliasHotkeyIDs: Set<String> = []
    private let presentInitAlerts: Bool

    public init(
        settingsStore: SettingsStore = .shared,
        themeManager: ThemeManager? = nil,
        hotkeyManager: GlobalHotkeyManager? = nil,
        databaseURL: URL? = nil,
        vaultDatabaseURL: URL? = nil,
        vaultSecretStore: SecretStoring = SecretStoreDefaults.default,
        vaultBiometricAuthenticator: BiometricAuthenticating = LiveBiometricAuthenticator.shared,
        vaultPBKDF2Iterations: UInt32 = VaultCryptoEngine.defaultPBKDF2Iterations,
        vaultPasteboardWriter: ConcealedPasteboardWriting? = nil,
        pasteboardClient: PasteboardClient? = nil,
        loginItemService: LoginItemServicing? = nil,
        presentInitAlerts: Bool = true
    ) {
        self.settingsStore = settingsStore
        self.loginItemService = loginItemService ?? Self.defaultLoginItemService(for: settingsStore)
        self.loginItemRecords = LoginItemRecordStore(directory: settingsStore.applicationSupportDirectory)
        if settingsStore === SettingsStore.shared {
            settingsStore.asyncDiskPersistence = true
        }
        self.lastDragShelfMode = settingsStore.snapshot.dragShelfMode
        self.themeManager = themeManager ?? ((settingsStore === SettingsStore.shared) ? ThemeManager.shared : ThemeManager(settingsStore: settingsStore))
        self.hotkeyManager = hotkeyManager ?? .shared
        self.presentInitAlerts = presentInitAlerts

        let supportDir = settingsStore.applicationSupportDirectory
        let dbDir = supportDir.appendingPathComponent("Databases", isDirectory: true)
        let pasteboardDir = supportDir.appendingPathComponent("Pasteboard", isDirectory: true)
        let screenCaptureDir = supportDir.appendingPathComponent("ScreenCapture", isDirectory: true)

        try? FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: pasteboardDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: screenCaptureDir, withIntermediateDirectories: true)

        let resolvedDBURL = databaseURL ?? dbDir.appendingPathComponent("oribar.sqlite3")
        var fallbackMemoryUsed = false
        var initWarnings: [String] = []

        let resolvedSQLite: SQLiteStore
        do {
            resolvedSQLite = try SQLiteStore(url: resolvedDBURL)
        } catch {
            fallbackMemoryUsed = true
            Self.backupUnreadableDatabase(at: resolvedDBURL)
            initWarnings.append("Primary database open failed (\(error.localizedDescription)). Running in temporary in-memory storage; changes will not be saved to disk.")
            do {
                resolvedSQLite = try SQLiteStore.inMemory()
            } catch let memError {
                preconditionFailure("Unable to initialize SQLite in memory: \(memError)")
            }
        }

        do {
            try resolvedSQLite.migrate(to: 1, steps: [
                (version: 1, apply: { db in
                    try db.execute("""
                        CREATE TABLE IF NOT EXISTS clipboard_groups (
                            id TEXT NOT NULL PRIMARY KEY,
                            name TEXT NOT NULL,
                            color_hex TEXT NOT NULL,
                            sort_order INTEGER NOT NULL DEFAULT 0
                        );
                        """)
                })
            ])
        } catch {
            fallbackMemoryUsed = true
            initWarnings.append("Database migration failed: \(error.localizedDescription)")
        }

        self.sqliteStore = resolvedSQLite
        self.usageRanker = try? UsageRanker(store: resolvedSQLite)

        // Dedicated encrypted Vault database (`Vault/vault.sqlite3`, mode 0600) isolated from plaintext stores
        let resolvedVaultWriter: ConcealedPasteboardWriting = vaultPasteboardWriter ?? SystemConcealedPasteboardWriter()
        self.vaultPasteboardWriter = resolvedVaultWriter

        let vaultDir = supportDir.appendingPathComponent("Vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        let resolvedVaultDBURL = vaultDatabaseURL ?? vaultDir.appendingPathComponent("vault.sqlite3")
        let resolvedVaultSQLite: SQLiteStore? = (try? SQLiteStore(url: resolvedVaultDBURL)) ?? (try? SQLiteStore.inMemory())
        let createdVaultStore: VaultStore? = resolvedVaultSQLite.flatMap { vdb in
            try? VaultStore(
                sqlite: vdb,
                secretStore: vaultSecretStore,
                biometricAuthenticator: vaultBiometricAuthenticator,
                pbkdf2Iterations: vaultPBKDF2Iterations,
                autoLockMinutes: settingsStore.snapshot.vaultAutoLockMinutes,
                mandatoryPasswordDays: settingsStore.snapshot.vaultMandatoryPasswordDays
            )
        }
        self.vaultStore = createdVaultStore

        // 1. Initialize backend modules sharing unified SQLite storage
        self.searchModule = OribarSearchModule(
            settingsStore: settingsStore,
            sqliteStore: resolvedSQLite,
            vaultStore: createdVaultStore,
            vaultPasteboardWriter: resolvedVaultWriter,
            eagerLoadFileIndex: false
        )
        let clipConfig = ClipboardConfiguration(snapshot: settingsStore.snapshot)
        let resolvedPasteboard = pasteboardClient ?? SystemPasteboardClient()
        let resolvedClipboard: OribarClipboardModule
        do {
            resolvedClipboard = try OribarClipboardModule(
                sqliteStore: resolvedSQLite,
                storageDirectory: pasteboardDir,
                pasteboardClient: resolvedPasteboard,
                configuration: clipConfig
            )
        } catch {
            fallbackMemoryUsed = true
            initWarnings.append("Clipboard storage initialization failed (\(error.localizedDescription)). Falling back to in-memory clipboard.")
            do {
                let memDB = try SQLiteStore.inMemory()
                resolvedClipboard = try OribarClipboardModule(
                    sqliteStore: memDB,
                    storageDirectory: nil,
                    pasteboardClient: InMemoryPasteboardClient(),
                    configuration: clipConfig
                )
            } catch let clipErr {
                preconditionFailure("Unable to initialize fallback clipboard store: \(clipErr)")
            }
        }
        self.clipboardModule = resolvedClipboard
        if let sysVaultWriter = resolvedVaultWriter as? SystemConcealedPasteboardWriter {
            let clipStore = resolvedClipboard.clipboardStore
            sysVaultWriter.onDidWriteChangeCount = { [weak clipStore] changeCount in
                clipStore?.suppressChangeCount(changeCount)
            }
        }

        self.isUsingFallbackMemoryStore = fallbackMemoryUsed
        self.databaseInitWarning = initWarnings.isEmpty ? nil : initWarnings.joined(separator: "\n")

        self.extensionsModule = OribarExtensionsModule(
            sqliteStore: resolvedSQLite,
            settingsStore: settingsStore
        )

        // Inject live `TranslationService` async translator into `OribarCapture.ScreenshotTranslateService`
        let screenshotTranslator = extensionsModule.translationService.makeScreenshotTranslator()
        self.captureModule = OribarCaptureModule(
            settingsStore: settingsStore,
            translator: screenshotTranslator
        )

        // Register Clipboard & Extensions as first-class SearchProviders inside SearchAggregator
        self.searchModule.aggregator.registerProvider(self.clipboardModule)
        self.searchModule.aggregator.registerProvider(self.extensionsModule)

        self.pinManager = captureModule.makePinManager()
        self.clotheslineManager = captureModule.makeClotheslineManager()
        self.dragShelfManager = captureModule.makeDragShelfManager()

        // 2. Initialize OribarUICoordinator
        let coordinator = OribarUICoordinator(
            themeManager: self.themeManager,
            settingsStore: settingsStore,
            hotkeyManager: self.hotkeyManager
        )
        self.uiCoordinator = coordinator

        // 3. Build concrete bridge adapters
        self.searchAdapter = LauncherSearchAdapter(
            searchModule: searchModule,
            extensionsModule: extensionsModule,
            launcherViewModel: coordinator.launcherViewModel
        )
        self.clipboardAdapter = ClipboardAdapter(
            clipboardStore: clipboardModule.clipboardStore,
            sequentialQueue: clipboardModule.sequentialQueue,
            sqliteStore: resolvedSQLite,
            storageDirectory: pasteboardDir,
            usageRanker: usageRanker
        )
        self.snippetAdapter = SnippetAdapter(snippetStore: clipboardModule.snippetStore)
        self.translateAdapter = TranslateAdapter(
            translationService: extensionsModule.translationService,
            usageRanker: usageRanker
        )
        if let aiSvc = extensionsModule.aiChatService {
            self.aiChatAdapter = AIChatAdapter(chatService: aiSvc, usageRanker: usageRanker)
        } else if let createdAI = try? AIChatService(store: resolvedSQLite) {
            self.aiChatAdapter = AIChatAdapter(chatService: createdAI, usageRanker: usageRanker)
        } else {
            self.aiChatAdapter = nil
        }
        if let notesStore = searchModule.notesStore {
            self.notesAdapter = NotesAdapter(notesStore: notesStore, usageRanker: usageRanker)
        } else if let createdNotes = try? OribarNotesStore(store: resolvedSQLite) {
            self.notesAdapter = NotesAdapter(notesStore: createdNotes, usageRanker: usageRanker)
        } else {
            self.notesAdapter = nil
        }
        if let createdVaultStore {
            self.vaultAdapter = VaultAdapter(
                vaultStore: createdVaultStore,
                settingsStore: settingsStore,
                pasteboardWriter: resolvedVaultWriter,
                clipboardStore: clipboardModule.clipboardStore,
                usageRanker: usageRanker
            )
        } else {
            self.vaultAdapter = nil
        }
        self.captureAdapter = CaptureAdapter(
            captureModule: captureModule,
            pinManager: pinManager,
            clotheslineManager: clotheslineManager,
            dragShelfManager: dragShelfManager,
            captureViewModel: coordinator.captureViewModel,
            themeManager: self.themeManager,
            pinImageController: coordinator.pinImageController,
            screenCaptureDirectory: screenCaptureDir,
            usageRanker: usageRanker
        )
        self.windowManagementAdapter = WindowManagementAdapter(
            service: searchModule.windowService,
            usageRanker: usageRanker
        ) { [weak coordinator] msg in
            coordinator?.launcherViewModel.bannerToast = msg
            coordinator?.showToastHUD(msg)
        }
        self.systemToolsAdapter = SystemToolsAdapter(terminalRunner: extensionsModule.terminalRunner)

        self.searchAdapter.onAnnotateImagePath = { [weak captureAdapter] path in
            captureAdapter?.openAnnotator(withImageAt: path)
        }
        self.searchAdapter.onKeyboardCleanMode = { [weak self] in
            self?.presentKeyboardCleanOverlay()
        }

        // 4. Bind adapters & callbacks to OribarUICoordinator
        coordinator.bind(
            searchService: searchAdapter,
            clipboardService: clipboardAdapter,
            snippetService: snippetAdapter,
            translateService: translateAdapter,
            aiChatService: aiChatAdapter,
            notesService: notesAdapter,
            vaultService: vaultAdapter,
            captureService: captureAdapter,
            windowManagementService: windowManagementAdapter,
            systemToolsService: systemToolsAdapter
        )

        wireExtendedCallbacks()
        observeReactiveStores()
        syncLoginItemAtLaunch()
        preloadInitialData()
    }

    /// Starts background file indexing, clipboard monitoring, global hotkeys, and menu bar status item.
    public func startInteractiveServices() {
        uiCoordinator.startInteractiveSession(registerHotkeys: true, installMenuBar: true)
        registerPerItemCustomHotkeys()
        clipboardModule.startMonitoring()

        if let warning = databaseInitWarning {
            uiCoordinator.showToastHUD(warning)
            if presentInitAlerts {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Oribar Storage Warning"
                alert.informativeText = warning
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }

        let shelfMode = settingsStore.snapshot.dragShelfMode
        lastDragShelfMode = shelfMode
        if shelfMode != .off {
            uiCoordinator.dragShelfController.show(mode: shelfMode)
        }

        Task.detached(priority: .utility) { [searchModule] in
            await searchModule.startIndexing()
        }
        installVaultSecurityObservers()
    }

    public func stopInteractiveServices() {
        removeVaultSecurityObservers()
        vaultStore?.lockVault()
        clipboardModule.stopMonitoring()
        searchModule.stopIndexing()
        hotkeyManager.stopMonitoring()
        hotkeyManager.unregisterAll()
        if keyboardCleanController.isActive {
            keyboardCleanController.dismiss()
        }
    }

    // MARK: - Private Wiring

    private func wireExtendedCallbacks() {
        // Error & status propagation to visible Toast HUD
        clipboardAdapter.onErrorMessage = { [weak coordinator = uiCoordinator] msg in
            coordinator?.showToastHUD(msg)
        }
        snippetAdapter.onErrorMessage = { [weak coordinator = uiCoordinator] msg in
            coordinator?.showToastHUD(msg)
        }
        notesAdapter?.onErrorMessage = { [weak coordinator = uiCoordinator] msg in
            coordinator?.showToastHUD(msg)
        }
        vaultAdapter?.onStatusMessage = { [weak coordinator = uiCoordinator] msg in
            coordinator?.showToastHUD(msg)
        }
        vaultAdapter?.onVaultStateChanged = { [weak self] in
            self?.searchModule.aggregator.invalidateCache()
        }
        vaultStore?.onLockStateChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.searchModule.aggregator.invalidateCache()
                self?.uiCoordinator.vaultViewModel.reload()
            }
        }
        vaultStore?.onItemsChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.searchModule.aggregator.invalidateCache()
            }
        }
        captureAdapter.onStatusMessage = { [weak coordinator = uiCoordinator] msg in
            coordinator?.showToastHUD(msg)
        }

        // .orisnp Inspect/Import/Export via real SQLite SnippetStore
        uiCoordinator.snippetsViewModel.onInspectOrisnp = { [weak snippetAdapter] url in
            guard let snippetAdapter else { return (0, 0, 0) }
            return try snippetAdapter.inspectOrisnpArchive(at: url)
        }
        uiCoordinator.snippetsViewModel.onImportOrisnp = { [weak snippetAdapter] url in
            guard let snippetAdapter else { return [] }
            return try snippetAdapter.importOrisnpArchive(from: url)
        }
        uiCoordinator.snippetsViewModel.onExportOrisnp = { [weak snippetAdapter] url, _, _ in
            guard let snippetAdapter else { return }
            try snippetAdapter.exportOrisnpArchive(to: url)
        }

        // Clipboard image annotation & sequential sync
        uiCoordinator.clipboardViewModel.onAnnotateImage = { [weak captureAdapter] path in
            captureAdapter?.openAnnotator(withImageAt: path)
        }
        clipboardAdapter.onSequentialQueueChanged = { [weak self] in
            self?.syncSequentialQueueToUI()
        }

        // Unified overlay recorder window from MenuBar / Hotkey / URL Scheme
        uiCoordinator.onOpenRecorder = { [weak captureAdapter] format in
            captureAdapter?.beginRegionCapture(initialMode: .recording, initialRecordingFormat: format)
        }
        captureAdapter.onBeforeLiveRecordingStart = { [weak coordinator = uiCoordinator] in
            coordinator?.dismissFloatingPanelsForRecording()
        }

        // Drag Shelf interactions synced between DragShelfManager and CaptureSessionViewModel
        let captureVM = uiCoordinator.captureViewModel
        let lang = settingsStore.snapshot.preferredLanguage
        captureVM.onClearShelf = { [weak self] in
            self?.dragShelfManager.clear()
            self?.uiCoordinator.captureViewModel.shelfItems.removeAll()
        }
        captureVM.onRemoveShelfItem = { [weak self] itemID in
            if let uuid = UUID(uuidString: itemID) {
                self?.dragShelfManager.remove(id: uuid)
            }
            self?.uiCoordinator.captureViewModel.shelfItems.removeAll { $0.id == itemID }
        }
        captureVM.onCopyShelfItem = { [weak self] item in
            let pb = NSPasteboard.general
            pb.clearContents()
            var wrote = false
            if let path = item.filePath {
                let url = URL(fileURLWithPath: path)
                if item.isImage, let img = NSImage(contentsOf: url) ?? item.thumbnailData.flatMap(NSImage.init(data:)) {
                    wrote = pb.writeObjects([img, url as NSURL])
                } else {
                    wrote = pb.writeObjects([url as NSURL])
                }
            } else if item.isImage, let data = item.thumbnailData, let img = NSImage(data: data) {
                wrote = pb.writeObjects([img])
            }
            if !wrote {
                pb.setString(item.title, forType: .string)
            }
            let currentLang = self?.settingsStore.snapshot.preferredLanguage ?? lang
            self?.uiCoordinator.showToastHUD(OribarL10n.pick(
                en: "Copied \"\(item.title)\" from Drag Shelf",
                zh: "已从暂存架复制「\(item.title)」",
                language: currentLang
            ))
        }
        captureVM.onDropShelfURLs = { [weak self] urls in
            guard let self else { return }
            let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "gif"]
            for url in urls {
                guard url.isFileURL else { continue }
                let item = self.dragShelfManager.addFileURL(url)
                let isImage = imageExts.contains(url.pathExtension.lowercased())
                var thumbData: Data?
                if isImage,
                   let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let size = attrs[.size] as? NSNumber,
                   size.intValue <= 8_000_000 {
                    thumbData = try? Data(contentsOf: url)
                }
                self.uiCoordinator.captureViewModel.shelfItems.insert(
                    ShelfItemDTO(
                        id: item.id.uuidString,
                        title: item.title,
                        filePath: url.path,
                        thumbnailData: thumbData,
                        isImage: isImage,
                        createdAt: item.createdAt
                    ),
                    at: 0
                )
            }
        }
        captureVM.onCloseShelf = { [weak coordinator = uiCoordinator] in
            coordinator?.dragShelfController.hide()
        }

        // Usage stats & medal milestone for Settings & MenuBar
        uiCoordinator.settingsController.usageProvider = { [weak usageRanker] in
            let stats = usageRanker?.dailyUsageStats() ?? []
            let milestone = usageRanker?.usageMedalMilestone() ?? 0
            return (stats, milestone)
        }
        uiCoordinator.menuBarController.milestoneProvider = { [weak usageRanker] in
            usageRanker?.usageMedalMilestone() ?? 0
        }
        uiCoordinator.launcherController.milestoneProvider = { [weak usageRanker] in
            usageRanker?.usageMedalMilestone() ?? 0
        }
    }

    private func observeReactiveStores() {
        lastRegisteredHotkeys = currentHotkeyDescriptors(from: settingsStore.snapshot)
        lastRegisteredAliasHotkeys = currentAliasHotkeys(from: settingsStore.snapshot)

        settingsStore.$snapshot
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                guard let self else { return }

                // Update clipboard retention/capacity/ignored bundle IDs
                self.clipboardModule.clipboardStore.configuration = ClipboardConfiguration(snapshot: snap)
                self.vaultStore?.updatePolicy(
                    autoLockMinutes: snap.vaultAutoLockMinutes,
                    mandatoryPasswordDays: snap.vaultMandatoryPasswordDays
                )

                // Re-register hotkeys if global or alias shortcuts changed
                let latestHotkeys = self.currentHotkeyDescriptors(from: snap)
                let latestAliasHotkeys = self.currentAliasHotkeys(from: snap)
                if latestHotkeys != self.lastRegisteredHotkeys {
                    self.lastRegisteredHotkeys = latestHotkeys
                    self.uiCoordinator.registerConfiguredHotkeys()
                }
                if latestAliasHotkeys != self.lastRegisteredAliasHotkeys {
                    self.registerPerItemCustomHotkeys()
                }

                // Invalidate search aggregator cache on settings updates
                self.searchModule.aggregator.invalidateCache()

                // Update Drag Shelf mode only when it actually changed
                if snap.dragShelfMode != self.lastDragShelfMode {
                    self.lastDragShelfMode = snap.dragShelfMode
                    self.uiCoordinator.dragShelfController.show(mode: snap.dragShelfMode)
                }

                // Settings → General → Launch at Login (and `.oriconfs` import) reach macOS's login list here
                if snap.launchAtLogin != self.appliedLaunchAtLogin {
                    self.applyLaunchAtLogin(snap.launchAtLogin)
                }
            }
            .store(in: &cancellables)

        clipboardModule.clipboardStore.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.uiCoordinator.clipboardViewModel.reload()
            }
            .store(in: &cancellables)

        clipboardModule.sequentialQueue.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncSequentialQueueToUI()
            }
            .store(in: &cancellables)

        uiCoordinator.clipboardViewModel.$sequentialOrder
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] order in
                self?.clipboardModule.sequentialQueue.order = (order == .fifo) ? .fifo : .lifo
            }
            .store(in: &cancellables)

        uiCoordinator.clipboardViewModel.$sequentialBehavior
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] behavior in
                self?.clipboardModule.sequentialQueue.removalMode = (behavior == .pasteAndRemove) ? .removeAfterPaste : .keepAfterPaste
            }
            .store(in: &cancellables)

        uiCoordinator.clipboardViewModel.$autoCloseWhenQueueEmpty
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] autoClose in
                self?.clipboardModule.sequentialQueue.autoCloseWhenEmpty = autoClose
            }
            .store(in: &cancellables)
    }

    // MARK: - Launch at Login

    /// The real `SMAppService` backend only for the shared settings of an installed Oribar.app; isolated stores
    /// (tests, `--self-test-capture`) get an in-memory stand-in so they never touch the user's login items.
    private static func defaultLoginItemService(for settingsStore: SettingsStore) -> LoginItemServicing? {
        guard settingsStore === SettingsStore.shared else { return InMemoryLoginItemService() }
        let bundle = Bundle.main
        guard SystemLoginItemService.canManage(bundleURL: bundle.bundleURL, bundleIdentifier: bundle.bundleIdentifier) else {
            return nil
        }
        return SystemLoginItemService(bundleURL: bundle.bundleURL)
    }

    private func recordLoginItem(service: LoginItemServicing) {
        loginItemRecords.save(LoginItemRecord(systemStatus: service.status, bundlePath: service.bundlePath))
    }

    /// Sets the switch to what macOS actually does, without the settings sink acting on it again.
    private func adoptLaunchAtLogin(_ value: Bool) {
        appliedLaunchAtLogin = value
        if settingsStore.snapshot.launchAtLogin != value {
            settingsStore.update { $0.launchAtLogin = value }
        }
    }

    /// At launch, brings the saved switch and macOS's login list together, then records what macOS reports. Silent:
    /// a failure here leaves the switch as the user set it, and the next launch (or flipping the switch, which
    /// reports errors) tries again.
    private func syncLoginItemAtLaunch() {
        let wants = settingsStore.snapshot.launchAtLogin
        appliedLaunchAtLogin = wants
        guard let service = loginItemService else { return }
        let decision = LoginItemLaunchDecision.decide(
            wantsLaunchAtLogin: wants,
            status: service.status,
            record: loginItemRecords.load(),
            bundlePath: service.bundlePath
        )
        switch decision {
        case .keep:
            break
        case .register:
            try? service.register()
        case .adoptOff:
            adoptLaunchAtLogin(false)
        case .adoptOn:
            adoptLaunchAtLogin(true)
        }
        recordLoginItem(service: service)
    }

    /// The user flipped Settings → General → Launch at Login (or imported a config that did).
    private func applyLaunchAtLogin(_ wants: Bool) {
        appliedLaunchAtLogin = wants
        let lang = settingsStore.snapshot.preferredLanguage
        guard let service = loginItemService else {
            uiCoordinator.showToastHUD(OribarL10n.pick(
                en: "Launch at Login works only for Oribar installed in Applications",
                zh: "开机启动只对安装在「应用程序」文件夹里的 Oribar 生效",
                language: lang
            ))
            return
        }

        var failure: Error?
        do {
            if wants {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            failure = error
        }
        let status = service.status
        recordLoginItem(service: service)

        if wants {
            if status == .requiresApproval {
                uiCoordinator.showToastHUD(OribarL10n.pick(
                    en: "Allow Oribar in System Settings › General › Login Items to open it at login",
                    zh: "请在「系统设置 › 通用 › 登录项」里允许 Oribar，开机才会自动启动",
                    language: lang
                ))
                service.openSystemSettingsLoginItems()
            } else if !status.isRegistered {
                adoptLaunchAtLogin(false)
                let reason = failure?.localizedDescription ?? status.rawValue
                uiCoordinator.showToastHUD(OribarL10n.pick(
                    en: "Could not turn on Launch at Login: \(reason)",
                    zh: "开机启动设置失败：\(reason)",
                    language: lang
                ))
            }
        } else if status == .enabled {
            // Anything but `.enabled` means Oribar no longer opens at login.
            adoptLaunchAtLogin(true)
            let reason = failure?.localizedDescription ?? status.rawValue
            uiCoordinator.showToastHUD(OribarL10n.pick(
                en: "Could not turn off Launch at Login: \(reason)",
                zh: "关闭开机启动失败：\(reason)",
                language: lang
            ))
        }
    }

    private func preloadInitialData() {
        uiCoordinator.clipboardViewModel.reload()
        uiCoordinator.snippetsViewModel.reload()
        uiCoordinator.notesViewModel.reload()
        uiCoordinator.vaultViewModel.reload()
        syncSequentialQueueToUI()

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let aiChatAdapter = self.aiChatAdapter {
                self.uiCoordinator.aiChatViewModel.roles = await aiChatAdapter.loadRoles()
                if self.uiCoordinator.aiChatViewModel.providerConfig.apiKey.isEmpty {
                    self.uiCoordinator.aiChatViewModel.providerConfig = aiChatAdapter.providerConfig()
                }
            }
            self.uiCoordinator.translateViewModel.history = await self.translateAdapter.loadHistory()
        }
    }

    private func syncSequentialQueueToUI() {
        uiCoordinator.clipboardViewModel.sequentialQueue = clipboardAdapter.makeSequentialDTOs()
    }

    public func registerPerItemCustomHotkeys() {
        for oldID in registeredAliasHotkeyIDs {
            hotkeyManager.unregister(id: oldID)
        }
        registeredAliasHotkeyIDs.removeAll()

        let aliases = settingsStore.snapshot.aliases
        for aliasCfg in aliases {
            if let openHK = aliasCfg.openHotkey {
                let hotkeyID = "alias.open.\(aliasCfg.id)"
                hotkeyManager.register(id: hotkeyID, descriptor: openHK) { [weak self] in
                    Task { @MainActor in
                        guard let self else { return }
                        let query = SearchQuery(rawText: aliasCfg.displayName, mode: .hybrid)
                        let ctx = self.searchModule.aggregator.makeSearchContext()
                        let items = await self.searchAdapter.search(query: query, context: ctx)
                        if let target = items.first(where: { $0.id == aliasCfg.targetItemID }) ?? items.first,
                           let primaryAction = target.actions.first {
                            _ = try? await self.searchAdapter.execute(action: primaryAction, on: target)
                        }
                    }
                }
                registeredAliasHotkeyIDs.insert(hotkeyID)
            }
        }
        lastRegisteredAliasHotkeys = currentAliasHotkeys(from: settingsStore.snapshot)
    }

    private func currentAliasHotkeys(from snap: SettingsSnapshot) -> [String: HotkeyDescriptor] {
        var result: [String: HotkeyDescriptor] = [:]
        for alias in snap.aliases {
            if let hk = alias.openHotkey {
                result[alias.id] = hk
            }
        }
        return result
    }

    private static func backupUnreadableDatabase(at dbURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dbURL.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let backupURL = dbURL.deletingLastPathComponent().appendingPathComponent("\(dbURL.lastPathComponent).corrupt.\(stamp)")
        try? fm.copyItem(at: dbURL, to: backupURL)
    }

    private func currentHotkeyDescriptors(from snap: SettingsSnapshot) -> [HotkeyDescriptor] {
        [
            snap.launchHotkey,
            snap.clipboardHotkey,
            snap.snippetHotkey,
            snap.screenshotHotkey,
            snap.screenRecordHotkey,
            snap.dragShelfHotkey,
            snap.quickNoteHotkey,
            snap.translateHotkey,
            snap.screenshotTranslateHotkey,
            snap.ocrHotkey,
            snap.gptAIHotkey,
            snap.menuSearchHotkey,
            snap.vaultHotkey
        ]
    }

    private func installVaultSecurityObservers() {
        removeVaultSecurityObservers()
        let sleepObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.vaultStore?.lockVault()
            }
        }
        let lockObs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.vaultStore?.lockVault()
            }
        }
        vaultLockObservers = [sleepObs, lockObs]

        let timer = Timer(timeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.vaultStore?.enforceIdleAutoLockIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        vaultIdleTimer = timer
    }

    private func removeVaultSecurityObservers() {
        vaultIdleTimer?.invalidate()
        vaultIdleTimer = nil
        for obs in vaultLockObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        vaultLockObservers.removeAll()
    }

    private func presentKeyboardCleanOverlay() {
        keyboardCleanController.present()
    }
}
