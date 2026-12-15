import Foundation
import OribarCore
import Testing
@testable import OribarSearch

private struct StubModuleTabFetcher: BrowserTabFetching {
    func fetchOpenTabs() -> [OpenTabEntry] { [] }
    func activateTab(_ tab: OpenTabEntry) -> Bool { false }
}

private struct StubModuleNotesSource: AppleNotesDataSource {
    func fetchNotes() -> [AppleNoteRecord] { [] }
    func openNote(id: String) -> Bool { false }
    func createNote(title: String, body: String) -> Bool { false }
    func deleteNote(id: String) -> Bool { false }
}

private struct StubModuleShortcutsRunner: ShortcutsCommandRunning {
    func listShortcutNames() -> [String] { ["Deploy Release"] }
    func runShortcut(name: String, input: String?) -> (exitCode: Int32, output: String) { (0, "ok") }
    func openShortcutInApp(name: String) -> Bool { true }
}

private struct StubModuleDeepSource: DeepIntegrationDataSource {
    func detectAvailability(homeDirectory: String) -> [DeepIntegrationKind: IntegrationAvailability] { [:] }
    func fetchRecords(homeDirectory: String) -> [DeepIntegrationRecord] { [] }
    func fetchContacts() -> [ContactRecord] { [] }
}

@Suite("OribarSearchModule Integration")
struct OribarSearchModuleTests {
    @Test func moduleWiresAllProvidersAndExecutesEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-mod-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: tempDir)
        let sqlite = try SQLiteStore.inMemory()

        let module = OribarSearchModule(
            settingsStore: settings,
            sqliteStore: sqlite,
            appMenuFetcher: MockModuleMenuFetcher(),
            tabFetcher: StubModuleTabFetcher(),
            appleNotesDataSource: StubModuleNotesSource(),
            shortcutsRunner: StubModuleShortcutsRunner(),
            deepIntegrationDataSource: StubModuleDeepSource(),
            bookmarkLoader: {
                [BookmarkEntry(title: "Oribar Docs", urlString: "https://example.com/docs", folderPath: "Tools", browser: .safari)]
            }
        )
        #expect(module.providerID == "io.oribar.search")

        let notesStore = try #require(module.notesStore)
        _ = try notesStore.createNote(title: "Release Checklist", markdownBody: "Verify SearchAggregator")

        let ctx = SearchContext(appSearchPaths: [], fileSearchPaths: [])
        let response = await module.searchAggregated(query: SearchQuery(rawText: "Release"), context: ctx)
        #expect(response.items.contains { $0.category == .note && $0.title == "Release Checklist" })
        #expect(response.items.contains { $0.category == .shortcut && $0.title == "Deploy Release" })

        let bmkResponse = await module.searchAggregated(query: SearchQuery(rawText: "sq Oribar"), context: ctx)
        #expect(bmkResponse.items.contains { $0.category == .bookmark && $0.title == "Oribar Docs" })
    }
}

private struct MockModuleMenuFetcher: AppMenuFetching {
    func isAccessibilityTrusted() -> Bool { false }
    func fetchFrontmostMenuItems() -> (appName: String, bundleID: String?, items: [AppMenuItemEntry]) { ("", nil, []) }
    func triggerMenuItem(_ entry: AppMenuItemEntry) -> Bool { false }
}
