import Foundation
import OribarCore

/// Unified `OribarClipboard` module coordinating `ClipboardStore`, `SequentialPasteQueue`,
/// `SnippetStore`, `SnippetTemplateEngine`, and `SearchProvider` integration.
public final class OribarClipboardModule: SearchProvider, @unchecked Sendable {
    public static let clipboardLauncherItemID = "io.oribar.clipboard.launcher"
    public static let snippetsLauncherItemID = "io.oribar.snippets.launcher"

    public let providerID = "io.oribar.clipboard"
    public let displayName = "Clipboard & Snippets"
    public let supportedCategories: [SearchCategory] = [.clipboard, .snippet]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["clipboard", "snippet", "剪贴板", "片段", "cb"]

    public let sqliteStore: SQLiteStore
    public let pasteboardClient: PasteboardClient
    public let clipboardStore: ClipboardStore
    public let sequentialQueue: SequentialPasteQueue
    public let templateEngine: SnippetTemplateEngine
    public let snippetStore: SnippetStore
    private let pinyinEngine: PinyinEngine

    public convenience init() {
        let supportDir = SettingsStore.shared.applicationSupportDirectory
        let dbURL = supportDir
            .appendingPathComponent("Databases", isDirectory: true)
            .appendingPathComponent("oribar.sqlite3")
        let storageDir = supportDir.appendingPathComponent("Pasteboard", isDirectory: true)
        let config = ClipboardConfiguration(snapshot: SettingsStore.shared.snapshot)

        if let db = try? SQLiteStore(url: dbURL),
           let module = try? OribarClipboardModule(
               sqliteStore: db,
               storageDirectory: storageDir,
               pasteboardClient: SystemPasteboardClient(),
               pasteEventDispatcher: SystemPasteEventDispatcher(),
               configuration: config
           ) {
            self.init(wrapping: module)
            return
        }

        let memoryDB = try! SQLiteStore.inMemory()
        let fallback = try! OribarClipboardModule(
            sqliteStore: memoryDB,
            storageDirectory: nil,
            pasteboardClient: InMemoryPasteboardClient(),
            pasteEventDispatcher: SystemPasteEventDispatcher(),
            configuration: config
        )
        self.init(wrapping: fallback)
    }

    private init(wrapping other: OribarClipboardModule) {
        self.sqliteStore = other.sqliteStore
        self.pasteboardClient = other.pasteboardClient
        self.clipboardStore = other.clipboardStore
        self.sequentialQueue = other.sequentialQueue
        self.templateEngine = other.templateEngine
        self.snippetStore = other.snippetStore
        self.pinyinEngine = other.pinyinEngine
    }

    public init(
        sqliteStore: SQLiteStore,
        storageDirectory: URL? = nil,
        pasteboardClient: PasteboardClient = SystemPasteboardClient(),
        pasteEventDispatcher: PasteEventDispatching = SystemPasteEventDispatcher(),
        configuration: ClipboardConfiguration = ClipboardConfiguration(),
        scriptEvaluator: SnippetScriptEvaluating = ProcessSnippetScriptEvaluator(),
        pinyinEngine: PinyinEngine = .shared
    ) throws {
        self.sqliteStore = sqliteStore
        self.pasteboardClient = pasteboardClient
        self.pinyinEngine = pinyinEngine

        self.clipboardStore = try ClipboardStore(
            sqlite: sqliteStore,
            storageDirectory: storageDirectory,
            pasteboardClient: pasteboardClient,
            pasteEventDispatcher: pasteEventDispatcher,
            configuration: configuration,
            pinyinEngine: pinyinEngine
        )

        self.sequentialQueue = SequentialPasteQueue(
            pasteboardClient: pasteboardClient,
            pasteEventDispatcher: pasteEventDispatcher,
            clipboardStore: self.clipboardStore,
            plainTextOnly: configuration.defaultPlainText
        )

        self.templateEngine = SnippetTemplateEngine(scriptEvaluator: scriptEvaluator)
        self.snippetStore = try SnippetStore(
            sqlite: sqliteStore,
            templateEngine: self.templateEngine,
            pasteboardClient: pasteboardClient,
            pasteEventDispatcher: pasteEventDispatcher,
            clipboardStore: self.clipboardStore,
            pinyinEngine: pinyinEngine
        )

        self.clipboardStore.onItemCaptured = { [weak queue = self.sequentialQueue] payload, _ in
            queue?.handleCapturedPayload(payload)
        }
    }

    public func startMonitoring() {
        clipboardStore.startMonitoring()
    }

    public func stopMonitoring() {
        clipboardStore.stopMonitoring()
    }

    // MARK: - SearchProvider

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)

        if query.activeExtensionID == "CLIPBOARD" || query.activeExtensionID == providerID {
            return buildExtensionItems(subQuery: trimmed, maxResults: context.maxResults)
        }

        guard !trimmed.isEmpty else {
            return []
        }

        var results: [SearchItem] = []

        if let clipTrigger = matchLauncherTrigger(
            query: trimmed,
            keywords: ["clipboard", "剪贴板", "cb", "pasteboard"]
        ) {
            results.append(makeClipboardLauncherItem(score: clipTrigger.score, matchRanges: clipTrigger.ranges))
        }

        if let snippetTrigger = matchLauncherTrigger(
            query: trimmed,
            keywords: ["snippet", "snippets", "片段"]
        ) {
            results.append(makeSnippetsLauncherItem(score: snippetTrigger.score, matchRanges: snippetTrigger.ranges))
        }

        let snippetMatches = snippetStore.search(query: trimmed).prefix(max(5, context.maxResults / 2))
        results.append(contentsOf: snippetMatches.map { makeSearchItem(from: $0) })

        let clipMatches = clipboardStore.search(query: trimmed, limit: min(10, context.maxResults))
        results.append(contentsOf: clipMatches.map { makeSearchItem(from: $0) })

        return Array(results.prefix(context.maxResults))
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        if item.id == Self.snippetsLauncherItemID {
            return snippetStore.search(query: subQuery)
                .prefix(context.maxResults)
                .map { makeSearchItem(from: $0) }
        }
        return buildExtensionItems(subQuery: subQuery, maxResults: context.maxResults)
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if item.id == Self.clipboardLauncherItemID {
            if case .custom("sequentialPasteboard") = action.kind {
                return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .sequentialPasteboard)
            }
            return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .clipboardList)
        }

        if item.id == Self.snippetsLauncherItemID {
            return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .snippets)
        }

        if item.category == .clipboard, let clipID = item.metadata["clipboardItemID"] {
            switch action.kind {
            case .open, .execute:
                _ = try clipboardStore.paste(itemID: clipID, mode: .automatic, moveToTop: true, triggerSystemPaste: false)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied to clipboard")
            case .custom("pastePlainText"):
                _ = try clipboardStore.paste(itemID: clipID, mode: .plainText, moveToTop: true, triggerSystemPaste: false)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied as plain text")
            case .custom("pasteFormatted"):
                _ = try clipboardStore.paste(itemID: clipID, mode: .formatted, moveToTop: true, triggerSystemPaste: false)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied formatted item")
            case .copy:
                _ = try clipboardStore.paste(itemID: clipID, mode: .automatic, moveToTop: false, triggerSystemPaste: false)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied to clipboard")
            case .custom("togglePin"):
                let updated = try clipboardStore.togglePin(id: clipID)
                return ActionExecutionResult(
                    shouldDismissLauncher: false,
                    bannerMessage: updated.isPinned ? "Pinned clipboard item" : "Unpinned clipboard item"
                )
            case .moveToTrash, .custom("delete"):
                try clipboardStore.delete(id: clipID)
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Deleted clipboard item")
            default:
                _ = try clipboardStore.paste(itemID: clipID, mode: .automatic, moveToTop: true, triggerSystemPaste: false)
                return ActionExecutionResult(shouldDismissLauncher: true)
            }
        }

        if item.category == .snippet, let snippetID = item.metadata["snippetID"] {
            let result = try await snippetStore.execute(snippetID: snippetID, triggerSystemPaste: false)
            switch action.kind {
            case .copy:
                _ = pasteboardClient.writePlainText(result.renderedText)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied snippet output")
            default:
                let shouldDismiss = result.outputMode != .topNotification
                return ActionExecutionResult(
                    shouldDismissLauncher: shouldDismiss,
                    bannerMessage: result.outputMode == .topNotification ? result.renderedText : nil
                )
            }
        }

        return ActionExecutionResult(shouldDismissLauncher: true)
    }

    // MARK: - SearchItem Builders

    private func buildExtensionItems(subQuery: String, maxResults: Int) -> [SearchItem] {
        let clipMatches = clipboardStore.search(query: subQuery, limit: maxResults)
        let snippetMatches = snippetStore.search(query: subQuery).prefix(maxResults)
        var items = clipMatches.map { makeSearchItem(from: $0) }
        items.append(contentsOf: snippetMatches.map { makeSearchItem(from: $0) })
        return Array(items.prefix(maxResults))
    }

    private func makeClipboardLauncherItem(score: Double, matchRanges: [MatchRange]) -> SearchItem {
        SearchItem(
            id: Self.clipboardLauncherItemID,
            title: "Clipboard History",
            subtitle: "\(clipboardStore.items.count) items · Shift+⌘C",
            category: .clipboard,
            iconName: "doc.on.clipboard",
            keywords: ["clipboard", "剪贴板", "cb", "pasteboard"],
            supportsSecondaryMode: true,
            score: score,
            matchRanges: matchRanges,
            actions: [
                ActionItem(id: "openClipboard", kind: .open, title: "Open Clipboard", iconName: "doc.on.clipboard", isPrimary: true),
                ActionItem(id: "openSequential", kind: .custom("sequentialPasteboard"), title: "Sequential Pasteboard", iconName: "list.number")
            ],
            preview: .metadata(
                title: "Clipboard History",
                subtitle: "Oribar Clipboard & Sequential Pasteboard",
                iconPath: nil,
                rows: [
                    MetadataRow(label: "Stored Items", value: "\(clipboardStore.items.count)"),
                    MetadataRow(label: "Sequential Queue", value: "\(sequentialQueue.remainingCount) remaining"),
                    MetadataRow(label: "Shortcut", value: "⇧⌘C")
                ]
            )
        )
    }

    private func makeSnippetsLauncherItem(score: Double, matchRanges: [MatchRange]) -> SearchItem {
        SearchItem(
            id: Self.snippetsLauncherItemID,
            title: "Snippets",
            subtitle: "\(snippetStore.snippets.count) snippets · ⌥N",
            category: .snippet,
            iconName: "text.badge.plus",
            keywords: ["snippet", "snippets", "片段"],
            supportsSecondaryMode: true,
            score: score,
            matchRanges: matchRanges,
            actions: [
                ActionItem(id: "openSnippets", kind: .open, title: "Browse Snippets", iconName: "text.badge.plus", isPrimary: true)
            ],
            preview: .metadata(
                title: "Snippets",
                subtitle: "Dynamic templates & executable scripts",
                iconPath: nil,
                rows: [
                    MetadataRow(label: "Snippets", value: "\(snippetStore.snippets.count)"),
                    MetadataRow(label: "Groups", value: "\(snippetStore.groups.count)"),
                    MetadataRow(label: "Shortcut", value: "⌥N")
                ]
            )
        )
    }

    private func makeSearchItem(from match: ClipboardSearchMatch) -> SearchItem {
        let item = match.item
        let preview: PreviewContent = {
            switch item.kind {
            case .image:
                let dims = (item.imagePixelWidth != nil && item.imagePixelHeight != nil)
                    ? "\(item.imagePixelWidth!)×\(item.imagePixelHeight!)"
                    : nil
                return .image(path: item.imageRelativePath ?? "", dimensions: dims)
            case .text, .link, .color:
                return .text(title: item.sourceAppName ?? item.kind.displayName, body: item.plainText, language: nil)
            case .file:
                let nodes = item.fileURLs.map { path in
                    PreviewTreeNode(name: URL(fileURLWithPath: path).lastPathComponent, isDirectory: false)
                }
                return .folderTree(path: item.fileURLs.first ?? "", nodes: nodes)
            }
        }()

        let actions: [ActionItem] = {
            if item.kind == .image {
                return [
                    ActionItem(id: "copyClip", kind: .copy, title: "Copy Image", iconName: "photo", isPrimary: true),
                    ActionItem(id: "pasteFormatted", kind: .custom("pasteFormatted"), title: "Paste Formatted", iconName: "doc.richtext"),
                    ActionItem(id: "togglePin", kind: .custom("togglePin"), title: item.isPinned ? "Unpin" : "Pin", iconName: item.isPinned ? "pin.slash" : "pin"),
                    ActionItem(id: "deleteClip", kind: .moveToTrash, title: "Delete", iconName: "trash")
                ]
            }
            return [
                ActionItem(id: "pastePlainText", kind: .custom("pastePlainText"), title: "Paste Plain Text", iconName: "doc.plaintext", isPrimary: true),
                ActionItem(id: "pasteFormatted", kind: .custom("pasteFormatted"), title: "Paste Formatted", iconName: "doc.richtext"),
                ActionItem(id: "copyClip", kind: .copy, title: "Copy", iconName: "doc.on.doc"),
                ActionItem(id: "togglePin", kind: .custom("togglePin"), title: item.isPinned ? "Unpin" : "Pin", iconName: item.isPinned ? "pin.slash" : "pin"),
                ActionItem(id: "deleteClip", kind: .moveToTrash, title: "Delete", iconName: "trash")
            ]
        }()

        return SearchItem(
            id: "clipboard.\(item.id)",
            title: item.singleLineSummary.isEmpty ? item.kind.displayName : item.singleLineSummary,
            subtitle: "\(item.sourceAppName ?? item.kind.displayName) · \(item.metricsSummary)",
            category: .clipboard,
            iconName: item.kind.systemImageName,
            filePath: item.fileURLs.first,
            urlString: item.webURL,
            bundleIdentifier: item.sourceBundleID,
            score: match.score,
            matchRanges: match.matchRanges,
            actions: actions,
            preview: preview,
            metadata: [
                "clipboardItemID": item.id,
                "kind": item.kind.rawValue,
                "pinned": item.isPinned ? "true" : "false"
            ]
        )
    }

    private func makeSearchItem(from match: SnippetSearchMatch) -> SearchItem {
        let snippet = match.snippet
        let subtitleParts = [snippet.category.displayName, snippet.triggerKeyword].compactMap { $0 }.filter { !$0.isEmpty }
        return SearchItem(
            id: "snippet.\(snippet.id)",
            title: snippet.title,
            subtitle: subtitleParts.joined(separator: " · "),
            category: .snippet,
            iconName: "curlybraces",
            keywords: snippet.triggerKeyword.map { [$0] } ?? [],
            score: match.score,
            matchRanges: match.matchRanges,
            actions: [
                ActionItem(id: "executeSnippet", kind: .execute, title: "Expand & Paste", iconName: "play.fill", isPrimary: true),
                ActionItem(id: "copySnippet", kind: .copy, title: "Copy Output", iconName: "doc.on.doc")
            ],
            preview: .text(title: snippet.title, body: snippet.content, language: snippet.codeLanguage),
            metadata: [
                "snippetID": snippet.id,
                "category": snippet.category.rawValue
            ]
        )
    }

    private func matchLauncherTrigger(query: String, keywords: [String]) -> (score: Double, ranges: [MatchRange])? {
        for kw in keywords {
            if let m = pinyinEngine.match(query: query, in: kw) {
                return (m.score + 100.0, m.matchRanges)
            }
        }
        return nil
    }
}
