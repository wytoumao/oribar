import Foundation
import Testing
@testable import OribarAppRuntime
@testable import OribarCore
@testable import OribarExtensions
@testable import OribarSearch
@testable import OribarUI

// Looking up an IP address in the Launcher, the way a person does it: type, press Tab, read the row (BUG-O44, BUG-O45),
// and typing inside a row opened with Tab (BUG-O46). The real search modules run; only the network and other apps' data
// are stand-ins, and no action is carried out. The bug-replay gate copies this file alone into the buggy commit's
// worktree, so it uses only APIs that existed there.
@Suite("Public IP lookup and typing after Tab (BUG-O44, BUG-O45, BUG-O46)", .serialized)
struct PublicIPLookupRegressionTests {
    // MARK: - Stand-ins

    /// Answers the way the real services did when asked with curl on 2026-12-25, so a lookup that the real service
    /// refuses fails here as well. The mock that let BUG-O44 through said "success" to any address.
    private final class RecordedIPServices: HTTPTransport, @unchecked Sendable {
        /// Stands for this Mac's public address (203.0.113.0/24 is reserved for documentation).
        static let ownAddress = "203.0.113.7"

        private let isOffline: Bool
        private let lock = NSLock()
        private var asked: [String] = []

        init(isOffline: Bool = false) { self.isOffline = isOffline }

        /// The addresses asked about, in order; "own" stands for a request that names none.
        var lookedUp: [String] {
            lock.lock()
            defer { lock.unlock() }
            return asked
        }

        private func note(_ address: String) {
            lock.lock()
            asked.append(address.isEmpty ? "own" : address)
            lock.unlock()
        }

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!
            // App Transport Security stops plain http in the app.
            guard url.scheme == "https" else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
            let address = url.path.split(separator: "/").map(String.init).last { $0 != "json" } ?? ""
            switch url.host {
            case "ip-api.com":
                note(address)
                return Self.reply(url, 403, #"{"status":"fail","message":"SSL unavailable for this endpoint, order a key at https://members.ip-api.com/"}"#)
            case "ipwho.is":
                note(address)
                if isOffline { throw URLError(.notConnectedToInternet) }
                switch address {
                case "":
                    return Self.reply(url, 200, #"{"ip":"203.0.113.7","success":true,"country":"Malaysia","region":"Kuala Lumpur","city":"Kuala Lumpur","connection":{"asn":64500,"org":"Example Broadband","isp":"Example Broadband","domain":"example.net","type":"isp","rir":"apnic"}}"#)
                case "8.8.8.8":
                    return Self.reply(url, 200, #"{"ip":"8.8.8.8","success":true,"country":"United States","region":"California","city":"San Jose","connection":{"asn":15169,"org":"Google LLC","isp":"Google LLC","domain":"google.com","type":"hosting","rir":"arin"}}"#)
                case "2001:4860:4860::8888":
                    return Self.reply(url, 200, #"{"ip":"2001:4860:4860::8888","success":true,"country":"United States","region":"California","city":"San Francisco","connection":{"asn":15169,"org":"Google LLC","isp":"Google LLC","domain":"google.com","type":"hosting","rir":"arin"}}"#)
                case "1.1.1.1":
                    return Self.reply(url, 200, #"{"ip":"1.1.1.1","success":true,"country":"Australia","region":"Queensland","city":"Brisbane","connection":{"asn":13335,"org":"Cloudflare, Inc.","isp":"Cloudflare, Inc.","domain":"cloudflare.com","type":"hosting","rir":"arin"}}"#)
                default:
                    return Self.reply(url, 200, #"{"ip":"\#(address)","success":false,"message":"Reserved range"}"#)
                }
            default:
                throw URLError(.cannotFindHost)
            }
        }

        func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
            throw HTTPTransportError.invalidResponse
        }

        private static func reply(_ url: URL, _ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    /// The real search, but what a row would do is written down instead of done: no process ends, no page opens.
    private final class HandsOff: LauncherSearchServicing, @unchecked Sendable {
        private let real: LauncherSearchServicing
        private let lock = NSLock()
        private var actions: [String] = []

        init(_ real: LauncherSearchServicing) { self.real = real }

        var carriedOut: [String] {
            lock.lock()
            defer { lock.unlock() }
            return actions
        }

        private func note(_ action: String) {
            lock.lock()
            actions.append(action)
            lock.unlock()
        }

        func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
            await real.search(query: query, context: context)
        }

        func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
            await real.enterExtension(item: item, subQuery: subQuery, context: context)
        }

        func defaultSuggestions(mode: SearchMode) async -> [SearchItem] { [] }

        func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
            note("\(action.title): \(item.title)")
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    private struct NoTabs: BrowserTabFetching {
        func fetchOpenTabs() -> [OpenTabEntry] { [] }
        func activateTab(_ tab: OpenTabEntry) -> Bool { false }
    }

    private struct NoAppleNotes: AppleNotesDataSource {
        func fetchNotes() -> [AppleNoteRecord] { [] }
        func openNote(id: String) -> Bool { false }
        func createNote(title: String, body: String) -> Bool { false }
        func deleteNote(id: String) -> Bool { false }
    }

    private struct NoShortcuts: ShortcutsCommandRunning {
        func listShortcutNames() -> [String] { [] }
        func runShortcut(name: String, input: String?) -> (exitCode: Int32, output: String) { (0, "") }
        func openShortcutInApp(name: String) -> Bool { false }
    }

    private struct NoIntegrations: DeepIntegrationDataSource {
        func detectAvailability(homeDirectory: String) -> [DeepIntegrationKind: IntegrationAvailability] { [:] }
        func fetchRecords(homeDirectory: String) -> [DeepIntegrationRecord] { [] }
        func fetchContacts() -> [ContactRecord] { [] }
    }

    private struct NoMenus: AppMenuFetching {
        func isAccessibilityTrusted() -> Bool { false }
        func fetchFrontmostMenuItems() -> (appName: String, bundleID: String?, items: [AppMenuItemEntry]) { ("", nil, []) }
        func triggerMenuItem(_ entry: AppMenuItemEntry) -> Bool { false }
    }

    // MARK: - A person at the Launcher

    @MainActor
    private final class Launcher {
        let network: RecordedIPServices
        private let service: HandsOff
        private let viewModel: LauncherViewModel
        private let rootDir: URL

        init(isOffline: Bool = false) throws {
            rootDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-ip-lookup-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
            let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: rootDir)
            let database = try SQLiteStore.inMemory()
            network = RecordedIPServices(isOffline: isOffline)
            let searchModule = OribarSearchModule(
                settingsStore: settings,
                sqliteStore: database,
                eagerLoadFileIndex: false,
                appMenuFetcher: NoMenus(),
                tabFetcher: NoTabs(),
                appleNotesDataSource: NoAppleNotes(),
                shortcutsRunner: NoShortcuts(),
                deepIntegrationDataSource: NoIntegrations(),
                bookmarkLoader: {
                    [
                        BookmarkEntry(title: "Paper cranes", urlString: "https://example.com/cranes", folderPath: "Origami", browser: .safari),
                        BookmarkEntry(title: "Train times", urlString: "https://example.com/trains", folderPath: "Travel", browser: .safari)
                    ]
                }
            )
            let extensions = OribarExtensionsModule(sqliteStore: database, settingsStore: settings, transport: network)
            searchModule.aggregator.registerProvider(extensions)
            service = HandsOff(LauncherSearchAdapter(searchModule: searchModule, extensionsModule: extensions))
            viewModel = LauncherViewModel(searchService: service, settingsStore: settings)
        }

        func close() { try? FileManager.default.removeItem(at: rootDir) }

        var rows: [SearchItem] { viewModel.items }
        var carriedOut: [String] { service.carriedOut }
        /// Everything the first row says, the preview beside it included.
        var firstRowText: String {
            guard let row = rows.first else { return "(no row)" }
            var parts = [row.title, row.subtitle]
            if case .metadata(let title, let subtitle, _, let details) = row.preview {
                parts += [title, subtitle ?? ""] + details.map { "\($0.label): \($0.value)" }
            }
            return parts.joined(separator: " | ")
        }

        func type(_ text: String) async throws {
            viewModel.queryText = text
            try await settle()
        }

        /// Types one character after the other, 60 ms apart, like fingers do.
        func typeSlowly(_ text: String) async throws {
            for end in text.indices {
                viewModel.queryText = String(text[...end])
                try await Task.sleep(nanoseconds: 60_000_000)
            }
            try await settle()
        }

        /// Types the text at once and presses Return before the Launcher had time to search for it.
        func typeAndPressReturnAtOnce(_ text: String) async throws {
            viewModel.queryText = text
            viewModel.executeSelectedAction()
            try await settle()
            // An action starts in a task of its own.
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        func pressReturn() async throws {
            viewModel.executeSelectedAction()
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        func pressTab() async throws {
            viewModel.enterSecondaryModeForSelection()
            try await settle()
        }

        func pressShiftTab() async throws {
            viewModel.exitSecondaryModeOrNavigateUp()
            try await settle()
        }

        private func settle() async throws {
            let deadline = Date().addingTimeInterval(15)
            repeat { try await Task.sleep(nanoseconds: 20_000_000) } while viewModel.isSearching && Date() < deadline
            try #require(!viewModel.isSearching, "the Launcher was still searching after 15 s")
        }
    }

    // MARK: - BUG-O44: the lookup itself

    @Test @MainActor
    func tabOnTheIPRowShowsWhereThePublicAddressIs() async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("ip")
        let offered: Bool = launcher.rows.first?.id == "ext.devtools.ip"
        #expect(offered, "precondition: typing `ip` puts the IP row first (got \(launcher.firstRowText))")

        try await launcher.pressTab()
        let text = launcher.firstRowText
        let hasAddress: Bool = text.contains("Public IP: \(RecordedIPServices.ownAddress)")
        let hasPlace: Bool = text.contains("Kuala Lumpur, Malaysia · Example Broadband") && text.contains("ASN: AS64500")
        #expect(hasAddress && hasPlace, "BUG-O44: `ip` + Tab did not show the public address and where it is: \(text)")
        #expect(launcher.network.lookedUp == ["own"], "one Tab is one request")
    }

    @Test @MainActor
    func offlineTheIPRowSaysSoInsteadOfShowingTheLocalAddress() async throws {
        let launcher = try Launcher(isOffline: true)
        defer { launcher.close() }
        try await launcher.type("ip")
        try await launcher.pressTab()
        let text = launcher.firstRowText
        #expect(text.hasPrefix("Public IP Unavailable | Offline ("), "\(text)")
        for local in IPLookupTool.localInterfaces() {
            #expect(!text.contains(local.address), "the address \(local.address) of \(local.interfaceName) is not the public one: \(text)")
        }
        #expect(launcher.rows.first?.actions.isEmpty == true, "there is no address to copy")
    }

    // MARK: - BUG-O45: which address is looked up

    @Test @MainActor
    func tabAfterTypingAnAddressLooksUpThatAddress() async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("ip 8.8.8.8")
        let offered: Bool = launcher.rows.first?.title == "IP Lookup: 8.8.8.8"
        #expect(offered, "precondition: typing `ip 8.8.8.8` offers to look it up (got \(launcher.firstRowText))")

        try await launcher.pressTab()
        let asked = launcher.network.lookedUp
        let askedForIt: Bool = asked == ["8.8.8.8"]
        #expect(askedForIt, "BUG-O45: Tab on \"IP Lookup: 8.8.8.8\" looked up \(asked) instead of 8.8.8.8")
        let text = launcher.firstRowText
        #expect(text.contains("IP Lookup: 8.8.8.8 | San Jose, California, United States · Google LLC"), "\(text)")
    }

    @Test @MainActor
    func aPastedIPv6AddressIsLookedUpToo() async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("2001:4860:4860::8888")
        try await launcher.pressTab()
        #expect(launcher.network.lookedUp == ["2001:4860:4860::8888"])
        #expect(launcher.firstRowText.contains("San Francisco, California, United States"), "\(launcher.firstRowText)")
    }

    @Test(arguments: ["192.168.1.1", "10.0.0.8", "127.0.0.1", "fe80::1", "fd00::1", "8.8.8", "example.com"]) @MainActor
    func onlyCompletePublicAddressesLeaveTheMac(address: String) async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("ip \(address)")
        try await launcher.pressTab()
        #expect(launcher.network.lookedUp == [], "\(address) was sent to the lookup service")
        #expect(launcher.firstRowText.hasPrefix("IP Lookup: \(address) | \(IPLookupTool.classifyIP(address))"), "\(launcher.firstRowText)")
    }

    // MARK: - BUG-O46: typing after Tab

    @Test @MainActor
    func typingAfterTabFiltersTheProcessList() async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("kill")
        try await launcher.pressTab()
        let isProcess: (SearchItem) -> Bool = { $0.id.hasPrefix("ext.devtools.kill.proc.") }
        let all = launcher.rows.count
        let opened: Bool = all > 5 && launcher.rows.allSatisfy(isProcess)
        #expect(opened, "precondition: Tab on `kill` lists the running processes (got \(all) rows)")

        try await launcher.typeSlowly("launchd")
        let strangers = launcher.rows.filter { !isProcess($0) }.map(\.title)
        let filtered: Bool = strangers.isEmpty && launcher.rows.contains { $0.title.contains("launchd") }
        #expect(filtered, "BUG-O46: typing after Tab on the kill row ran a normal search instead of filtering the processes: \(strangers.prefix(3))")

        try await launcher.type("no-such-process-\(UUID().uuidString)")
        #expect(launcher.rows.isEmpty, "a filter that matches nothing shows nothing, not a normal search: \(launcher.rows.prefix(3).map(\.title))")

        try await launcher.type("")
        #expect(launcher.rows.count > 5 && launcher.rows.allSatisfy(isProcess), "an empty filter shows the whole list again")
    }

    @Test @MainActor
    func anAddressTypedAfterTabIsLookedUpOnceComplete() async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("ip")
        try await launcher.pressTab()
        try await launcher.typeSlowly("1.1.1.1")
        #expect(launcher.network.lookedUp == ["own", "1.1.1.1"], "half an address is nobody's business")
        #expect(launcher.firstRowText.contains("IP Lookup: 1.1.1.1 | Brisbane, Queensland, Australia"), "\(launcher.firstRowText)")

        try await launcher.pressShiftTab()
        try await launcher.type("kill")
        #expect(launcher.rows.first?.id == "ext.devtools.kill", "Shift+Tab leaves the lookup: \(launcher.firstRowText)")
    }

    @Test @MainActor
    func typingAfterTabKeepsBookmarksAndDirectSearchOpen() async throws {
        let bookmarks = try Launcher()
        defer { bookmarks.close() }
        try await bookmarks.type("bookmark")
        try await bookmarks.pressTab()
        #expect(bookmarks.rows.map(\.title).sorted() == ["Paper cranes", "Train times"])
        try await bookmarks.typeSlowly("train")
        #expect(bookmarks.rows.map(\.title) == ["Train times"], "typing after Tab on the bookmarks row filters the bookmarks")

        let baidu = try Launcher()
        defer { baidu.close() }
        try await baidu.type("bd")
        try await baidu.pressTab()
        try await baidu.typeSlowly("origami")
        #expect(baidu.rows.map(\.urlString) == ["https://www.baidu.com/s?wd=origami"], "typing after Tab on `bd` searches Baidu for all of it")
    }

    /// Rows without a list of their own open empty, and typing then searches as usual: `json` + Tab + paste relies on it.
    @Test @MainActor
    func rowsWithoutAListAndCommandsStillSearchNormallyAfterTab() async throws {
        let json = try Launcher()
        defer { json.close() }
        try await json.type("json")
        try await json.pressTab()
        try await json.type(#"{"bird":"crane"}"#)
        #expect(json.rows.first?.title == "JSON Formatted (Valid)", "\(json.firstRowText)")

        let command = try Launcher()
        defer { command.close() }
        try await command.type("kill")
        try await command.pressTab()
        try await command.type("> uptime")
        #expect(command.rows.first?.title == "Run: uptime", "`>` starts a command in every mode: \(command.firstRowText)")
    }

    /// Now that typing filters the processes, a quick Return must not end one that was never on screen.
    @Test @MainActor
    func returnBeforeTheProcessListIsFilteredEndsNothingYet() async throws {
        let launcher = try Launcher()
        defer { launcher.close() }
        try await launcher.type("kill")
        try await launcher.pressTab()
        try await launcher.typeAndPressReturnAtOnce("launchd")
        #expect(launcher.carriedOut == [], "Return came before the list was on screen")
        let first = try #require(launcher.rows.first?.title)
        #expect(first.contains("launchd"), "the filtered list is on screen now: \(first)")

        try await launcher.pressReturn()
        #expect(launcher.carriedOut == ["Kill (SIGTERM): \(first)"], "the next Return ends the process on screen")
    }
}
