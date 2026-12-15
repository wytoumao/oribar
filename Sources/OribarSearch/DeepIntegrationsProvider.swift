import AppKit
import Contacts
import Foundation
import OribarCore

// MARK: - Apple Notes Integration

public struct AppleNoteRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    public let folder: String
    public let modifiedAt: Date?

    public init(
        id: String,
        title: String,
        body: String,
        folder: String = "Notes",
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.folder = folder
        self.modifiedAt = modifiedAt
    }
}

public protocol AppleNotesDataSource: Sendable {
    func fetchNotes() -> [AppleNoteRecord]
    func openNote(id: String) -> Bool
    func createNote(title: String, body: String) -> Bool
    func deleteNote(id: String) -> Bool
}

public final class LiveAppleNotesDataSource: AppleNotesDataSource, @unchecked Sendable {
    private let lock = NSLock()
    private var cachedNotes: [AppleNoteRecord] = []
    private var lastFetchAt: Date?
    private var isRefreshing = false
    private let cacheTTL: TimeInterval

    public init(cacheTTL: TimeInterval = 60.0) {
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
            let sqlitePath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite")
            var notes: [AppleNoteRecord] = []
            if BoundedFileAccessProbe.canRead(atPath: sqlitePath, timeout: 0.1, cacheTTL: 60.0),
               FileManager.default.isReadableFile(atPath: sqlitePath) {
                notes = self.readFromNoteStoreSQLite(at: URL(fileURLWithPath: sqlitePath))
            }
            self.lock.lock()
            self.cachedNotes = notes
            self.lastFetchAt = Date()
            self.isRefreshing = false
            self.lock.unlock()
        }
    }

    public func fetchNotes() -> [AppleNoteRecord] {
        lock.lock()
        let fresh = lastFetchAt.map { Date().timeIntervalSince($0) < cacheTTL } == true
        let current = cachedNotes
        lock.unlock()
        if fresh {
            return current
        }
        warmCacheAsync()
        return current
    }

    public func openNote(id: String) -> Bool {
        let escaped = FileNavigationProvider.escapeAppleScriptString(id)
        let script = """
        tell application "Notes"
            activate
            show note id "\(escaped)"
        end tell
        """
        return runAppleScript(script)
    }

    public func createNote(title: String, body: String) -> Bool {
        let escapedTitle = FileNavigationProvider.escapeAppleScriptString(title)
        let escapedBody = FileNavigationProvider.escapeAppleScriptString(body)
        let escapedHTML = "<h1>\(escapedTitle)</h1><p>\(escapedBody)</p>"
        let script = """
        tell application "Notes"
            activate
            make new note at folder "Notes" with properties {body:"\(escapedHTML)"}
        end tell
        """
        return runAppleScript(script)
    }

    public func deleteNote(id: String) -> Bool {
        let escaped = FileNavigationProvider.escapeAppleScriptString(id)
        let script = """
        tell application "Notes"
            delete note id "\(escaped)"
        end tell
        """
        return runAppleScript(script)
    }

    private func readFromNoteStoreSQLite(at url: URL) -> [AppleNoteRecord] {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("oribar-notes-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tempDir) }
            let copyURL = tempDir.appendingPathComponent("NoteStore.sqlite")
            try fm.copyItem(at: url, to: copyURL)
            for suffix in ["-wal", "-shm"] {
                let sidecar = URL(fileURLWithPath: url.path + suffix)
                if fm.fileExists(atPath: sidecar.path) {
                    try? fm.copyItem(at: sidecar, to: URL(fileURLWithPath: copyURL.path + suffix))
                }
            }
            let store = try SQLiteStore(url: copyURL, enableWAL: false)
            let rows = try store.query("""
                SELECT ZIDENTIFIER, ZTITLE1, ZSNIPPET, ZMODIFICATIONDATE1
                FROM ZICCLOUDSYNCINGOBJECT
                WHERE ZTITLE1 IS NOT NULL AND ZMARKEDFORDELETION = 0
                ORDER BY ZMODIFICATIONDATE1 DESC
                LIMIT 200;
                """)
            return rows.compactMap { row in
                guard let title = row.text("ZTITLE1"), !title.isEmpty else { return nil }
                let id = row.text("ZIDENTIFIER") ?? UUID().uuidString
                let snippet = row.text("ZSNIPPET") ?? ""
                let coreDataRefTime = row.double("ZMODIFICATIONDATE1")
                let modDate = coreDataRefTime.map { Date(timeIntervalSinceReferenceDate: $0) }
                return AppleNoteRecord(id: id, title: title, body: snippet, folder: "Notes", modifiedAt: modDate)
            }
        } catch {
            return []
        }
    }

    private func runAppleScript(_ source: String) -> Bool {
        guard let script = NSAppleScript(source: source) else { return false }
        var err: NSDictionary?
        script.executeAndReturnError(&err)
        return err == nil
    }
}

/// Search provider for Apple Notes (`notes` / `beiwanglu` / direct search).
public final class AppleNotesProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.applenotes"
    public let displayName = "Apple Notes"
    public let supportedCategories: [SearchCategory] = [.note]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["applenotes", "beiwanglu"]

    private let dataSource: AppleNotesDataSource
    private let lock = NSLock()
    private var notesByItemID: [String: AppleNoteRecord] = [:]

    public init(dataSource: AppleNotesDataSource = LiveAppleNotesDataSource()) {
        self.dataSource = dataSource
    }

    public func warmCacheAsync() {
        if let live = dataSource as? LiveAppleNotesDataSource {
            live.warmCacheAsync()
        }
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }
        if let activeExt = query.activeExtensionID, !activeExt.isEmpty, activeExt.uppercased() != "APPLE_NOTES" {
            return []
        }
        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if query.activeExtensionID == "APPLE_NOTES" {
            return matchNotes(queryText: trimmed, limit: context.maxResults)
        }
        if triggerKeywords.contains(lower) {
            return [
                SearchItem(
                    id: "ext:applenotes",
                    title: "Apple Notes",
                    subtitle: "Search Apple Notes (Tab to enter)",
                    category: .note,
                    iconName: "note.text",
                    keywords: triggerKeywords,
                    supportsSecondaryMode: true,
                    score: 910.0,
                    actions: [
                        ActionItem(id: "appleNotesCreate", kind: .newDocument, title: "New Apple Note", iconName: "square.and.pencil", commandBadge: "N", isPrimary: true)
                    ]
                )
            ]
        }
        for kw in triggerKeywords where lower.hasPrefix(kw + " ") {
            return matchNotes(queryText: String(trimmed.dropFirst(kw.count + 1)), limit: context.maxResults)
        }

        guard !trimmed.isEmpty else { return [] }
        return matchNotes(queryText: trimmed, limit: min(15, context.maxResults))
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        matchNotes(queryText: subQuery, limit: context.maxResults)
    }

    public func matchNotes(queryText: String, limit: Int = 30) -> [SearchItem] {
        let notes = dataSource.fetchNotes()
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))

        lock.lock()
        for n in notes {
            notesByItemID["applenote:\(n.id)"] = n
        }
        lock.unlock()

        var out: [SearchItem] = []
        for note in notes {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 480.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: note.title,
                    subtitle: note.body,
                    keywords: [note.folder],
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            out.append(SearchItem(
                id: "applenote:\(note.id)",
                title: note.title,
                subtitle: "Apple Notes · \(note.folder)",
                category: .note,
                iconName: "note.text",
                bundleIdentifier: "com.apple.Notes",
                score: eval.score - 45.0,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "appleNotesOpen", kind: .open, title: "Open in Notes", iconName: "note.text", commandBadge: "O", isPrimary: true),
                    ActionItem(id: "appleNotesCopyContent", kind: .copy, title: "Copy Content", iconName: "doc.on.doc", commandBadge: "C"),
                    ActionItem(id: "appleNotesCreate", kind: .newDocument, title: "New Note", iconName: "square.and.pencil", commandBadge: "N"),
                    ActionItem(id: "appleNotesDelete", kind: .deleteNote, title: "Delete Note", iconName: "trash", commandBadge: "D", requiresConfirmation: true)
                ],
                preview: .markdown(title: note.title, markdown: "# \(note.title)\n\n\(note.body)")
            ))
        }
        out.sort { $0.score > $1.score }
        return Array(out.prefix(limit))
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if item.id == "ext:applenotes" && action.kind != .newDocument {
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                enteredExtensionMode: .inAppSearch(extensionID: "APPLE_NOTES", title: "Apple Notes")
            )
        }

        let note = lookupNote(forItemID: item.id)

        switch action.kind {
        case .open:
            if let note {
                _ = dataSource.openNote(id: note.id)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .copy:
            let content = note.map { "\($0.title)\n\n\($0.body)" } ?? item.title
            FileActionExecutor.copyToPasteboard(content)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied note content")
        case .newDocument:
            let ok = dataSource.createNote(title: "New Note", body: "")
            return ActionExecutionResult(shouldDismissLauncher: ok, bannerMessage: ok ? "Created note" : nil)
        case .deleteNote:
            if let note {
                let ok = dataSource.deleteNote(id: note.id)
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: ok ? "Deleted note" : nil)
            }
            return ActionExecutionResult(shouldDismissLauncher: false)
        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    private func lookupNote(forItemID itemID: String) -> AppleNoteRecord? {
        lock.lock()
        defer { lock.unlock() }
        return notesByItemID[itemID]
    }
}

// MARK: - Apple Shortcuts Integration

public protocol ShortcutsCommandRunning: Sendable {
    func listShortcutNames() -> [String]
    func runShortcut(name: String, input: String?) -> (exitCode: Int32, output: String)
    func openShortcutInApp(name: String) -> Bool
}

public final class LiveShortcutsRunner: ShortcutsCommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var cachedNames: [String] = []
    private var lastFetchAt: Date?
    private var isRefreshing = false
    private let cacheTTL: TimeInterval

    public init(cacheTTL: TimeInterval = 120.0) {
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
            let names = self.performListShortcutNames()
            self.lock.lock()
            self.cachedNames = names
            self.lastFetchAt = Date()
            self.isRefreshing = false
            self.lock.unlock()
        }
    }

    public func listShortcutNames() -> [String] {
        lock.lock()
        let fresh = lastFetchAt.map { Date().timeIntervalSince($0) < cacheTTL } == true
        let current = cachedNames
        lock.unlock()
        if fresh {
            return current
        }
        // Stale-while-revalidate: never stall keystrokes on `/usr/bin/shortcuts list`
        warmCacheAsync()
        return current
    }

    private func performListShortcutNames() -> [String] {
        let executable = "/usr/bin/shortcuts"
        guard FileManager.default.isExecutableFile(atPath: executable) else { return [] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = ["list"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let deadline = Date().addingTimeInterval(0.35)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if proc.isRunning {
                proc.terminate()
                return []
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard proc.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8) else {
                return []
            }
            return text
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } catch {
            return []
        }
    }

    public func runShortcut(name: String, input: String?) -> (exitCode: Int32, output: String) {
        let executable = "/usr/bin/shortcuts"
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return (-1, "shortcuts CLI unavailable")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        var args = ["run", name]
        var tempInputURL: URL?

        if let input, !input.isEmpty {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oribar-sc-in-\(UUID().uuidString).txt")
            try? input.write(to: tmp, atomically: true, encoding: .utf8)
            args.append(contentsOf: ["-i", tmp.path])
            tempInputURL = tmp
        }
        defer {
            if let tempInputURL { try? FileManager.default.removeItem(at: tempInputURL) }
        }

        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(data: outData.isEmpty ? errData : outData, encoding: .utf8) ?? ""
            return (proc.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    public func openShortcutInApp(name: String) -> Bool {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        return FileActionExecutor.openURL("shortcuts://open-shortcut?name=\(encoded)")
    }
}

/// Searches and runs Apple Shortcuts (`shortcuts list` / `shortcuts run`).
public final class AppleShortcutsProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.shortcuts"
    public let displayName = "Apple Shortcuts"
    public let supportedCategories: [SearchCategory] = [.shortcut]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["sc", "shortcut", "shortcuts", "kjzl", "kuaijiezhiling"]

    private let runner: ShortcutsCommandRunning

    public init(runner: ShortcutsCommandRunning = LiveShortcutsRunner()) {
        self.runner = runner
    }

    public func warmCacheAsync() {
        if let live = runner as? LiveShortcutsRunner {
            live.warmCacheAsync()
        }
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }
        if let activeExt = query.activeExtensionID, !activeExt.isEmpty {
            let unrelatedBuiltIns: Set<String> = [
                "APP", "FILE", "FOLDER", "CLIPBOARD", "TRANSLATE", "AI",
                "SCREENSHOT", "WINDOW", "SYSTEM_COMMANDS", "DEVTOOLS",
                "OPEN_TABS", "BOOKMARKS", "NOTES", "APPLE_NOTES"
            ]
            if unrelatedBuiltIns.contains(activeExt.uppercased()) {
                return []
            }
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if query.activeExtensionID == "SHORTCUTS" {
            return matchShortcuts(queryText: trimmed, limit: context.maxResults)
        }
        if triggerKeywords.contains(lower) {
            return matchShortcuts(queryText: "", limit: context.maxResults)
        }
        for kw in triggerKeywords where lower.hasPrefix(kw + " ") {
            return matchShortcuts(queryText: String(trimmed.dropFirst(kw.count + 1)), limit: context.maxResults)
        }
        guard !trimmed.isEmpty else { return [] }
        return matchShortcuts(queryText: trimmed, limit: min(15, context.maxResults))
    }

    public func matchShortcuts(queryText: String, limit: Int = 30) -> [SearchItem] {
        let names = runner.listShortcutNames()
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))

        var out: [SearchItem] = []
        for name in names {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 470.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: name,
                    subtitle: "Apple Shortcut",
                    keywords: ["shortcut", "快捷指令"],
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            out.append(SearchItem(
                id: "shortcut:\(name)",
                title: name,
                subtitle: "Apple Shortcut · Run or View",
                category: .shortcut,
                iconName: "square.stack.3d.up.fill",
                bundleIdentifier: "com.apple.shortcuts",
                supportsSecondaryMode: true,
                score: eval.score - 35.0,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "appleShortcutsRun", kind: .runShortcut, title: "Run Shortcut", iconName: "play.fill", commandBadge: "O", isPrimary: true),
                    ActionItem(id: "appleShortcutsView", kind: .open, title: "Edit in Shortcuts", iconName: "slider.horizontal.3", commandBadge: "E")
                ],
                preview: .metadata(
                    title: name,
                    subtitle: "Apple Shortcuts",
                    iconPath: "/System/Applications/Shortcuts.app",
                    rows: [
                        MetadataRow(label: "Shortcut", value: name),
                        MetadataRow(label: "Runner", value: "/usr/bin/shortcuts run")
                    ]
                ),
                metadata: ["shortcutName": name]
            ))
        }
        out.sort { $0.score > $1.score }
        return Array(out.prefix(limit))
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        guard let name = item.metadata["shortcutName"] else { return [] }
        return [SearchItem(
            id: item.id,
            title: item.title,
            subtitle: subQuery.isEmpty ? "Run \(name)" : "Run \(name) with input: \(subQuery)",
            category: item.category,
            iconName: item.iconName,
            iconPath: item.iconPath,
            filePath: item.filePath,
            urlString: item.urlString,
            bundleIdentifier: item.bundleIdentifier,
            keywords: item.keywords,
            supportsSecondaryMode: item.supportsSecondaryMode,
            alias: item.alias,
            score: item.score,
            matchRanges: item.matchRanges,
            actions: item.actions,
            preview: item.preview,
            metadata: item.metadata.merging(["inputArgument": subQuery]) { _, new in new }
        )]
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        let name = item.metadata["shortcutName"] ?? item.title
        switch action.kind {
        case .runShortcut, .execute:
            let input = item.metadata["inputArgument"]
            let res = runner.runShortcut(name: name, input: input)
            return ActionExecutionResult(
                shouldDismissLauncher: res.exitCode == 0,
                bannerMessage: res.exitCode == 0
                    ? (res.output.isEmpty ? "Ran shortcut: \(name)" : res.output)
                    : "Shortcut failed: \(res.output)"
            )
        case .open:
            _ = runner.openShortcutInApp(name: name)
            return ActionExecutionResult(shouldDismissLauncher: true)
        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }
}

// MARK: - Third-Party Deep Integrations (Bear, Obsidian, Craft, Dash, 1Password, DEVONthink, Zotero, FileMaker, Contacts)

public enum DeepIntegrationKind: String, Codable, Hashable, Sendable, CaseIterable {
    case bear
    case obsidian
    case craft
    case dash
    case onePassword
    case devonThink
    case zotero
    case fileMaker
    case contacts

    public var displayName: String {
        switch self {
        case .bear: return "Bear"
        case .obsidian: return "Obsidian"
        case .craft: return "Craft"
        case .dash: return "Dash"
        case .onePassword: return "1Password"
        case .devonThink: return "DEVONthink"
        case .zotero: return "Zotero"
        case .fileMaker: return "FileMaker"
        case .contacts: return "Contacts"
        }
    }

    public var bundleIdentifiers: [String] {
        switch self {
        case .bear: return ["net.shinyfrog.bear"]
        case .obsidian: return ["md.obsidian"]
        case .craft: return ["com.lukilabs.lukiapp", "com.lukilabs.lukiapp-setapp"]
        case .dash: return ["com.kapeli.dashdoc", "com.kapeli.dash-setapp"]
        case .onePassword: return ["com.1password.1password", "com.agilebits.onepassword7"]
        case .devonThink: return ["com.devon-technologies.think3", "com.devon-technologies.think4"]
        case .zotero: return ["org.zotero.zotero"]
        case .fileMaker: return ["com.filemaker.client.pro12", "com.filemaker.client.pro"]
        case .contacts: return ["com.apple.AddressBook"]
        }
    }
}

public struct IntegrationAvailability: Hashable, Sendable {
    public let kind: DeepIntegrationKind
    public let isAvailable: Bool
    public let appPath: String?
    public let dataPath: String?
    public let detail: String

    public init(
        kind: DeepIntegrationKind,
        isAvailable: Bool,
        appPath: String? = nil,
        dataPath: String? = nil,
        detail: String
    ) {
        self.kind = kind
        self.isAvailable = isAvailable
        self.appPath = appPath
        self.dataPath = dataPath
        self.detail = detail
    }
}

public struct DeepIntegrationRecord: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: DeepIntegrationKind
    public let title: String
    public let subtitle: String
    public let body: String?
    public let deepLinkURL: String
    public let filePath: String?
    public let category: SearchCategory

    public init(
        id: String,
        kind: DeepIntegrationKind,
        title: String,
        subtitle: String,
        body: String? = nil,
        deepLinkURL: String,
        filePath: String? = nil,
        category: SearchCategory = .note
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.deepLinkURL = deepLinkURL
        self.filePath = filePath
        self.category = category
    }
}

public struct ContactRecord: Identifiable, Hashable, Sendable {
    public let id: String
    public let fullName: String
    public let phones: [String]
    public let emails: [String]
    public let organization: String?

    public init(
        id: String,
        fullName: String,
        phones: [String] = [],
        emails: [String] = [],
        organization: String? = nil
    ) {
        self.id = id
        self.fullName = fullName
        self.phones = phones
        self.emails = emails
        self.organization = organization
    }
}

public protocol DeepIntegrationDataSource: Sendable {
    func detectAvailability(homeDirectory: String) -> [DeepIntegrationKind: IntegrationAvailability]
    func fetchRecords(homeDirectory: String) -> [DeepIntegrationRecord]
    func fetchContacts() -> [ContactRecord]
}

public final class LiveDeepIntegrationDataSource: DeepIntegrationDataSource, @unchecked Sendable {
    private let lock = NSLock()
    private var cachedRecords: [DeepIntegrationRecord] = []
    private var lastFetchAt: Date?
    private var isRefreshingRecords = false
    private var cachedAvailabilityByHome: [String: (map: [DeepIntegrationKind: IntegrationAvailability], expiresAt: Date)] = [:]
    private let cacheTTL: TimeInterval

    public init(cacheTTL: TimeInterval = 60.0) {
        self.cacheTTL = cacheTTL
    }

    public func detectAvailability(homeDirectory: String = NSHomeDirectory()) -> [DeepIntegrationKind: IntegrationAvailability] {
        let now = Date()
        lock.lock()
        if let hit = cachedAvailabilityByHome[homeDirectory], hit.expiresAt > now {
            lock.unlock()
            return hit.map
        }
        lock.unlock()

        var result: [DeepIntegrationKind: IntegrationAvailability] = [:]
        let fm = FileManager.default

        for kind in DeepIntegrationKind.allCases {
            var appPath: String?
            for bid in kind.bundleIdentifiers {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    appPath = url.path
                    break
                }
            }

            let dataPath: String?
            switch kind {
            case .bear:
                let p = "\(homeDirectory)/Library/Group Containers/9K33E3U3T4.net.shinyfrog.bear/Application Data/database.sqlite"
                dataPath = fm.fileExists(atPath: p) ? p : nil
            case .obsidian:
                let p = "\(homeDirectory)/Library/Application Support/obsidian/obsidian.json"
                dataPath = fm.fileExists(atPath: p) ? p : nil
            case .craft:
                let p = "\(homeDirectory)/Library/Containers/com.lukilabs.lukiapp"
                dataPath = fm.fileExists(atPath: p) ? p : nil
            case .dash:
                let p = "\(homeDirectory)/Library/Application Support/Dash/DocSets"
                dataPath = fm.fileExists(atPath: p) ? p : nil
            case .onePassword:
                let opPaths = ["/opt/homebrew/bin/op", "/usr/local/bin/op"]
                dataPath = opPaths.first(where: { fm.isExecutableFile(atPath: $0) })
            case .devonThink:
                let p = "\(homeDirectory)/Databases"
                dataPath = fm.fileExists(atPath: p) ? p : nil
            case .zotero:
                let p = "\(homeDirectory)/Zotero/zotero.sqlite"
                dataPath = fm.fileExists(atPath: p) ? p : nil
            case .fileMaker:
                dataPath = nil
            case .contacts:
                let authorized = CNContactStore.authorizationStatus(for: .contacts) == .authorized
                result[kind] = IntegrationAvailability(
                    kind: .contacts,
                    isAvailable: authorized,
                    appPath: appPath,
                    dataPath: nil,
                    detail: authorized ? "Contacts authorized" : "Contacts permission not granted"
                )
                continue
            }

            let available = (appPath != nil) || (dataPath != nil)
            result[kind] = IntegrationAvailability(
                kind: kind,
                isAvailable: available,
                appPath: appPath,
                dataPath: dataPath,
                detail: available ? "Available" : "\(kind.displayName) not installed"
            )
        }
        lock.lock()
        cachedAvailabilityByHome[homeDirectory] = (map: result, expiresAt: Date().addingTimeInterval(cacheTTL))
        lock.unlock()
        return result
    }

    public func warmCacheAsync(homeDirectory: String = NSHomeDirectory()) {
        lock.lock()
        if isRefreshingRecords {
            lock.unlock()
            return
        }
        isRefreshingRecords = true
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let availability = self.detectAvailability(homeDirectory: homeDirectory)
            var records: [DeepIntegrationRecord] = []

            if let bearDB = availability[.bear]?.dataPath {
                records.append(contentsOf: Self.readBearNotes(sqlitePath: bearDB))
            }
            if let obsidianConfig = availability[.obsidian]?.dataPath {
                let obsRecords = Self.runBounded(timeout: 0.25) {
                    Self.readObsidianVaults(configPath: obsidianConfig)
                } ?? []
                records.append(contentsOf: obsRecords)
            }
            if let dashDir = availability[.dash]?.dataPath {
                records.append(contentsOf: Self.readDashDocsets(docsetsDir: dashDir))
            }
            if let zoteroDB = availability[.zotero]?.dataPath {
                records.append(contentsOf: Self.readZoteroItems(sqlitePath: zoteroDB))
            }

            self.lock.lock()
            self.cachedRecords = records
            self.lastFetchAt = Date()
            self.isRefreshingRecords = false
            self.lock.unlock()
        }
    }

    public func fetchRecords(homeDirectory: String = NSHomeDirectory()) -> [DeepIntegrationRecord] {
        lock.lock()
        let fresh = lastFetchAt.map { Date().timeIntervalSince($0) < cacheTTL } == true
        let current = cachedRecords
        lock.unlock()
        if fresh {
            return current
        }
        warmCacheAsync(homeDirectory: homeDirectory)
        return current
    }

    private final class BoundedResultBox<T>: @unchecked Sendable {
        var value: T?
    }

    private static func runBounded<T: Sendable>(
        timeout: TimeInterval,
        work: @escaping @Sendable () -> T
    ) -> T? {
        let box = BoundedResultBox<T>()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.value = work()
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            return nil
        }
        return box.value
    }

    public func fetchContacts() -> [ContactRecord] {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else {
            return []
        }
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        var contacts: [ContactRecord] = []
        let request = CNContactFetchRequest(keysToFetch: keys)
        try? store.enumerateContacts(with: request) { contact, stop in
            let full = [contact.givenName, contact.familyName]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let display = full.isEmpty ? contact.organizationName : full
            guard !display.isEmpty else { return }
            contacts.append(ContactRecord(
                id: contact.identifier,
                fullName: display,
                phones: contact.phoneNumbers.map { $0.value.stringValue },
                emails: contact.emailAddresses.map { String($0.value) },
                organization: contact.organizationName.isEmpty ? nil : contact.organizationName
            ))
            if contacts.count >= 500 {
                stop.pointee = true
            }
        }
        return contacts
    }

    // MARK: - Safe Read-Only SQLite & JSON Readers

    public static func readBearNotes(sqlitePath: String) -> [DeepIntegrationRecord] {
        guard let rows = queryReadOnlySQLite(
            path: sqlitePath,
            sql: "SELECT ZUNIQUEIDENTIFIER, ZTITLE, ZTEXT FROM ZSFNOTE WHERE ZTRASHED = 0 AND ZARCHIVED = 0 ORDER BY ZMODIFICATIONDATE DESC LIMIT 200;"
        ) else { return [] }
        return rows.compactMap { row in
            guard let id = row.text("ZUNIQUEIDENTIFIER"),
                  let title = row.text("ZTITLE"), !title.isEmpty else { return nil }
            let body = row.text("ZTEXT") ?? ""
            return DeepIntegrationRecord(
                id: "bear:\(id)",
                kind: .bear,
                title: title,
                subtitle: "Bear Note",
                body: body,
                deepLinkURL: "bear://x-callback-url/open-note?id=\(id)",
                category: .note
            )
        }
    }

    public static func readObsidianVaults(configPath: String, maxNotesPerVault: Int = 150) -> [DeepIntegrationRecord] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = json["vaults"] as? [String: [String: Any]] else {
            return []
        }

        var records: [DeepIntegrationRecord] = []
        let fm = FileManager.default
        for (_, info) in vaults {
            guard let vaultPath = info["path"] as? String else { continue }
            let vaultURL = URL(fileURLWithPath: vaultPath)
            let vaultName = vaultURL.lastPathComponent
            let encodedVault = vaultName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? vaultName

            guard let enumerator = fm.enumerator(
                at: vaultURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            var count = 0
            while let url = enumerator.nextObject() as? URL, count < maxNotesPerVault {
                if url.pathExtension.lowercased() == "md" {
                    let relPath = String(url.path.dropFirst(vaultURL.path.count + 1))
                    let encodedFile = relPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? relPath
                    let title = url.deletingPathExtension().lastPathComponent
                    let previewBody = try? String(contentsOf: url, encoding: .utf8)
                    records.append(DeepIntegrationRecord(
                        id: "obsidian:\(url.path)",
                        kind: .obsidian,
                        title: title,
                        subtitle: "Obsidian [\(vaultName)] · \(relPath)",
                        body: previewBody.map { String($0.prefix(8192)) },
                        deepLinkURL: "obsidian://open?vault=\(encodedVault)&file=\(encodedFile)",
                        filePath: url.path,
                        category: .note
                    ))
                    count += 1
                }
            }
        }
        return records
    }

    public static func readDashDocsets(docsetsDir: String) -> [DeepIntegrationRecord] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: docsetsDir) else { return [] }
        var out: [DeepIntegrationRecord] = []
        for item in items where item.hasSuffix(".docset") {
            let dsidxPath = "\(docsetsDir)/\(item)/Contents/Resources/docSet.dsidx"
            let docsetName = (item as NSString).deletingPathExtension
            if let rows = queryReadOnlySQLite(path: dsidxPath, sql: "SELECT name, type, path FROM searchIndex LIMIT 80;") {
                for row in rows {
                    guard let name = row.text("name"), !name.isEmpty else { continue }
                    let type = row.text("type") ?? "Doc"
                    let q = "\(docsetName):\(name)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
                    out.append(DeepIntegrationRecord(
                        id: "dash:\(docsetName):\(name):\(type)",
                        kind: .dash,
                        title: name,
                        subtitle: "Dash [\(docsetName)] · \(type)",
                        deepLinkURL: "dash://\(q)",
                        category: .extensionTool
                    ))
                }
            }
        }
        return out
    }

    public static func readZoteroItems(sqlitePath: String) -> [DeepIntegrationRecord] {
        guard let rows = queryReadOnlySQLite(path: sqlitePath, sql: """
            SELECT i.key AS item_key, v.value AS title
            FROM items i
            JOIN itemData d ON i.itemID = d.itemID
            JOIN fields f ON d.fieldID = f.fieldID
            JOIN itemDataValues v ON d.valueID = v.valueID
            WHERE f.fieldName = 'title'
            LIMIT 150;
            """) else { return [] }
        return rows.compactMap { row in
            guard let key = row.text("item_key"),
                  let title = row.text("title"), !title.isEmpty else { return nil }
            return DeepIntegrationRecord(
                id: "zotero:\(key)",
                kind: .zotero,
                title: title,
                subtitle: "Zotero Reference",
                deepLinkURL: "zotero://select/library/items/\(key)",
                category: .file
            )
        }
    }

    private static func queryReadOnlySQLite(path: String, sql: String) -> [SQLiteRow]? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("oribar-ro-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tempDir) }
            let copied = tempDir.appendingPathComponent("copy.sqlite")
            try fm.copyItem(at: URL(fileURLWithPath: path), to: copied)
            let store = try SQLiteStore(url: copied, enableWAL: false)
            return try store.query(sql)
        } catch {
            return nil
        }
    }
}

/// Provides search & action hooks across Bear, Obsidian, Craft, Dash, 1Password, DEVONthink,
/// Zotero, FileMaker, and Contacts (`dh`/`dianhua`), degrading gracefully when unavailable.
public final class ThirdPartyIntegrationsProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.integrations"
    public let displayName = "Deep App Integrations"
    public let supportedCategories: [SearchCategory] = [.note, .contact, .extensionTool]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["bear", "obsidian", "craft", "dash", "1password", "1p", "devonthink", "dt", "zotero", "filemaker", "dh", "dianhua"]

    private let dataSource: DeepIntegrationDataSource
    private let homeDirectory: String

    public init(
        dataSource: DeepIntegrationDataSource = LiveDeepIntegrationDataSource(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.dataSource = dataSource
        self.homeDirectory = homeDirectory
    }

    public func warmCacheAsync() {
        if let live = dataSource as? LiveDeepIntegrationDataSource {
            live.warmCacheAsync(homeDirectory: homeDirectory)
        }
    }

    public func availabilitySummary() -> [DeepIntegrationKind: IntegrationAvailability] {
        dataSource.detectAvailability(homeDirectory: homeDirectory)
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }
        if let activeExt = query.activeExtensionID, !activeExt.isEmpty {
            let unrelatedBuiltIns: Set<String> = [
                "APP", "FILE", "FOLDER", "CLIPBOARD", "TRANSLATE", "AI",
                "SCREENSHOT", "WINDOW", "SYSTEM_COMMANDS", "DEVTOOLS",
                "OPEN_TABS", "BOOKMARKS", "NOTES", "APPLE_NOTES"
            ]
            if unrelatedBuiltIns.contains(activeExt.uppercased()) {
                return []
            }
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let availability = dataSource.detectAvailability(homeDirectory: homeDirectory)
        var results: [SearchItem] = []

        // 1. Contacts (`dh` / `dianhua`)
        if lower == "dh" || lower == "dianhua" || lower.hasPrefix("dh ") || lower.hasPrefix("dianhua ") {
            let sub = lower.hasPrefix("dh ") ? String(trimmed.dropFirst(3))
                : (lower.hasPrefix("dianhua ") ? String(trimmed.dropFirst(8)) : "")
            return searchContacts(queryText: sub, availability: availability[.contacts])
        }

        // 2. Integration keyword hubs (`bear`, `obsidian`, `craft`, `dash`, `1p`, `dt`, `zotero`, `filemaker`)
        let keywordKindMap: [(String, DeepIntegrationKind)] = [
            ("bear", .bear), ("obsidian", .obsidian), ("craft", .craft),
            ("dash", .dash), ("1password", .onePassword), ("1p", .onePassword),
            ("devonthink", .devonThink), ("dt", .devonThink), ("zotero", .zotero),
            ("filemaker", .fileMaker)
        ]

        for (kw, kind) in keywordKindMap {
            if lower == kw {
                let info = availability[kind]
                let available = info?.isAvailable ?? false
                results.append(SearchItem(
                    id: "integration:\(kind.rawValue)",
                    title: "\(kind.displayName) Integration",
                    subtitle: available ? "Installed · Search \(kind.displayName) items" : "\(kind.displayName) not installed",
                    category: .extensionTool,
                    iconName: "puzzlepiece.extension",
                    iconPath: info?.appPath,
                    filePath: info?.appPath,
                    keywords: [kw, kind.displayName],
                    supportsSecondaryMode: available,
                    score: 880.0,
                    actions: available
                        ? [ActionItem(id: "openApp", kind: .open, title: "Open \(kind.displayName)", iconName: "arrow.up.forward.app", commandBadge: "O", isPrimary: true)]
                        : [],
                    preview: .metadata(
                        title: kind.displayName,
                        subtitle: info?.detail ?? "Not installed",
                        iconPath: info?.appPath,
                        rows: [
                            MetadataRow(label: "Status", value: available ? "Available" : "Not Installed"),
                            MetadataRow(label: "App Path", value: info?.appPath ?? "—"),
                            MetadataRow(label: "Data Path", value: info?.dataPath ?? "—")
                        ]
                    ),
                    metadata: ["integrationKind": kind.rawValue]
                ))
            }
        }

        // 3. Direct search across accessible records (Bear, Obsidian, Dash, Zotero, etc.)
        if !trimmed.isEmpty {
            let records = dataSource.fetchRecords(homeDirectory: homeDirectory)
            let spec = ParsedQuerySpec(query: query)
            for rec in records {
                guard let eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: rec.title,
                    subtitle: rec.subtitle,
                    keywords: [rec.kind.displayName],
                    fuzzyEnabled: true
                ) else {
                    continue
                }
                let preview: PreviewContent = rec.body.map { .markdown(title: rec.title, markdown: $0) }
                    ?? .metadata(title: rec.title, subtitle: rec.subtitle, iconPath: nil, rows: [
                        MetadataRow(label: "Source", value: rec.kind.displayName),
                        MetadataRow(label: "Link", value: rec.deepLinkURL)
                    ])
                results.append(SearchItem(
                    id: rec.id,
                    title: rec.title,
                    subtitle: rec.subtitle,
                    category: rec.category,
                    iconName: "doc.text.magnifyingglass",
                    filePath: rec.filePath,
                    urlString: rec.deepLinkURL,
                    score: eval.score - 55.0,
                    matchRanges: eval.matchRanges,
                    actions: [
                        ActionItem(id: "openDeepLink", kind: .openLink, title: "Open in \(rec.kind.displayName)", iconName: "arrow.up.forward.app", commandBadge: "O", isPrimary: true),
                        ActionItem(id: "copyDeepLink", kind: .copyLink, title: "Copy Deep Link", iconName: "link", commandBadge: "C")
                    ],
                    preview: preview
                ))
            }
        }

        return results.sorted { $0.score > $1.score }
    }

    public func searchContacts(queryText: String, availability: IntegrationAvailability?) -> [SearchItem] {
        let contacts = dataSource.fetchContacts()
        if contacts.isEmpty && availability?.isAvailable == false {
            return [
                SearchItem(
                    id: "contacts:permission",
                    title: "Contacts Permission Required",
                    subtitle: "Grant Contacts access in Privacy & Security to search contacts",
                    category: .contact,
                    iconName: "person.crop.circle.badge.exclamationmark",
                    score: 850.0,
                    actions: [
                        ActionItem(id: "openPrivacy", kind: .open, title: "Open Privacy Settings", iconName: "gearshape", commandBadge: "O", isPrimary: true)
                    ]
                )
            ]
        }

        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))
        var items: [SearchItem] = []
        for contact in contacts {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 460.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: contact.fullName,
                    subtitle: contact.phones.first ?? contact.emails.first ?? "",
                    keywords: contact.phones + contact.emails + [contact.organization ?? ""],
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            var rows: [MetadataRow] = [MetadataRow(label: "Name", value: contact.fullName)]
            for phone in contact.phones { rows.append(MetadataRow(label: "Phone", value: phone)) }
            for email in contact.emails { rows.append(MetadataRow(label: "Email", value: email)) }
            if let org = contact.organization { rows.append(MetadataRow(label: "Org", value: org)) }

            let primaryTarget = contact.phones.first.map { "tel:\($0)" }
                ?? contact.emails.first.map { "mailto:\($0)" }

            items.append(SearchItem(
                id: "contact:\(contact.id)",
                title: contact.fullName,
                subtitle: [contact.phones.first, contact.emails.first].compactMap { $0 }.joined(separator: " · "),
                category: .contact,
                iconName: "person.crop.circle",
                urlString: primaryTarget,
                score: eval.score - 20.0,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "copyContact", kind: .copy, title: "Copy Phone/Email", iconName: "doc.on.doc", commandBadge: "C", isPrimary: true),
                    ActionItem(id: "openContact", kind: .openLink, title: "Call / Email", iconName: "phone", commandBadge: "O")
                ],
                preview: .metadata(title: contact.fullName, subtitle: contact.organization, iconPath: nil, rows: rows)
            ))
        }
        return items.sorted { $0.score > $1.score }
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if item.id == "contacts:permission" {
            _ = FileActionExecutor.openURL("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
            return ActionExecutionResult(shouldDismissLauncher: true)
        }
        switch action.kind {
        case .open, .openLink:
            if let urlStr = item.urlString {
                _ = FileActionExecutor.openURL(urlStr)
            } else if let path = item.filePath {
                _ = FileActionExecutor.openFile(at: path)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .copy, .copyLink:
            let val = item.urlString ?? item.subtitle
            FileActionExecutor.copyToPasteboard(val)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(val)")
        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }
}
