import Foundation
import OribarCore
import Testing
@testable import OribarSearch

private struct MockAppMenuFetcher: AppMenuFetching {
    let trusted: Bool
    let appName: String
    let items: [AppMenuItemEntry]
    final class Box: @unchecked Sendable { var triggered: AppMenuItemEntry? }
    let triggeredBox = Box()

    func isAccessibilityTrusted() -> Bool { trusted }
    func fetchFrontmostMenuItems() -> (appName: String, bundleID: String?, items: [AppMenuItemEntry]) {
        (appName, "com.example.mock", items)
    }
    func triggerMenuItem(_ entry: AppMenuItemEntry) -> Bool {
        triggeredBox.triggered = entry
        return true
    }
}

@Suite("SearchAggregator, Apps, SystemSettings & AppMenu")
struct SearchAggregatorAndAppTests {
    private func makeTempBundle(
        in dir: URL,
        folderName: String,
        displayName: String,
        bundleID: String,
        zhLocalizedName: String? = nil
    ) throws -> URL {
        let appURL = dir.appendingPathComponent("\(folderName).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleDisplayName": displayName,
            "CFBundleName": displayName,
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": "1.0.0",
            "LSApplicationCategoryType": "public.app-category.productivity"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        if let zhLocalizedName {
            let zhDir = resources.appendingPathComponent("zh-Hans.lproj", isDirectory: true)
            try FileManager.default.createDirectory(at: zhDir, withIntermediateDirectories: true)
            let locPlist: [String: Any] = ["CFBundleDisplayName": zhLocalizedName, "CFBundleName": zhLocalizedName]
            let locData = try PropertyListSerialization.data(fromPropertyList: locPlist, format: .xml, options: 0)
            try locData.write(to: zhDir.appendingPathComponent("InfoPlist.strings"))
        }
        return appURL
    }

    @Test func pinyinLocalizedAndFuzzyAppSearchPlusSystemApps() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-fakeapps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        _ = try makeTempBundle(in: tempDir, folderName: "NeteaseMusic", displayName: "网易云音乐", bundleID: "com.netease.163music")
        _ = try makeTempBundle(in: tempDir, folderName: "SafariMock", displayName: "Safari", bundleID: "com.example.safari", zhLocalizedName: "浏览器")
        _ = try makeTempBundle(in: tempDir, folderName: "NotesMock", displayName: "Notes", bundleID: "com.example.notes", zhLocalizedName: "备忘录")

        let catalog = AppCatalogProvider()
        let context = SearchContext(
            maxResults: 50,
            fuzzyAppSearch: true,
            appSearchPaths: [tempDir.path, "/System/Applications", "/System/Applications/Utilities"]
        )

        // Full Pinyin & Initials
        let wyyResults = await catalog.search(query: SearchQuery(rawText: "wyy"), context: context)
        #expect(wyyResults.contains { $0.bundleIdentifier == "com.netease.163music" })

        let fullPinyin = await catalog.search(query: SearchQuery(rawText: "wangyiyun"), context: context)
        #expect(fullPinyin.first?.bundleIdentifier == "com.netease.163music")

        // Localized Chinese Pinyin (`llq` -> `浏览器` -> Safari; `bwl` -> `备忘录` -> Notes)
        let llqResults = await catalog.search(query: SearchQuery(rawText: "llq"), context: context)
        #expect(llqResults.contains { $0.bundleIdentifier == "com.example.safari" })

        let bwlResults = await catalog.search(query: SearchQuery(rawText: "bwl"), context: context)
        #expect(bwlResults.contains { $0.bundleIdentifier == "com.example.notes" })

        // Fuzzy subsequence (`sfri` -> `Safari`)
        let fuzzyResults = await catalog.search(query: SearchQuery(rawText: "sfri"), context: context)
        #expect(fuzzyResults.contains { $0.bundleIdentifier == "com.example.safari" })

        // Real macOS /System/Applications bundles scanned
        let calcResults = await catalog.search(query: SearchQuery(rawText: "Calculator"), context: context)
        #expect(calcResults.contains { $0.bundleIdentifier == "com.apple.calculator" })
    }

    @Test func systemSettingsPanesEnglishAndPinyinSearch() async {
        let catalog = AppCatalogProvider()
        let context = SearchContext(appSearchPaths: [])

        let displayResults = await catalog.search(query: SearchQuery(rawText: "xianshiqi"), context: context)
        #expect(displayResults.contains {
            $0.category == .systemSetting && $0.urlString == "x-apple.systempreferences:com.apple.Displays-Settings.extension"
        })

        let privacyResults = await catalog.search(query: SearchQuery(rawText: "Privacy"), context: context)
        #expect(privacyResults.contains {
            $0.category == .systemSetting && $0.urlString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        })
    }

    @Test func appMenuScannerSearchTriggerAndPermissionNotice() async throws {
        let untrustedFetcher = MockAppMenuFetcher(trusted: false, appName: "Xcode", items: [])
        let untrustedProvider = AppMenuProvider(fetcher: untrustedFetcher)
        let deniedItems = await untrustedProvider.search(
            query: SearchQuery(rawText: "cd", activeExtensionID: "APP_MENU"),
            context: SearchContext()
        )
        #expect(deniedItems.first?.id == "appmenu:permission_required")

        let menuEntry = AppMenuItemEntry(
            title: "New Tab",
            breadcrumb: "File › New Tab",
            shortcut: "⌘T",
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            pathIndices: [1, 0]
        )
        let chineseEntry = AppMenuItemEntry(
            title: "新建标签页",
            breadcrumb: "文件 › 新建标签页",
            shortcut: "⌘T",
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            pathIndices: [1, 1]
        )
        let trustedFetcher = MockAppMenuFetcher(trusted: true, appName: "Safari", items: [menuEntry, chineseEntry])
        let provider = AppMenuProvider(fetcher: trustedFetcher)

        let hits = await provider.search(query: SearchQuery(rawText: "cd xjbqy"), context: SearchContext())
        #expect(hits.contains { $0.title.contains("新建标签页") })
        let target = try #require(hits.first)
        let action = try #require(target.actions.first)
        let result = try await provider.execute(action: action, on: target)
        #expect(result.shouldDismissLauncher == true)
        #expect(trustedFetcher.triggeredBox.triggered?.title == "新建标签页")
    }

    @Test func aggregatorCachingLatencyAliasesHotkeysFrecencyBooleanAndModes() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-agg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: tempDir)
        let sqlite = try SQLiteStore.inMemory()
        let ranker = try UsageRanker(store: sqlite)

        let appA = SearchItem(id: "app:alpha", title: "Alpha Studio", subtitle: "Design", category: .app, keywords: ["design", "studio"], score: 700)
        let appB = SearchItem(id: "app:beta", title: "Beta Terminal", subtitle: "Shell", category: .app, keywords: ["shell", "terminal"], score: 720)
        let docA = SearchItem(id: "file:/tmp/alpha_report.pdf", title: "alpha_report.pdf", subtitle: "~/Documents", category: .file, keywords: ["pdf", "report"], score: 650)
        let webA = SearchItem(id: "dl:go", title: "Google Search", category: .directLink, score: 200)

        struct StaticProvider: SearchProvider {
            let providerID: String
            let displayName = "Static"
            let supportedCategories: [SearchCategory] = [.app, .file, .directLink]
            let items: [SearchItem]

            func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
                let spec = ParsedQuerySpec(query: query)
                return items.compactMap { item in
                    guard let eval = SearchQueryMatcher.evaluate(
                        spec: spec,
                        title: item.title,
                        subtitle: item.subtitle,
                        keywords: item.keywords,
                        fileExtension: (item.title as NSString).pathExtension.lowercased(),
                        fuzzyEnabled: context.fuzzyAppSearch
                    ) else {
                        return nil
                    }
                    var copy = item
                    copy.score = eval.score
                    copy.matchRanges = eval.matchRanges
                    return copy
                }
            }

            func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
                ActionExecutionResult(shouldDismissLauncher: true)
            }
        }

        // Configure custom alias + per-item hotkey on appA
        let hk = HotkeyDescriptor(keyCode: 0, modifiers: [.command, .option])
        settings.update { snap in
            snap.aliases = [
                CustomAliasConfig(targetItemID: "app:alpha", displayName: "Alpha Studio", alias: "alx", openHotkey: hk)
            ]
        }

        let aggregator = SearchAggregator(
            providers: [StaticProvider(providerID: "static", items: [appA, appB, docA, webA])],
            settingsStore: settings,
            usageRanker: ranker
        )

        // Boolean OR `|`
        let orResp = await aggregator.search(query: SearchQuery(rawText: "Alpha | Beta"))
        #expect(orResp.items.contains { $0.id == "app:alpha" })
        #expect(orResp.items.contains { $0.id == "app:beta" })

        // Boolean AND `&`
        let andResp = await aggregator.search(query: SearchQuery(rawText: "Alpha & Design"))
        #expect(andResp.items.map(\.id) == ["app:alpha"])

        // Extension-first shorthand (`pdf alpha`)
        let extFirstResp = await aggregator.search(query: SearchQuery(rawText: "pdf alpha"))
        #expect(extFirstResp.items.first?.id == "file:/tmp/alpha_report.pdf")

        // Alias pinning (`alx` pins `app:alpha` to #1)
        let aliasResp = await aggregator.search(query: SearchQuery(rawText: "alx"))
        #expect(aliasResp.items.first?.id == "app:alpha")

        // Per-item hotkey lookup
        let hkMatch = aggregator.aliasConfig(matchingHotkey: hk)
        #expect(hkMatch?.config.targetItemID == "app:alpha")
        #expect(hkMatch?.isEnterExtension == false)

        // SearchMode section ordering: docsFirst vs appsFirst
        let docsFirst = await aggregator.search(query: SearchQuery(rawText: "alpha", mode: .docsFirst))
        #expect(docsFirst.sections.first?.group == .documents)
        let appsFirst = await aggregator.search(query: SearchQuery(rawText: "alpha", mode: .appsFirst))
        #expect(appsFirst.sections.first?.group == .appsAndExtensions)

        // Cached query latency (< 15ms)
        _ = await aggregator.search(query: SearchQuery(rawText: "alpha", mode: .hybrid))
        let cachedResp = await aggregator.search(query: SearchQuery(rawText: "alpha", mode: .hybrid))
        #expect(cachedResp.wasCacheHit == true)
        #expect(cachedResp.durationMs < 15.0)

        // UsageRanker frecency boost overrides alphabetical/default order
        try ranker.recordLaunch(itemID: "app:beta")
        try ranker.recordLaunch(itemID: "app:beta")
        try ranker.recordLaunch(itemID: "app:beta")
        aggregator.invalidateCache()
        let frecencyResp = await aggregator.search(query: SearchQuery(rawText: "Alpha | Beta"))
        #expect(frecencyResp.items.first?.id == "app:beta")
    }
}
