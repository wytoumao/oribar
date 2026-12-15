import Foundation
import OribarCore

/// Complete `OribarSearch` module coordinating local app/file indexing, File Navigation (`/` & `~`),
/// bookmarks, open tabs, Direct Links, deep app integrations, Window Management, and Oribar Notes.
public final class OribarSearchModule: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search"
    public let displayName = "Local Search & Integrations"
    public let supportedCategories: [SearchCategory] = [
        .app, .file, .folder, .systemSetting, .appMenu,
        .directLink, .bookmark, .openTab, .contact, .note, .vault,
        .shortcut, .windowLayout, .extensionTool, .webSuggestion
    ]
    public let supportsExtensionMode = true
    public let triggerKeywords: [String] = [
        "sq", "bmk", "tabs", "cd", "sc", "shortcuts", "notes", "bwl",
        "pw", "vault", "mm", "bxk",
        "bear", "obsidian", "craft", "dash", "1password", "devonthink",
        "zotero", "filemaker", "dh", "dianhua", "wm", "window",
        "go", "bd", "bi", "gh", "zh", "bl", "cg", "gg", "bili", "wiki"
    ]

    public let settingsStore: SettingsStore
    public let sqliteStore: SQLiteStore?
    public let usageRanker: UsageRanker?
    public let indexEngine: FileIndexEngine
    public let appCatalog: AppCatalogProvider
    public let appMenuProvider: AppMenuProvider
    public let fileSearchProvider: LocalFileSearchProvider
    public let fileNavigationProvider: FileNavigationProvider
    public let bookmarkProvider: BookmarkSearchProvider
    public let openTabProvider: OpenTabSearchProvider
    public let directLinkProvider: DirectLinkProvider
    public let appleNotesProvider: AppleNotesProvider
    public let appleShortcutsProvider: AppleShortcutsProvider
    public let integrationsProvider: ThirdPartyIntegrationsProvider
    public let windowService: WindowManagementService
    public let windowProvider: WindowManagementProvider
    public let notesStore: OribarNotesStore?
    public let notesProvider: OribarNotesProvider?
    public let vaultStore: VaultStore?
    public let vaultProvider: VaultSearchProvider?
    public let aggregator: SearchAggregator

    public init(
        settingsStore: SettingsStore = .shared,
        sqliteStore: SQLiteStore? = nil,
        vaultStore: VaultStore? = nil,
        vaultPasteboardWriter: ConcealedPasteboardWriting = SystemConcealedPasteboardWriter(),
        eagerLoadFileIndex: Bool = true,
        windowDriver: WindowSystemDriver = LiveAXWindowSystemDriver(),
        appMenuFetcher: AppMenuFetching = LiveAXAppMenuFetcher(),
        tabFetcher: BrowserTabFetching = AppleScriptBrowserTabFetcher(),
        appleNotesDataSource: AppleNotesDataSource = LiveAppleNotesDataSource(),
        shortcutsRunner: ShortcutsCommandRunning = LiveShortcutsRunner(),
        deepIntegrationDataSource: DeepIntegrationDataSource = LiveDeepIntegrationDataSource(),
        bookmarkLoader: (@Sendable () -> [BookmarkEntry])? = nil
    ) {
        self.settingsStore = settingsStore

        let resolvedSQLite: SQLiteStore?
        if let sqliteStore {
            resolvedSQLite = sqliteStore
        } else {
            let dbURL = settingsStore.applicationSupportDirectory
                .appendingPathComponent("Databases/oribar.sqlite3")
            resolvedSQLite = try? SQLiteStore(url: dbURL)
        }
        self.sqliteStore = resolvedSQLite
        self.usageRanker = resolvedSQLite.flatMap { try? UsageRanker(store: $0) }
        self.indexEngine = FileIndexEngine(store: resolvedSQLite, eagerLoad: eagerLoadFileIndex)
        self.appCatalog = AppCatalogProvider()
        self.appMenuProvider = AppMenuProvider(fetcher: appMenuFetcher)
        self.fileSearchProvider = LocalFileSearchProvider(indexEngine: indexEngine, settingsStore: settingsStore)
        self.fileNavigationProvider = FileNavigationProvider(settingsStore: settingsStore)
        self.bookmarkProvider = bookmarkLoader.map {
            BookmarkSearchProvider(settingsStore: settingsStore, loader: $0)
        } ?? BookmarkSearchProvider(settingsStore: settingsStore)
        self.openTabProvider = OpenTabSearchProvider(settingsStore: settingsStore, fetcher: tabFetcher)
        self.directLinkProvider = DirectLinkProvider(settingsStore: settingsStore)
        self.appleNotesProvider = AppleNotesProvider(dataSource: appleNotesDataSource)
        self.appleShortcutsProvider = AppleShortcutsProvider(runner: shortcutsRunner)
        self.integrationsProvider = ThirdPartyIntegrationsProvider(dataSource: deepIntegrationDataSource)
        self.windowService = WindowManagementService(settingsStore: settingsStore, driver: windowDriver)
        self.windowProvider = WindowManagementProvider(service: windowService, settingsStore: settingsStore)

        let createdNotesStore = resolvedSQLite.flatMap { try? OribarNotesStore(store: $0) }
        self.notesStore = createdNotesStore
        self.notesProvider = createdNotesStore.map { OribarNotesProvider(notesStore: $0) }
        self.vaultStore = vaultStore
        self.vaultProvider = vaultStore.map {
            VaultSearchProvider(
                vaultStore: $0,
                settingsStore: settingsStore,
                pasteboardWriter: vaultPasteboardWriter
            )
        }

        var allProviders: [SearchProvider] = [
            appCatalog,
            appMenuProvider,
            fileSearchProvider,
            fileNavigationProvider,
            bookmarkProvider,
            openTabProvider,
            directLinkProvider,
            appleNotesProvider,
            appleShortcutsProvider,
            integrationsProvider,
            windowProvider
        ]
        if let notesProvider {
            allProviders.append(notesProvider)
        }
        if let vaultProvider {
            allProviders.append(vaultProvider)
        }

        self.aggregator = SearchAggregator(
            providers: allProviders,
            settingsStore: settingsStore,
            usageRanker: usageRanker
        )
    }

    private let indexingLock = NSLock()
    private var backgroundRebuildTask: Task<Void, Never>?

    /// Starts initial background app/file indexing, provider warmup, and FSEvents incremental watching.
    public func startIndexing() async {
        let snap = settingsStore.snapshot
        if indexEngine.snapshotEntries().isEmpty {
            indexEngine.loadFromSQLite()
        }
        _ = appCatalog.refreshCatalog(paths: snap.appSearchPaths)
        indexEngine.startWatching(
            paths: snap.fileSearchPaths,
            exclusionPaths: snap.exclusionPaths,
            excludedFolderNames: Set(snap.excludedFolderNames),
            excludedSuffixes: snap.excludedSuffixes
        )
        aggregator.invalidateCache()

        // Pre-warm slow external/TCC/subprocess data sources asynchronously
        Task.detached(priority: .background) { [weak self] in
            guard let self else { return }
            self.bookmarkProvider.warmCacheAsync()
            self.openTabProvider.warmCacheAsync()
            self.appleNotesProvider.warmCacheAsync()
            self.appleShortcutsProvider.warmCacheAsync()
            self.integrationsProvider.warmCacheAsync()
        }

        // Rebuild local filesystem index at `.background` priority so cached SQLite results stay responsive
        let rebuildTask = Task.detached(priority: .background) { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let latestSnap = self.settingsStore.snapshot
            _ = await self.indexEngine.rebuildIndex(
                paths: latestSnap.fileSearchPaths,
                exclusionPaths: latestSnap.exclusionPaths,
                excludedFolderNames: Set(latestSnap.excludedFolderNames),
                excludedSuffixes: latestSnap.excludedSuffixes
            )
            self.aggregator.invalidateCache()
        }
        setBackgroundRebuildTask(rebuildTask)
    }

    private func setBackgroundRebuildTask(_ task: Task<Void, Never>?) {
        indexingLock.lock()
        backgroundRebuildTask?.cancel()
        backgroundRebuildTask = task
        indexingLock.unlock()
    }

    public func stopIndexing() {
        setBackgroundRebuildTask(nil)
        indexEngine.stopWatching()
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        let response = await aggregator.search(query: query, context: context)
        return response.items
    }

    public func searchAggregated(query: SearchQuery, context: SearchContext? = nil) async -> AggregatedSearchResponse {
        await aggregator.search(query: query, context: context)
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        await aggregator.enterExtension(item: item, subQuery: subQuery, context: context)
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        try await aggregator.execute(action: action, on: item)
    }
}
