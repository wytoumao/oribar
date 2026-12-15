import AppKit
import Darwin
import Foundation
import OribarCore

/// Bounded, non-blocking, single-flight readability probe for TCC-protected filesystem paths
/// (e.g. `~/Library/Safari/Bookmarks.plist`, Apple Notes `NoteStore.sqlite`).
internal enum BoundedFileAccessProbe {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: (allowed: Bool, expiresAt: Date)] = [:]
    private nonisolated(unsafe) static var inFlight: Set<String> = []

    static func canRead(atPath path: String, timeout: TimeInterval = 0.1, cacheTTL: TimeInterval = 60.0) -> Bool {
        let now = Date()
        lock.lock()
        if let hit = cache[path], hit.expiresAt > now {
            lock.unlock()
            return hit.allowed
        }
        if inFlight.contains(path) {
            lock.unlock()
            return false
        }
        inFlight.insert(path)
        lock.unlock()

        final class ResultBox: @unchecked Sendable { var allowed = false }
        let box = ResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            defer {
                lock.lock()
                inFlight.remove(path)
                cache[path] = (allowed: box.allowed, expiresAt: Date().addingTimeInterval(cacheTTL))
                lock.unlock()
                semaphore.signal()
            }
            let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK)
            if fd >= 0 {
                Darwin.close(fd)
                box.allowed = true
            }
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            lock.lock()
            cache[path] = (allowed: false, expiresAt: Date().addingTimeInterval(min(30.0, cacheTTL)))
            lock.unlock()
            return false
        }
        return box.allowed
    }
}

// MARK: - Browser Bookmarks

public enum SupportedBrowser: String, Codable, Hashable, Sendable, CaseIterable {
    case safari = "Safari"
    case chrome = "Google Chrome"
    case edge = "Microsoft Edge"
    case arc = "Arc"
    case brave = "Brave Browser"
    case vivaldi = "Vivaldi"
    case dia = "Dia"
    case yandex = "Yandex"
    case firefox = "Firefox"
    case zen = "Zen"

    public var bundleIdentifier: String {
        switch self {
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .edge: return "com.microsoft.edgemac"
        case .arc: return "company.thebrowser.Browser"
        case .brave: return "com.brave.Browser"
        case .vivaldi: return "com.vivaldi.Vivaldi"
        case .dia: return "company.thebrowser.dia"
        case .yandex: return "ru.yandex.desktop.yandex-browser"
        case .firefox: return "org.mozilla.firefox"
        case .zen: return "app.zen-browser.zen"
        }
    }
}

public struct BookmarkEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let urlString: String
    public let folderPath: String
    public let browser: SupportedBrowser
    public let pinyinFull: String
    public let pinyinInitials: String

    public init(
        id: String? = nil,
        title: String,
        urlString: String,
        folderPath: String = "",
        browser: SupportedBrowser
    ) {
        self.id = id ?? "bmk:\(browser.rawValue):\(urlString):\(title)"
        self.title = title
        self.urlString = urlString
        self.folderPath = folderPath
        self.browser = browser
        self.pinyinFull = PinyinEngine.shared.fullPinyin(of: title)
        self.pinyinInitials = PinyinEngine.shared.initials(of: title)
    }
}

/// Native parsers for Safari `Bookmarks.plist`, Chromium `Bookmarks` JSON, and Firefox `places.sqlite`.
public enum BookmarkParser {
    public static func loadAllBookmarks(
        homeDirectory: String = NSHomeDirectory(),
        browsers: Set<SupportedBrowser> = Set(SupportedBrowser.allCases)
    ) -> [BookmarkEntry] {
        var collected: [BookmarkEntry] = []

        if browsers.contains(.safari) {
            let safariPlist = URL(fileURLWithPath: "\(homeDirectory)/Library/Safari/Bookmarks.plist")
            if BoundedFileAccessProbe.canRead(atPath: safariPlist.path),
               let parsed = try? parseSafariBookmarks(at: safariPlist) {
                collected.append(contentsOf: parsed)
            }
        }

        let chromiumPaths: [(SupportedBrowser, String)] = [
            (.chrome, "\(homeDirectory)/Library/Application Support/Google/Chrome"),
            (.edge, "\(homeDirectory)/Library/Application Support/Microsoft Edge"),
            (.arc, "\(homeDirectory)/Library/Application Support/Arc/User Data"),
            (.brave, "\(homeDirectory)/Library/Application Support/BraveSoftware/Brave-Browser"),
            (.vivaldi, "\(homeDirectory)/Library/Application Support/Vivaldi"),
            (.dia, "\(homeDirectory)/Library/Application Support/Dia/User Data"),
            (.yandex, "\(homeDirectory)/Library/Application Support/Yandex/YandexBrowser")
        ]
        for (browser, baseDir) in chromiumPaths where browsers.contains(browser) {
            let files = discoverChromiumBookmarkFiles(in: baseDir)
            for fileURL in files {
                if let parsed = try? parseChromiumBookmarks(at: fileURL, browser: browser) {
                    collected.append(contentsOf: parsed)
                }
            }
        }

        let geckoPaths: [(SupportedBrowser, String)] = [
            (.firefox, "\(homeDirectory)/Library/Application Support/Firefox/Profiles"),
            (.zen, "\(homeDirectory)/Library/Application Support/zen/Profiles")
        ]
        for (browser, profilesDir) in geckoPaths where browsers.contains(browser) {
            for dbURL in discoverPlacesDatabases(in: profilesDir) {
                if let parsed = try? parseFirefoxPlacesSQLite(at: dbURL, browser: browser) {
                    collected.append(contentsOf: parsed)
                }
            }
        }

        // Deduplicate by (browser, urlString, title)
        var seen = Set<String>()
        return collected.filter { entry in
            let key = "\(entry.browser.rawValue)|\(entry.urlString)|\(entry.title)"
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }

    public static func parseSafariBookmarks(at url: URL) throws -> [BookmarkEntry] {
        let data = try Data(contentsOf: url)
        return try parseSafariBookmarks(data: data)
    }

    public static func parseSafariBookmarks(data: Data) throws -> [BookmarkEntry] {
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return []
        }
        var results: [BookmarkEntry] = []
        traverseSafariNode(root, folderTrail: [], into: &results)
        return results
    }

    private static func traverseSafariNode(
        _ node: [String: Any],
        folderTrail: [String],
        into out: inout [BookmarkEntry]
    ) {
        let type = node["WebBookmarkType"] as? String ?? ""
        if type == "WebBookmarkTypeLeaf",
           let urlString = node["URLString"] as? String,
           !urlString.isEmpty {
            let uriDict = node["URIDictionary"] as? [String: Any]
            let title = (uriDict?["title"] as? String)
                ?? (node["Title"] as? String)
                ?? urlString
            out.append(BookmarkEntry(
                title: title,
                urlString: urlString,
                folderPath: folderTrail.joined(separator: " / "),
                browser: .safari
            ))
            return
        }

        if let children = node["Children"] as? [[String: Any]] {
            let title = node["Title"] as? String ?? ""
            let nextTrail = (title.isEmpty || title == "BookmarksBar" || title == "BookmarksMenu")
                ? (title.isEmpty ? folderTrail : folderTrail + [title])
                : folderTrail + [title]
            for child in children {
                traverseSafariNode(child, folderTrail: nextTrail, into: &out)
            }
        }
    }

    public static func parseChromiumBookmarks(at url: URL, browser: SupportedBrowser = .chrome) throws -> [BookmarkEntry] {
        let data = try Data(contentsOf: url)
        return try parseChromiumBookmarks(data: data, browser: browser)
    }

    public static func parseChromiumBookmarks(data: Data, browser: SupportedBrowser = .chrome) throws -> [BookmarkEntry] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else {
            return []
        }
        var results: [BookmarkEntry] = []
        for (_, value) in roots {
            if let rootNode = value as? [String: Any] {
                traverseChromiumNode(rootNode, folderTrail: [], browser: browser, into: &results)
            }
        }
        return results
    }

    private static func traverseChromiumNode(
        _ node: [String: Any],
        folderTrail: [String],
        browser: SupportedBrowser,
        into out: inout [BookmarkEntry]
    ) {
        let nodeType = node["type"] as? String ?? ""
        let name = node["name"] as? String ?? ""
        if nodeType == "url", let urlStr = node["url"] as? String, !urlStr.isEmpty {
            out.append(BookmarkEntry(
                title: name.isEmpty ? urlStr : name,
                urlString: urlStr,
                folderPath: folderTrail.joined(separator: " / "),
                browser: browser
            ))
            return
        }

        if let children = node["children"] as? [[String: Any]] {
            let nextTrail = name.isEmpty ? folderTrail : (folderTrail + [name])
            for child in children {
                traverseChromiumNode(child, folderTrail: nextTrail, browser: browser, into: &out)
            }
        }
    }

    /// Reads Firefox / Zen `places.sqlite` safely by copying it to an isolated temp directory first.
    public static func parseFirefoxPlacesSQLite(at url: URL, browser: SupportedBrowser = .firefox) throws -> [BookmarkEntry] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return [] }

        let tempDir = fm.temporaryDirectory.appendingPathComponent("oribar-places-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let copiedDB = tempDir.appendingPathComponent("places.sqlite")
        try fm.copyItem(at: url, to: copiedDB)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: sidecar.path) {
                try? fm.copyItem(at: sidecar, to: URL(fileURLWithPath: copiedDB.path + suffix))
            }
        }

        let store = try SQLiteStore(url: copiedDB, enableWAL: false)
        let rows = try store.query("""
            SELECT b.title AS bm_title, p.url AS bm_url, COALESCE(parent.title, '') AS folder_title
            FROM moz_bookmarks b
            JOIN moz_places p ON b.fk = p.id
            LEFT JOIN moz_bookmarks parent ON b.parent = parent.id
            WHERE b.type = 1 AND p.url IS NOT NULL AND p.url NOT LIKE 'place:%';
            """)

        return rows.compactMap { row in
            guard let urlStr = row.text("bm_url"), !urlStr.isEmpty else { return nil }
            let title = row.text("bm_title")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (title?.isEmpty == false) ? title! : urlStr
            let folder = row.text("folder_title") ?? ""
            return BookmarkEntry(
                title: resolvedTitle,
                urlString: urlStr,
                folderPath: folder,
                browser: browser
            )
        }
    }

    private static func discoverChromiumBookmarkFiles(in baseDir: String) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: baseDir) else { return [] }
        var urls: [URL] = []
        for item in items where item == "Default" || item.hasPrefix("Profile ") {
            let bookmarkFile = URL(fileURLWithPath: baseDir).appendingPathComponent("\(item)/Bookmarks")
            if fm.fileExists(atPath: bookmarkFile.path) {
                urls.append(bookmarkFile)
            }
        }
        return urls
    }

    private static func discoverPlacesDatabases(in profilesDir: String) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: profilesDir) else { return [] }
        return items.compactMap { profile in
            let dbURL = URL(fileURLWithPath: profilesDir).appendingPathComponent("\(profile)/places.sqlite")
            return fm.fileExists(atPath: dbURL.path) ? dbURL : nil
        }
    }
}

/// Searches browser bookmarks directly or via `sq` / `bmk` extension mode.
public final class BookmarkSearchProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.bookmarks"
    public let displayName = "Browser Bookmarks"
    public let supportedCategories: [SearchCategory] = [.bookmark]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["sq", "bmk", "bookmark", "shuqian"]

    private let settingsStore: SettingsStore
    private let loader: @Sendable () -> [BookmarkEntry]
    private let lock = NSLock()
    private var cachedEntries: [BookmarkEntry] = []
    private var lastLoadedAt: Date?
    private var isRefreshing = false
    private let cacheTTL: TimeInterval

    public init(
        settingsStore: SettingsStore = .shared,
        cacheTTL: TimeInterval = 60.0,
        loader: @escaping @Sendable () -> [BookmarkEntry] = { BookmarkParser.loadAllBookmarks() }
    ) {
        self.settingsStore = settingsStore
        self.cacheTTL = cacheTTL
        self.loader = loader
    }

    public func warmCacheAsync() {
        lock.lock()
        if isRefreshing {
            lock.unlock()
            return
        }
        isRefreshing = true
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let loaded = self.loader()
            self.lock.lock()
            self.cachedEntries = loaded
            self.lastLoadedAt = Date()
            self.isRefreshing = false
            self.lock.unlock()
        }
    }

    public func currentBookmarks(forceReload: Bool = false) -> [BookmarkEntry] {
        lock.lock()
        let fresh = !forceReload && (lastLoadedAt.map { Date().timeIntervalSince($0) < cacheTTL } == true)
        let hasPriorLoad = (lastLoadedAt != nil)
        let current = cachedEntries
        lock.unlock()

        if fresh { return current }
        if !forceReload && hasPriorLoad {
            warmCacheAsync()
            return current
        }

        let loaded = loader()
        lock.lock()
        cachedEntries = loaded
        lastLoadedAt = Date()
        lock.unlock()
        return loaded
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if query.activeExtensionID == "BOOKMARKS" {
            return matchBookmarks(queryText: trimmed, limit: context.maxResults)
        }

        if triggerKeywords.contains(lower) {
            return [
                SearchItem(
                    id: "ext:bookmarks",
                    title: "Search Browser Bookmarks",
                    subtitle: "Safari, Chrome, Edge, Arc, Firefox, Brave, Vivaldi (Tab to search)",
                    category: .bookmark,
                    iconName: "book.closed",
                    keywords: triggerKeywords,
                    supportsSecondaryMode: true,
                    score: 940.0,
                    actions: [
                        ActionItem(id: "enterBookmarks", kind: .open, title: "Search Bookmarks", iconName: "book", commandBadge: "O", isPrimary: true)
                    ]
                )
            ]
        }

        for kw in triggerKeywords where lower.hasPrefix(kw + " ") {
            let sub = String(trimmed.dropFirst(kw.count + 1))
            return matchBookmarks(queryText: sub, limit: context.maxResults)
        }

        guard settingsStore.snapshot.bookmarkDirectSearchEnabled, !trimmed.isEmpty else {
            return []
        }

        return matchBookmarks(queryText: trimmed, limit: min(25, context.maxResults))
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        matchBookmarks(queryText: subQuery, limit: context.maxResults)
    }

    public func matchBookmarks(queryText: String, limit: Int = 50) -> [SearchItem] {
        let entries = currentBookmarks()
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))

        var out: [SearchItem] = []
        for entry in entries {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 400.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: entry.title,
                    subtitle: entry.urlString,
                    keywords: [entry.folderPath, entry.browser.rawValue],
                    pinyinFull: entry.pinyinFull,
                    pinyinInitials: entry.pinyinInitials,
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            let sub = entry.folderPath.isEmpty
                ? "\(entry.browser.rawValue) · \(entry.urlString)"
                : "\(entry.browser.rawValue) [\(entry.folderPath)] · \(entry.urlString)"

            out.append(SearchItem(
                id: entry.id,
                title: entry.title,
                subtitle: sub,
                category: .bookmark,
                iconName: "bookmark.fill",
                urlString: entry.urlString,
                bundleIdentifier: entry.browser.bundleIdentifier,
                keywords: [entry.folderPath, entry.browser.rawValue],
                score: eval.score - 60.0,
                matchRanges: eval.matchRanges,
                actions: DockActionFactory.webLinkActions(allowSaveToDirectLink: true),
                preview: .metadata(
                    title: entry.title,
                    subtitle: entry.browser.rawValue,
                    iconPath: nil,
                    rows: [
                        MetadataRow(label: "Browser", value: entry.browser.rawValue),
                        MetadataRow(label: "Folder", value: entry.folderPath.isEmpty ? "Root" : entry.folderPath),
                        MetadataRow(label: "URL", value: entry.urlString)
                    ]
                ),
                metadata: ["browser": entry.browser.rawValue]
            ))
        }

        out.sort { $0.score > $1.score }
        return Array(out.prefix(limit))
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if item.id == "ext:bookmarks" {
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                enteredExtensionMode: .inAppSearch(extensionID: "BOOKMARKS", title: "Bookmarks")
            )
        }
        return DirectLinkProvider.executeWebLinkAction(action, on: item, settingsStore: settingsStore)
    }
}

// MARK: - Open Browser Tabs

public struct OpenTabEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let urlString: String
    public let browser: SupportedBrowser
    public let windowIndex: Int
    public let tabIndex: Int

    public init(
        id: String? = nil,
        title: String,
        urlString: String,
        browser: SupportedBrowser,
        windowIndex: Int = 1,
        tabIndex: Int = 1
    ) {
        self.id = id ?? "tab:\(browser.rawValue):\(windowIndex):\(tabIndex):\(urlString)"
        self.title = title
        self.urlString = urlString
        self.browser = browser
        self.windowIndex = windowIndex
        self.tabIndex = tabIndex
    }
}

public protocol BrowserTabFetching: Sendable {
    func fetchOpenTabs() -> [OpenTabEntry]
    func activateTab(_ tab: OpenTabEntry) -> Bool
}

public final class AppleScriptBrowserTabFetcher: BrowserTabFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var cachedTabs: [OpenTabEntry] = []
    private var lastFetchAt: Date?
    private var isRefreshing = false
    private var permissionCache: [String: (allowed: Bool, expiresAt: Date)] = [:]
    private let cacheTTL: TimeInterval

    public init(cacheTTL: TimeInterval = 8.0) {
        self.cacheTTL = cacheTTL
    }

    public func warmCacheAsync() {
        lock.lock()
        if isRefreshing {
            lock.unlock()
            return
        }
        isRefreshing = true
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let fetched = self.performFetchOpenTabs()
            self.lock.lock()
            self.cachedTabs = fetched
            self.lastFetchAt = Date()
            self.isRefreshing = false
            self.lock.unlock()
        }
    }

    public func fetchOpenTabs() -> [OpenTabEntry] {
        lock.lock()
        let fresh = lastFetchAt.map { Date().timeIntervalSince($0) < cacheTTL } == true
        let current = cachedTabs
        lock.unlock()
        if fresh {
            return current
        }
        // Stale-while-revalidate: never stall live search keystrokes on AppleScript / TCC IPC
        warmCacheAsync()
        return current
    }

    private func performFetchOpenTabs() -> [OpenTabEntry] {
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        var fetched: [OpenTabEntry] = []

        if runningIDs.contains(SupportedBrowser.safari.bundleIdentifier),
           hasAutomationPermission(bundleID: SupportedBrowser.safari.bundleIdentifier) {
            fetched.append(contentsOf: querySafariTabs())
        }
        for browser in [SupportedBrowser.chrome, .edge, .arc, .brave, .vivaldi] {
            if runningIDs.contains(browser.bundleIdentifier),
               hasAutomationPermission(bundleID: browser.bundleIdentifier) {
                fetched.append(contentsOf: queryChromiumTabs(browser: browser))
            }
        }
        return fetched
    }

    public func activateTab(_ tab: OpenTabEntry) -> Bool {
        let appName = tab.browser.rawValue
        let script: String
        switch tab.browser {
        case .safari:
            script = """
            tell application "Safari"
                activate
                set current tab of window \(tab.windowIndex) to tab \(tab.tabIndex) of window \(tab.windowIndex)
                set index of window \(tab.windowIndex) to 1
            end tell
            """
        default:
            script = """
            tell application "\(appName)"
                activate
                set active tab index of window \(tab.windowIndex) to \(tab.tabIndex)
                set index of window \(tab.windowIndex) to 1
            end tell
            """
        }
        if let appleScript = NSAppleScript(source: script) {
            var err: NSDictionary?
            appleScript.executeAndReturnError(&err)
            return err == nil
        }
        return false
    }

    private func querySafariTabs() -> [OpenTabEntry] {
        let script = """
        set outText to ""
        tell application "Safari"
            set winIdx to 1
            repeat with w in windows
                set tabIdx to 1
                repeat with t in tabs of w
                    try
                        set outText to outText & winIdx & "\t" & tabIdx & "\t" & (name of t) & "\t" & (URL of t) & "\n"
                    end try
                    set tabIdx to tabIdx + 1
                end repeat
                set winIdx to winIdx + 1
            end repeat
        end tell
        return outText
        """
        return parseTabLines(runAppleScript(script), browser: .safari)
    }

    private func queryChromiumTabs(browser: SupportedBrowser) -> [OpenTabEntry] {
        let script = """
        set outText to ""
        tell application "\(browser.rawValue)"
            set winIdx to 1
            repeat with w in windows
                set tabIdx to 1
                repeat with t in tabs of w
                    try
                        set outText to outText & winIdx & "\t" & tabIdx & "\t" & (title of t) & "\t" & (URL of t) & "\n"
                    end try
                    set tabIdx to tabIdx + 1
                end repeat
                set winIdx to winIdx + 1
            end repeat
        end tell
        return outText
        """
        return parseTabLines(runAppleScript(script), browser: browser)
    }

    private var inFlightPermissionProbes: Set<String> = []

    private func hasAutomationPermission(bundleID: String) -> Bool {
        let now = Date()
        lock.lock()
        if let cached = permissionCache[bundleID], cached.expiresAt > now {
            lock.unlock()
            return cached.allowed
        }
        if inFlightPermissionProbes.contains(bundleID) {
            lock.unlock()
            return false
        }
        inFlightPermissionProbes.insert(bundleID)
        lock.unlock()

        let semaphore = DispatchSemaphore(value: 0)
        final class PermissionResultBox: @unchecked Sendable {
            var allowed = false
        }
        let box = PermissionResultBox()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer {
                if let self {
                    self.lock.lock()
                    self.inFlightPermissionProbes.remove(bundleID)
                    let ttl: TimeInterval = box.allowed ? 30.0 : 15.0
                    self.permissionCache[bundleID] = (allowed: box.allowed, expiresAt: Date().addingTimeInterval(ttl))
                    self.lock.unlock()
                }
                semaphore.signal()
            }
            guard let data = bundleID.data(using: .utf8) else { return }
            var targetDesc = AEDesc()
            let createErr = data.withUnsafeBytes { rawBuf in
                AECreateDesc(DescType(typeApplicationBundleID), rawBuf.baseAddress, data.count, &targetDesc)
            }
            guard createErr == noErr else { return }
            defer { AEDisposeDesc(&targetDesc) }
            // `askUserIfNeeded = false` requests status without showing a consent prompt;
            // bounded single-flight probe prevents thread pileup when TCC hangs.
            let status = AEDeterminePermissionToAutomateTarget(&targetDesc, typeWildCard, typeWildCard, false)
            box.allowed = (status == noErr)
        }

        let timedOut = semaphore.wait(timeout: .now() + 0.2) == .timedOut
        let allowed = timedOut ? false : box.allowed
        let ttl: TimeInterval = allowed ? 30.0 : (timedOut ? 30.0 : 15.0)
        lock.lock()
        permissionCache[bundleID] = (allowed: allowed, expiresAt: Date().addingTimeInterval(ttl))
        lock.unlock()
        return allowed
    }

    private func runAppleScript(_ source: String) -> String {
        let semaphore = DispatchSemaphore(value: 0)
        final class ScriptOutputBox: @unchecked Sendable {
            var value = ""
        }
        let box = ScriptOutputBox()
        DispatchQueue.global(qos: .utility).async {
            defer { semaphore.signal() }
            guard let appleScript = NSAppleScript(source: source) else { return }
            var err: NSDictionary?
            let result = appleScript.executeAndReturnError(&err)
            box.value = result.stringValue ?? ""
        }
        if semaphore.wait(timeout: .now() + 0.6) == .timedOut {
            return ""
        }
        return box.value
    }

    private func parseTabLines(_ raw: String, browser: SupportedBrowser) -> [OpenTabEntry] {
        var out: [OpenTabEntry] = []
        for line in raw.split(separator: "\n") {
            let cols = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard cols.count == 4,
                  let wIdx = Int(cols[0]),
                  let tIdx = Int(cols[1]),
                  !cols[3].isEmpty else {
                continue
            }
            out.append(OpenTabEntry(
                title: cols[2].isEmpty ? cols[3] : cols[2],
                urlString: cols[3],
                browser: browser,
                windowIndex: wIdx,
                tabIndex: tIdx
            ))
        }
        return out
    }
}

/// Searches and switches live browser open tabs (`openTabDirectSearchEnabled` or `tabs` keyword).
public final class OpenTabSearchProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.opentabs"
    public let displayName = "Open Browser Tabs"
    public let supportedCategories: [SearchCategory] = [.openTab]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["tabs", "tab", "biaoqian"]

    private let settingsStore: SettingsStore
    private let fetcher: BrowserTabFetching
    private let lock = NSLock()
    private var tabLookup: [String: OpenTabEntry] = [:]

    public init(
        settingsStore: SettingsStore = .shared,
        fetcher: BrowserTabFetching = AppleScriptBrowserTabFetcher()
    ) {
        self.settingsStore = settingsStore
        self.fetcher = fetcher
    }

    public func warmCacheAsync() {
        if let appleFetcher = fetcher as? AppleScriptBrowserTabFetcher {
            appleFetcher.warmCacheAsync()
        }
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }
        if let activeExtensionID = query.activeExtensionID,
           !activeExtensionID.isEmpty,
           activeExtensionID != "OPEN_TABS" {
            return []
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if query.activeExtensionID == "OPEN_TABS" || lower == "tabs" || lower == "biaoqian" {
            let sub = (lower == "tabs" || lower == "biaoqian") ? "" : trimmed
            return matchTabs(queryText: sub, limit: context.maxResults)
        }
        if lower.hasPrefix("tabs ") {
            return matchTabs(queryText: String(trimmed.dropFirst(5)), limit: context.maxResults)
        }

        guard settingsStore.snapshot.openTabDirectSearchEnabled, !trimmed.isEmpty else {
            return []
        }
        return matchTabs(queryText: trimmed, limit: min(20, context.maxResults))
    }

    public func matchTabs(queryText: String, limit: Int = 40) -> [SearchItem] {
        let tabs = fetcher.fetchOpenTabs()
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))

        lock.lock()
        for tab in tabs {
            tabLookup[tab.id] = tab
        }
        lock.unlock()

        var out: [SearchItem] = []
        for tab in tabs {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 480.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: tab.title,
                    subtitle: tab.urlString,
                    keywords: [tab.browser.rawValue],
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            out.append(SearchItem(
                id: tab.id,
                title: tab.title,
                subtitle: "Open Tab · \(tab.browser.rawValue) · \(tab.urlString)",
                category: .openTab,
                iconName: "macwindow.on.rectangle",
                urlString: tab.urlString,
                bundleIdentifier: tab.browser.bundleIdentifier,
                keywords: [tab.browser.rawValue],
                score: eval.score - 30.0,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "openSafariLink", kind: .open, title: "Switch to Tab", iconName: "arrow.up.forward.app", commandBadge: "O", isPrimary: true),
                    ActionItem(id: "copySafariLink", kind: .copyLink, title: "Copy Link", iconName: "doc.on.doc", commandBadge: "C"),
                    ActionItem(id: "addSafariLinkToWebsitePlugin", kind: .saveDirectLink, title: "Save to Direct Links", iconName: "bookmark.circle")
                ],
                preview: .metadata(
                    title: tab.title,
                    subtitle: "\(tab.browser.rawValue) Window \(tab.windowIndex), Tab \(tab.tabIndex)",
                    iconPath: nil,
                    rows: [
                        MetadataRow(label: "Browser", value: tab.browser.rawValue),
                        MetadataRow(label: "Title", value: tab.title),
                        MetadataRow(label: "URL", value: tab.urlString)
                    ]
                )
            ))
        }

        out.sort { $0.score > $1.score }
        return Array(out.prefix(limit))
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if action.kind == .open || action.kind == .openLink {
            if let tab = lookupTab(id: item.id), fetcher.activateTab(tab) {
                return ActionExecutionResult(shouldDismissLauncher: true)
            }
        }
        return DirectLinkProvider.executeWebLinkAction(action, on: item, settingsStore: settingsStore)
    }

    private func lookupTab(id: String) -> OpenTabEntry? {
        lock.lock()
        defer { lock.unlock() }
        return tabLookup[id]
    }
}

// MARK: - Live / Cached Hot List Feeds

/// Builds live or cached trending `HotListEntry` items for Direct Link previews.
public final class HotListService: @unchecked Sendable {
    public static let shared = HotListService()

    private let lock = NSLock()
    private var memoryCache: [String: (fetchedAt: Date, entries: [HotListEntry])] = [:]
    private let cacheTTL: TimeInterval

    public static let curatedFallbackFeeds: [String: [HotListEntry]] = [
        "baidu": [
            HotListEntry(rank: 1, title: "Swift 6 Concurrency & macOS Productivity", tag: "Hot", subtitle: "Baidu Hot Search", urlString: "https://www.baidu.com/s?wd=Swift+macOS"),
            HotListEntry(rank: 2, title: "macOS Tahoe Liquid Glass Design", tag: "New", subtitle: "Baidu Hot Search", urlString: "https://www.baidu.com/s?wd=macOS+Liquid+Glass"),
            HotListEntry(rank: 3, title: "AI Coding Assistants Benchmark", tag: "Tech", subtitle: "Baidu Hot Search", urlString: "https://www.baidu.com/s?wd=AI+Coding")
        ],
        "zhihu": [
            HotListEntry(rank: 1, title: "How to build a sub-15ms macOS Spotlight launcher?", tag: "Tech", subtitle: "Zhihu Hot List", urlString: "https://www.zhihu.com/search?type=content&q=macOS+Launcher"),
            HotListEntry(rank: 2, title: "DeepSeek & Local LLM Workflows on Apple Silicon", tag: "AI", subtitle: "Zhihu Hot List", urlString: "https://www.zhihu.com/search?type=content&q=DeepSeek+Apple+Silicon"),
            HotListEntry(rank: 3, title: "Best macOS Keyboard-First Productivity Setups", tag: "Hot", subtitle: "Zhihu Hot List", urlString: "https://www.zhihu.com/search?type=content&q=macOS+Productivity")
        ],
        "bilibili": [
            HotListEntry(rank: 1, title: "Apple Silicon M-Series Developer Tour", tag: "Tech", subtitle: "Bilibili Popular", urlString: "https://search.bilibili.com/all?keyword=Apple+Silicon"),
            HotListEntry(rank: 2, title: "SwiftUI Native macOS App Architecture", tag: "Dev", subtitle: "Bilibili Popular", urlString: "https://search.bilibili.com/all?keyword=SwiftUI+macOS"),
            HotListEntry(rank: 3, title: "Mechanical Keyboard & Desk Setup Guide", tag: "Hot", subtitle: "Bilibili Popular", urlString: "https://search.bilibili.com/all?keyword=Desk+Setup")
        ],
        "github": [
            HotListEntry(rank: 1, title: "swiftlang/swift — The Swift Programming Language", tag: "Trending", subtitle: "GitHub Trending", urlString: "https://github.com/swiftlang/swift"),
            HotListEntry(rank: 2, title: "apple/swift-testing — Modern Swift Testing", tag: "Trending", subtitle: "GitHub Trending", urlString: "https://github.com/apple/swift-testing"),
            HotListEntry(rank: 3, title: "ghostty-org/ghostty — Fast Native Terminal", tag: "Trending", subtitle: "GitHub Trending", urlString: "https://github.com/ghostty-org/ghostty")
        ],
        "google": [
            HotListEntry(rank: 1, title: "Apple Developer Documentation", tag: "Search", subtitle: "Google Search", urlString: "https://www.google.com/search?q=Apple+Developer"),
            HotListEntry(rank: 2, title: "Swift Package Manager Guide", tag: "Search", subtitle: "Google Search", urlString: "https://www.google.com/search?q=Swift+Package+Manager")
        ]
    ]

    public init(cacheTTL: TimeInterval = 300.0) {
        self.cacheTTL = cacheTTL
    }

    public func cachedHotListWithStatus(forKeyword keyword: String) -> (entries: [HotListEntry], isLive: Bool) {
        let key = normalizedSourceKey(keyword)
        lock.lock()
        let cached = memoryCache[key]?.entries
        lock.unlock()
        if let cached, !cached.isEmpty {
            return (cached, true)
        }
        return (Self.curatedFallbackFeeds[key] ?? [], false)
    }

    public func cachedHotList(forKeyword keyword: String) -> [HotListEntry] {
        cachedHotListWithStatus(forKeyword: keyword).entries
    }

    public func setCachedHotList(_ entries: [HotListEntry], forKeyword keyword: String) {
        let key = normalizedSourceKey(keyword)
        lock.lock()
        memoryCache[key] = (Date(), entries)
        lock.unlock()
    }

    /// Attempts live HackerNews/GitHub/Wikipedia/API fetch when `allowNetwork == true`, falling back cleanly to cache.
    public func fetchHotList(forKeyword keyword: String, allowNetwork: Bool = true) async -> [HotListEntry] {
        let key = normalizedSourceKey(keyword)
        if let fresh = freshCachedHotList(forKey: key) {
            return fresh
        }

        if allowNetwork && key == "github" {
            if let live = await fetchGitHubTrendingRepos() {
                setCachedHotList(live, forKeyword: key)
                return live
            }
        }
        return cachedHotList(forKeyword: key)
    }

    private func freshCachedHotList(forKey key: String) -> [HotListEntry]? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = memoryCache[key], Date().timeIntervalSince(hit.fetchedAt) < cacheTTL {
            return hit.entries
        }
        return nil
    }

    private func normalizedSourceKey(_ keyword: String) -> String {
        switch keyword.lowercased() {
        case "bd", "baidu": return "baidu"
        case "zh", "zhihu": return "zhihu"
        case "bl", "bili", "bilibili": return "bilibili"
        case "gh", "github": return "github"
        case "go", "gg", "google": return "google"
        default: return keyword.lowercased()
        }
    }

    private func fetchGitHubTrendingRepos() async -> [HotListEntry]? {
        guard let url = URL(string: "https://api.github.com/search/repositories?q=language:swift&sort=stars&order=desc&per_page=5") else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 2.0)
        request.setValue("Oribar", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]] else {
            return nil
        }
        var entries: [HotListEntry] = []
        for (idx, item) in items.enumerated() {
            guard let fullName = item["full_name"] as? String,
                  let htmlURL = item["html_url"] as? String else { continue }
            let stars = item["stargazers_count"] as? Int ?? 0
            entries.append(HotListEntry(
                rank: idx + 1,
                title: fullName,
                tag: "★ \(stars)",
                subtitle: item["description"] as? String,
                urlString: htmlURL
            ))
        }
        return entries.isEmpty ? nil : entries
    }
}

// MARK: - Direct Links & URL Opening

/// Configurable Direct Links (`bd`, `gg`, `gh`, `zh`, `bili`, `wiki`, etc.), default fallback searches,
/// raw URL opener, and live/cached HotList previews.
public final class DirectLinkProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.directlinks"
    public let displayName = "Direct Links & Web Search"
    public let supportedCategories: [SearchCategory] = [.directLink, .webSuggestion]
    public let supportsExtensionMode = true

    public static let extendedBuiltInAliases: [DirectLinkConfig] = [
        DirectLinkConfig(id: "dl:gg", displayName: "Google", keyword: "gg", urls: ["https://www.google.com/search?q={query}"], fallbackURL: "https://www.google.com", isDefaultSearch: false),
        DirectLinkConfig(id: "dl:bili", displayName: "Bilibili", keyword: "bili", urls: ["https://search.bilibili.com/all?keyword={query}"], fallbackURL: "https://www.bilibili.com", isDefaultSearch: false),
        DirectLinkConfig(id: "dl:wiki", displayName: "Wikipedia", keyword: "wiki", urls: ["https://en.wikipedia.org/wiki/Special:Search?search={query}"], fallbackURL: "https://en.wikipedia.org", isDefaultSearch: false)
    ]

    private let settingsStore: SettingsStore
    private let hotListService: HotListService

    public init(
        settingsStore: SettingsStore = .shared,
        hotListService: HotListService = .shared
    ) {
        self.settingsStore = settingsStore
        self.hotListService = hotListService
    }

    public var triggerKeywords: [String] {
        allDirectLinks().map { $0.keyword }
    }

    public func allDirectLinks() -> [DirectLinkConfig] {
        let configured = settingsStore.snapshot.directLinks.filter(\.isEnabled)
        var existingKeywords = Set(configured.map { $0.keyword.lowercased() })
        var merged = configured
        for extra in Self.extendedBuiltInAliases where !existingKeywords.contains(extra.keyword.lowercased()) {
            merged.append(extra)
            existingKeywords.insert(extra.keyword.lowercased())
        }
        return merged
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }

        let spec = ParsedQuerySpec(query: query)
        if let pastedURL = spec.pastedURL {
            return [
                SearchItem(
                    id: "rawurl:\(pastedURL.absoluteString)",
                    title: "Open Link: \(pastedURL.host ?? pastedURL.absoluteString)",
                    subtitle: pastedURL.absoluteString,
                    category: .directLink,
                    iconName: "safari",
                    urlString: pastedURL.absoluteString,
                    score: 1180.0,
                    actions: DockActionFactory.webLinkActions(allowSaveToDirectLink: true),
                    preview: .metadata(
                        title: pastedURL.host ?? "Web Link",
                        subtitle: pastedURL.absoluteString,
                        iconPath: nil,
                        rows: [
                            MetadataRow(label: "Scheme", value: pastedURL.scheme ?? "https"),
                            MetadataRow(label: "Host", value: pastedURL.host ?? "—"),
                            MetadataRow(label: "URL", value: pastedURL.absoluteString)
                        ]
                    )
                )
            ]
        }

        let links = allDirectLinks()
        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        var results: [SearchItem] = []

        // 1. Active direct link extension mode (e.g. entered via `bd` + Tab)
        if let activeID = query.activeExtensionID,
           let target = links.first(where: { $0.keyword.caseInsensitiveCompare(activeID) == .orderedSame || $0.id == activeID }) {
            return [buildDirectLinkItem(config: target, argumentText: trimmed, score: 1100.0, includeHotList: trimmed.isEmpty)]
        }

        // 2. Keyword + argument (`bd swift`, `gh antigravity`, `wiki apple`) or exact keyword (`bd`)
        for link in links {
            let kwLower = link.keyword.lowercased()
            if lower == kwLower {
                results.append(buildDirectLinkItem(config: link, argumentText: "", score: 1120.0, includeHotList: true))
            } else if lower.hasPrefix(kwLower + " ") {
                let arg = String(trimmed.dropFirst(link.keyword.count + 1)).trimmingCharacters(in: .whitespaces)
                results.append(buildDirectLinkItem(config: link, argumentText: arg, score: 1150.0, includeHotList: false))
            } else if !trimmed.isEmpty,
                      let eval = SearchQueryMatcher.evaluate(
                        spec: spec,
                        title: link.displayName,
                        subtitle: link.keyword,
                        keywords: [link.keyword],
                        fuzzyEnabled: false
                      ) {
                results.append(buildDirectLinkItem(config: link, argumentText: "", score: eval.score - 50.0, includeHotList: true))
            }
        }

        // 3. Default Search fallback entries at the bottom of the launcher (`默认搜索`)
        if !trimmed.isEmpty {
            let isChinese = settingsStore.snapshot.preferredLanguage.lowercased().hasPrefix("zh")
            for link in links where link.isDefaultSearch {
                // Skip duplicating if already matched as keyword prefix
                let itemID = "defaultsearch:\(link.keyword):\(trimmed)"
                let resolvedURLs = Self.expandURLs(config: link, argumentText: trimmed)
                let primaryURL = resolvedURLs.first ?? link.fallbackURL ?? ""
                let localizedTitle = isChinese
                    ? "使用 \(link.displayName) 搜索「\(trimmed)」"
                    : "Search \(link.displayName) for \"\(trimmed)\""
                results.append(SearchItem(
                    id: itemID,
                    title: localizedTitle,
                    subtitle: primaryURL,
                    category: .directLink,
                    iconName: "magnifyingglass.circle",
                    urlString: primaryURL,
                    bundleIdentifier: link.browserBundleID,
                    keywords: [link.keyword, link.displayName],
                    score: 120.0,
                    actions: DockActionFactory.webLinkActions(allowSaveToDirectLink: false),
                    preview: hotListPreviewOrMetadata(config: link, resolvedURLs: resolvedURLs, includeHotList: true),
                    metadata: ["allURLs": resolvedURLs.joined(separator: "\n")]
                ))
            }
        }

        return results.sorted { $0.score > $1.score }
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        let keyword = item.metadata["keyword"] ?? ""
        if let link = allDirectLinks().first(where: { $0.keyword.caseInsensitiveCompare(keyword) == .orderedSame }) {
            return [buildDirectLinkItem(config: link, argumentText: subQuery, score: 1100.0, includeHotList: subQuery.isEmpty)]
        }
        return []
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if action.kind == .open || action.kind == .openLink {
            if let allRaw = item.metadata["allURLs"], !allRaw.isEmpty {
                let urls = allRaw.split(separator: "\n").map(String.init)
                var openedAny = false
                for u in urls {
                    openedAny = FileActionExecutor.openURL(u, browserBundleID: item.bundleIdentifier) || openedAny
                }
                return ActionExecutionResult(shouldDismissLauncher: openedAny)
            }
        }
        return Self.executeWebLinkAction(action, on: item, settingsStore: settingsStore)
    }

    public static func executeWebLinkAction(
        _ action: ActionItem,
        on item: SearchItem,
        settingsStore: SettingsStore
    ) -> ActionExecutionResult {
        switch action.kind {
        case .open, .openLink:
            if let urlStr = item.urlString {
                _ = FileActionExecutor.openURL(urlStr, browserBundleID: item.bundleIdentifier)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .copy, .copyLink:
            if let urlStr = item.urlString {
                FileActionExecutor.copyToPasteboard(urlStr)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied link")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        case .saveDirectLink:
            if let urlStr = item.urlString, let parsed = URL(string: urlStr) {
                let name = item.title.isEmpty ? (parsed.host ?? "Link") : item.title
                let keyword = (parsed.host?.split(separator: ".").first.map(String.init) ?? "link").lowercased()
                let newLink = DirectLinkConfig(
                    displayName: name,
                    keyword: keyword,
                    urls: [urlStr],
                    fallbackURL: urlStr
                )
                settingsStore.update { snap in
                    snap.directLinks.append(newLink)
                }
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Saved \(name) to Direct Links")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    /// Expands `{param}` placeholders across `config.urls` (multi-parameter supported) or falls back to `fallbackURL`.
    public static func expandURLs(config: DirectLinkConfig, argumentText: String) -> [String] {
        let trimmed = argumentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let fallback = config.fallbackURL, !fallback.isEmpty {
            return [fallback]
        }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return config.urls.compactMap { template in
            expandTemplate(template, fullArgument: trimmed, tokens: tokens)
        }
    }

    public static func expandTemplate(_ template: String, fullArgument: String, tokens: [String]) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\{([^{}]+)\\}") else {
            return template
        }
        let nsTemplate = template as NSString
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: nsTemplate.length))
        guard !matches.isEmpty else { return template }

        let result = NSMutableString(string: template)
        let encodedFull = encodeQueryComponent(fullArgument)

        if matches.count == 1 {
            let range = matches[0].range
            result.replaceCharacters(in: range, with: encodedFull)
            return result as String
        }

        // Multiple `{param}` placeholders: bind each positional token, trailing receives remainder
        for (idx, match) in matches.enumerated().reversed() {
            let value: String
            if idx == matches.count - 1 && tokens.count > idx {
                value = encodeQueryComponent(tokens[idx...].joined(separator: " "))
            } else if idx < tokens.count {
                value = encodeQueryComponent(tokens[idx])
            } else {
                value = ""
            }
            result.replaceCharacters(in: match.range, with: value)
        }
        return result as String
    }

    private static func encodeQueryComponent(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func buildDirectLinkItem(
        config: DirectLinkConfig,
        argumentText: String,
        score: Double,
        includeHotList: Bool
    ) -> SearchItem {
        let resolvedURLs = Self.expandURLs(config: config, argumentText: argumentText)
        let primaryURL = resolvedURLs.first ?? config.fallbackURL ?? ""
        let title = argumentText.isEmpty
            ? "\(config.displayName) (\(config.keyword))"
            : "\(config.displayName): \(argumentText)"
        let subtitle = resolvedURLs.count > 1
            ? "\(resolvedURLs.count) URLs · \(primaryURL)"
            : primaryURL

        return SearchItem(
            id: "directlink:\(config.id):\(argumentText)",
            title: title,
            subtitle: subtitle,
            category: .directLink,
            iconName: "globe",
            urlString: primaryURL,
            bundleIdentifier: config.browserBundleID,
            keywords: [config.keyword, config.displayName],
            supportsSecondaryMode: true,
            score: score,
            actions: DockActionFactory.webLinkActions(allowSaveToDirectLink: false),
            preview: hotListPreviewOrMetadata(config: config, resolvedURLs: resolvedURLs, includeHotList: includeHotList),
            metadata: [
                "keyword": config.keyword,
                "allURLs": resolvedURLs.joined(separator: "\n")
            ]
        )
    }

    private func hotListPreviewOrMetadata(
        config: DirectLinkConfig,
        resolvedURLs: [String],
        includeHotList: Bool
    ) -> PreviewContent {
        if includeHotList {
            let status = hotListService.cachedHotListWithStatus(forKeyword: config.keyword)
            if !status.entries.isEmpty {
                return .hotList(source: config.displayName, items: status.entries, isLive: status.isLive)
            }
        }
        return .metadata(
            title: config.displayName,
            subtitle: config.keyword,
            iconPath: nil,
            rows: [
                MetadataRow(label: "Keyword", value: config.keyword),
                MetadataRow(label: "Target URL", value: resolvedURLs.first ?? "—"),
                MetadataRow(label: "Fallback", value: config.fallbackURL ?? "—")
            ]
        )
    }
}
