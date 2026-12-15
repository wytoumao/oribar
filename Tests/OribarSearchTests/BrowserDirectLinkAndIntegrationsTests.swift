import Foundation
import OribarCore
import Testing
@testable import OribarSearch

private struct MockTabFetcher: BrowserTabFetching {
    let tabs: [OpenTabEntry]
    final class Box: @unchecked Sendable { var activated: OpenTabEntry? }
    let box = Box()

    func fetchOpenTabs() -> [OpenTabEntry] { tabs }
    func activateTab(_ tab: OpenTabEntry) -> Bool {
        box.activated = tab
        return true
    }
}

private struct MockAppleNotesSource: AppleNotesDataSource {
    let notes: [AppleNoteRecord]
    final class Box: @unchecked Sendable { var openedID: String?; var deletedID: String? }
    let box = Box()

    func fetchNotes() -> [AppleNoteRecord] { notes }
    func openNote(id: String) -> Bool { box.openedID = id; return true }
    func createNote(title: String, body: String) -> Bool { true }
    func deleteNote(id: String) -> Bool { box.deletedID = id; return true }
}

private struct MockShortcutsRunner: ShortcutsCommandRunning {
    let names: [String]
    final class Box: @unchecked Sendable { var ranName: String?; var ranInput: String? }
    let box = Box()

    func listShortcutNames() -> [String] { names }
    func runShortcut(name: String, input: String?) -> (exitCode: Int32, output: String) {
        box.ranName = name
        box.ranInput = input
        return (0, "Shortcut OK: \(name)")
    }
    func openShortcutInApp(name: String) -> Bool { true }
}

private struct MockDeepIntegrationSource: DeepIntegrationDataSource {
    let availability: [DeepIntegrationKind: IntegrationAvailability]
    let records: [DeepIntegrationRecord]
    let contacts: [ContactRecord]

    func detectAvailability(homeDirectory: String) -> [DeepIntegrationKind: IntegrationAvailability] { availability }
    func fetchRecords(homeDirectory: String) -> [DeepIntegrationRecord] { records }
    func fetchContacts() -> [ContactRecord] { contacts }
}

@Suite("Bookmarks, Tabs, DirectLinks & Deep Integrations")
struct BrowserDirectLinkAndIntegrationsTests {
    @Test func safariChromeAndFirefoxBookmarkParsingAndSearch() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-bmk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Safari Bookmarks.plist
        let safariDict: [String: Any] = [
            "WebBookmarkType": "WebBookmarkTypeList",
            "Title": "Root",
            "Children": [
                [
                    "WebBookmarkType": "WebBookmarkTypeList",
                    "Title": "开发文档",
                    "Children": [
                        [
                            "WebBookmarkType": "WebBookmarkTypeLeaf",
                            "URLString": "https://developer.apple.com/documentation",
                            "URIDictionary": ["title": "苹果开发者文档"]
                        ]
                    ]
                ]
            ]
        ]
        let safariData = try PropertyListSerialization.data(fromPropertyList: safariDict, format: .binary, options: 0)
        let safariBookmarks = try BookmarkParser.parseSafariBookmarks(data: safariData)
        #expect(safariBookmarks.count == 1)
        #expect(safariBookmarks.first?.title == "苹果开发者文档")
        #expect(safariBookmarks.first?.folderPath.contains("开发文档") == true)

        // 2. Chromium Bookmarks JSON (Chrome/Edge/Arc/Brave)
        let chromeJSON: [String: Any] = [
            "roots": [
                "bookmark_bar": [
                    "type": "folder",
                    "name": "Bookmarks Bar",
                    "children": [
                        [
                            "type": "folder",
                            "name": "Swift",
                            "children": [
                                ["type": "url", "name": "Swift.org", "url": "https://www.swift.org"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let chromeData = try JSONSerialization.data(withJSONObject: chromeJSON)
        let chromeBookmarks = try BookmarkParser.parseChromiumBookmarks(data: chromeData, browser: .chrome)
        #expect(chromeBookmarks.count == 1)
        #expect(chromeBookmarks.first?.title == "Swift.org")
        #expect(chromeBookmarks.first?.folderPath == "Bookmarks Bar / Swift")

        // 3. Firefox places.sqlite (read-only copy reader)
        let placesURL = tempDir.appendingPathComponent("places.sqlite")
        let ffStore = try SQLiteStore(url: placesURL, enableWAL: false)
        try ffStore.execute("""
            CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, title TEXT);
            INSERT INTO moz_places (id, url) VALUES (10, 'https://github.com/swiftlang/swift');
            INSERT INTO moz_bookmarks (id, type, fk, parent, title) VALUES (1, 2, NULL, 0, 'Toolbar');
            INSERT INTO moz_bookmarks (id, type, fk, parent, title) VALUES (2, 1, 10, 1, 'Swift Repo');
            """)
        let ffBookmarks = try BookmarkParser.parseFirefoxPlacesSQLite(at: placesURL, browser: .firefox)
        #expect(ffBookmarks.count == 1)
        #expect(ffBookmarks.first?.title == "Swift Repo")
        #expect(ffBookmarks.first?.folderPath == "Toolbar")

        // 4. BookmarkSearchProvider Pinyin + `sq` extension search
        let all = safariBookmarks + chromeBookmarks + ffBookmarks
        let provider = BookmarkSearchProvider(loader: { all })
        let pinyinResults = await provider.search(query: SearchQuery(rawText: "sq pgkfz"), context: SearchContext())
        #expect(pinyinResults.contains { $0.urlString == "https://developer.apple.com/documentation" })
    }

    @Test func openTabSearchAndSwitch() async throws {
        let tab = OpenTabEntry(
            title: "项目周报文档",
            urlString: "https://docs.example.com/weekly",
            browser: .arc,
            windowIndex: 1,
            tabIndex: 3
        )
        let fetcher = MockTabFetcher(tabs: [tab])
        let provider = OpenTabSearchProvider(fetcher: fetcher)

        let hits = await provider.search(query: SearchQuery(rawText: "xmzb"), context: SearchContext())
        let matched = try #require(hits.first)
        #expect(matched.category == .openTab)
        let openAction = try #require(matched.actions.first { $0.kind == .open })
        let exec = try await provider.execute(action: openAction, on: matched)
        #expect(exec.shouldDismissLauncher == true)
        #expect(fetcher.box.activated?.tabIndex == 3)
    }

    @Test func directLinksMultiParamTemplatesFallbackRawURLAndHotList() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-dl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: tempDir)
        let multiParam = DirectLinkConfig(
            id: "dl:repo",
            displayName: "GitHub Repo",
            keyword: "repo",
            urls: ["https://github.com/{org}/{repo}"],
            fallbackURL: "https://github.com/explore"
        )
        settings.update { snap in
            snap.directLinks.append(multiParam)
        }

        let hotList = HotListService()
        let provider = DirectLinkProvider(settingsStore: settings, hotListService: hotList)

        // Single query template (`bd swift concurrency`)
        let bdHits = await provider.search(query: SearchQuery(rawText: "bd swift concurrency"), context: SearchContext())
        let bdItem = try #require(bdHits.first { $0.id.contains("bd") || $0.title.contains("Baidu") })
        #expect(bdItem.urlString == "https://www.baidu.com/s?wd=swift%20concurrency")

        // Multi-parameter template (`repo apple swift`)
        let repoHits = await provider.search(query: SearchQuery(rawText: "repo apple swift"), context: SearchContext())
        let repoItem = try #require(repoHits.first { $0.title.contains("GitHub Repo") })
        #expect(repoItem.urlString == "https://github.com/apple/swift")

        // Empty query -> fallback URL + HotList preview (`bd`)
        let emptyBDHits = await provider.search(query: SearchQuery(rawText: "bd"), context: SearchContext())
        let emptyBD = try #require(emptyBDHits.first)
        #expect(emptyBD.urlString == "https://www.baidu.com")
        if case .hotList(_, let entries, let isLive) = emptyBD.preview {
            #expect(!entries.isEmpty)
            #expect(isLive == false)
        } else {
            Issue.record("Expected HotList preview for empty Baidu direct link")
        }

        // Raw URL paste + Save to Direct Links action
        let rawHits = await provider.search(query: SearchQuery(rawText: "https://example.com/integrations"), context: SearchContext())
        let rawItem = try #require(rawHits.first)
        let saveAction = try #require(rawItem.actions.first { $0.kind == .saveDirectLink })
        _ = try await provider.execute(action: saveAction, on: rawItem)
        #expect(settings.snapshot.directLinks.contains { $0.urls.contains("https://example.com/integrations") })
    }

    @Test func appleNotesShortcutsAndThirdPartyDatabases() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-deep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Apple Notes
        let notesSrc = MockAppleNotesSource(notes: [
            AppleNoteRecord(id: "note-1", title: "系统架构设计", body: "Modular SwiftPM layout", folder: "Engineering")
        ])
        let notesProvider = AppleNotesProvider(dataSource: notesSrc)
        let noteHits = await notesProvider.search(query: SearchQuery(rawText: "xtjgsj"), context: SearchContext())
        let noteItem = try #require(noteHits.first)
        let openNoteAct = try #require(noteItem.actions.first { $0.kind == .open })
        _ = try await notesProvider.execute(action: openNoteAct, on: noteItem)
        #expect(notesSrc.box.openedID == "note-1")

        // Apple Shortcuts
        let scRunner = MockShortcutsRunner(names: ["Daily Standup Summary", "Compress Images"])
        let scProvider = AppleShortcutsProvider(runner: scRunner)
        let scHits = await scProvider.search(query: SearchQuery(rawText: "Standup"), context: SearchContext())
        let scItem = try #require(scHits.first)
        let subItems = await scProvider.enterExtension(item: scItem, subQuery: "Sprint 12", context: SearchContext())
        let runAct = try #require(subItems.first?.actions.first { $0.kind == .runShortcut })
        let scExec = try await scProvider.execute(action: runAct, on: try #require(subItems.first))
        #expect(scExec.shouldDismissLauncher == true)
        #expect(scRunner.box.ranName == "Daily Standup Summary")
        #expect(scRunner.box.ranInput == "Sprint 12")

        // Real Bear SQLite, Obsidian JSON + Markdown, Dash docSet.dsidx, Zotero zotero.sqlite
        let bearDB = tempDir.appendingPathComponent("bear.sqlite")
        let bearStore = try SQLiteStore(url: bearDB, enableWAL: false)
        try bearStore.execute("""
            CREATE TABLE ZSFNOTE (ZUNIQUEIDENTIFIER TEXT, ZTITLE TEXT, ZTEXT TEXT, ZTRASHED INTEGER, ZARCHIVED INTEGER, ZMODIFICATIONDATE REAL);
            INSERT INTO ZSFNOTE VALUES ('bear-uid-1', 'Bear Architecture', '# Bear\nDetails', 0, 0, 100.0);
            """)
        let bearRecs = LiveDeepIntegrationDataSource.readBearNotes(sqlitePath: bearDB.path)
        #expect(bearRecs.first?.deepLinkURL == "bear://x-callback-url/open-note?id=bear-uid-1")

        let vaultDir = tempDir.appendingPathComponent("MyVault", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        try Data("# Obsidian Idea\nContent".utf8).write(to: vaultDir.appendingPathComponent("Obsidian Idea.md"))
        let obsidianJSON = tempDir.appendingPathComponent("obsidian.json")
        try JSONSerialization.data(withJSONObject: ["vaults": ["v1": ["path": vaultDir.path]]]).write(to: obsidianJSON)
        let obsRecs = LiveDeepIntegrationDataSource.readObsidianVaults(configPath: obsidianJSON.path)
        #expect(obsRecs.first?.title == "Obsidian Idea")
        #expect(obsRecs.first?.deepLinkURL.hasPrefix("obsidian://open?vault=MyVault") == true)

        let docsetsDir = tempDir.appendingPathComponent("DocSets", isDirectory: true)
        let dsidxRes = docsetsDir.appendingPathComponent("Swift.docset/Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: dsidxRes, withIntermediateDirectories: true)
        let dashDB = try SQLiteStore(url: dsidxRes.appendingPathComponent("docSet.dsidx"), enableWAL: false)
        try dashDB.execute("CREATE TABLE searchIndex (id INTEGER PRIMARY KEY, name TEXT, type TEXT, path TEXT); INSERT INTO searchIndex VALUES (1, 'NSWorkspace', 'Class', 'NSWorkspace.html');")
        let dashRecs = LiveDeepIntegrationDataSource.readDashDocsets(docsetsDir: docsetsDir.path)
        #expect(dashRecs.first?.deepLinkURL == "dash://Swift:NSWorkspace")

        let zoteroDB = tempDir.appendingPathComponent("zotero.sqlite")
        let zStore = try SQLiteStore(url: zoteroDB, enableWAL: false)
        try zStore.execute("""
            CREATE TABLE items (itemID INTEGER PRIMARY KEY, key TEXT);
            CREATE TABLE fields (fieldID INTEGER PRIMARY KEY, fieldName TEXT);
            CREATE TABLE itemDataValues (valueID INTEGER PRIMARY KEY, value TEXT);
            CREATE TABLE itemData (itemID INTEGER, fieldID INTEGER, valueID INTEGER);
            INSERT INTO items VALUES (1, 'ZOTKEY1');
            INSERT INTO fields VALUES (1, 'title');
            INSERT INTO itemDataValues VALUES (1, 'Attention Is All You Need');
            INSERT INTO itemData VALUES (1, 1, 1);
            """)
        let zRecs = LiveDeepIntegrationDataSource.readZoteroItems(sqlitePath: zoteroDB.path)
        #expect(zRecs.first?.title == "Attention Is All You Need")

        // Contacts (`dh`) Pinyin search & graceful unavailable check
        let mockDeep = MockDeepIntegrationSource(
            availability: [.bear: IntegrationAvailability(kind: .bear, isAvailable: false, detail: "Bear not installed")],
            records: bearRecs + obsRecs,
            contacts: [ContactRecord(id: "c1", fullName: "张三", phones: ["13800138000"], emails: ["zhangsan@example.com"])]
        )
        let intProvider = ThirdPartyIntegrationsProvider(dataSource: mockDeep)
        let contactHits = await intProvider.search(query: SearchQuery(rawText: "dh zs"), context: SearchContext())
        #expect(contactHits.first?.title == "张三")
        let unavailHits = await intProvider.search(query: SearchQuery(rawText: "bear"), context: SearchContext())
        #expect(unavailHits.first?.subtitle.contains("not installed") == true)
    }

    @Test func exactDirectLinkKeywordRanksAboveFuzzyAppsAndHotListShows() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-dl-rank-\(UUID().uuidString)", isDirectory: true)
        let bundleDir = tempDir.appendingPathComponent("BundleTool.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let infoPlist: [String: Any] = [
            "CFBundleName": "BundleTool",
            "CFBundleDisplayName": "BundleTool",
            "CFBundleIdentifier": "com.example.bda2648.bd",
            "CFBundlePackageType": "APPL"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: bundleDir.appendingPathComponent("Info.plist"))

        let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: tempDir)
        settings.update { snap in
            snap.appSearchPaths = [tempDir.path, "/Applications", "/System/Applications"]
        }
        let appProvider = AppCatalogProvider()
        let dlProvider = DirectLinkProvider(settingsStore: settings, hotListService: HotListService())
        let aggregator = SearchAggregator(providers: [appProvider, dlProvider], settingsStore: settings)
        let response = await aggregator.search(query: SearchQuery(rawText: "bd"))
        let bdRank = response.items.firstIndex { $0.id.hasPrefix("directlink:") && $0.title.contains("bd") }
        #expect(bdRank != nil)
        #expect((bdRank ?? 999) <= 2)
        if let first = bdRank.map({ response.items[$0] }), case .hotList(_, let entries, _) = first.preview {
            #expect(!entries.isEmpty)
        } else {
            Issue.record("Expected Baidu hotList preview on bd direct link")
        }
    }
}
