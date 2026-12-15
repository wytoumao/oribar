import Combine
import Foundation
import OribarCore

public enum SnippetImportConflictPolicy: String, Sendable {
    case overwrite
    case skipExisting
    case duplicateWithNewID
}

public struct SnippetSearchMatch: Identifiable, Hashable, Sendable {
    public var id: String { snippet.id }
    public let snippet: SnippetItem
    public let score: Double
    public let matchRanges: [MatchRange]

    public init(snippet: SnippetItem, score: Double, matchRanges: [MatchRange] = []) {
        self.snippet = snippet
        self.score = score
        self.matchRanges = matchRanges
    }
}

/// Persistent SQLite store for Snippet groups/folders and Snippet items, supporting full CRUD,
/// keyword triggers (auto-expand & quick-select), Pinyin + fuzzy search, dynamic evaluation,
/// and `.orisnp` JSON import/export.
public final class SnippetStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private let sqlite: SQLiteStore
    private let templateEngine: SnippetTemplateEngine
    private let pasteboardClient: PasteboardClient
    private let pasteEventDispatcher: PasteEventDispatching
    private weak var clipboardStore: ClipboardStore?
    private let pinyinEngine: PinyinEngine
    private let lock = NSRecursiveLock()

    private var _groups: [SnippetGroup] = []
    private var _snippets: [SnippetItem] = []

    public var groups: [SnippetGroup] {
        lock.withLock { _groups }
    }

    public var snippets: [SnippetItem] {
        lock.withLock { _snippets }
    }

    public init(
        sqlite: SQLiteStore,
        templateEngine: SnippetTemplateEngine = SnippetTemplateEngine(),
        pasteboardClient: PasteboardClient = SystemPasteboardClient(),
        pasteEventDispatcher: PasteEventDispatching = SystemPasteEventDispatcher(),
        clipboardStore: ClipboardStore? = nil,
        pinyinEngine: PinyinEngine = .shared
    ) throws {
        self.sqlite = sqlite
        self.templateEngine = templateEngine
        self.pasteboardClient = pasteboardClient
        self.pasteEventDispatcher = pasteEventDispatcher
        self.clipboardStore = clipboardStore
        self.pinyinEngine = pinyinEngine

        try createSchema()
        try reloadFromDatabase()
    }

    private func createSchema() throws {
        try sqlite.execute("""
            CREATE TABLE IF NOT EXISTS snippet_groups (
                id TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                color_hex TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0,
                is_built_in INTEGER NOT NULL DEFAULT 0
            );
            """)
        try sqlite.execute("""
            CREATE TABLE IF NOT EXISTS snippets (
                id TEXT NOT NULL PRIMARY KEY,
                title TEXT NOT NULL,
                content TEXT NOT NULL,
                category TEXT NOT NULL,
                code_language TEXT,
                script_language TEXT,
                output_mode TEXT NOT NULL,
                group_id TEXT,
                trigger_keyword TEXT,
                sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                usage_count INTEGER NOT NULL DEFAULT 0,
                is_enabled INTEGER NOT NULL DEFAULT 1
            );
            """)
        let cols = try sqlite.query("PRAGMA table_info(snippets);")
        if !cols.contains(where: { $0.text("name") == "is_enabled" }) {
            try sqlite.execute("ALTER TABLE snippets ADD COLUMN is_enabled INTEGER NOT NULL DEFAULT 1;")
        }
        try sqlite.execute("CREATE INDEX IF NOT EXISTS idx_snippets_group ON snippets(group_id, sort_order);")
        try sqlite.execute("CREATE INDEX IF NOT EXISTS idx_snippets_trigger ON snippets(trigger_keyword);")
    }

    public func reloadFromDatabase() throws {
        try lock.withLock {
            let groupRows = try sqlite.query("""
                SELECT id, name, color_hex, sort_order, is_built_in
                FROM snippet_groups
                ORDER BY sort_order ASC, name ASC;
                """)
            _groups = groupRows.compactMap { row in
                guard let id = row.text("id"), let name = row.text("name") else { return nil }
                return SnippetGroup(
                    id: id,
                    name: name,
                    colorHex: row.text("color_hex") ?? "#0088FE",
                    sortOrder: Int(row.int("sort_order") ?? 0),
                    isBuiltIn: (row.int("is_built_in") ?? 0) != 0
                )
            }

            let snippetRows = try sqlite.query("""
                SELECT id, title, content, category, code_language, script_language,
                       output_mode, group_id, trigger_keyword, sort_order,
                       created_at, updated_at, usage_count, is_enabled
                FROM snippets
                ORDER BY sort_order ASC, updated_at DESC;
                """)
            _snippets = snippetRows.compactMap { decodeSnippet(from: $0) }
        }
        notifyObservers()
    }

    // MARK: - Groups CRUD

    @discardableResult
    public func createGroup(
        id: String = UUID().uuidString,
        name: String,
        colorHex: String = "#0088FE",
        isBuiltIn: Bool = false
    ) throws -> SnippetGroup {
        let group: SnippetGroup = try lock.withLock {
            let nextOrder = (_groups.map(\.sortOrder).max() ?? -1) + 1
            let g = SnippetGroup(id: id, name: name, colorHex: colorHex, sortOrder: nextOrder, isBuiltIn: isBuiltIn)
            try sqlite.execute(
                "INSERT INTO snippet_groups (id, name, color_hex, sort_order, is_built_in) VALUES (?, ?, ?, ?, ?);",
                parameters: [.text(g.id), .text(g.name), .text(g.colorHex), .int(Int64(g.sortOrder)), .int(g.isBuiltIn ? 1 : 0)]
            )
            _groups.append(g)
            return g
        }
        notifyObservers()
        return group
    }

    @discardableResult
    public func updateGroup(id: String, name: String? = nil, colorHex: String? = nil) throws -> SnippetGroup {
        let updated: SnippetGroup = try lock.withLock {
            guard let idx = _groups.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.snippetNotFound(id)
            }
            if let name { _groups[idx].name = name }
            if let colorHex { _groups[idx].colorHex = colorHex }
            let g = _groups[idx]
            try sqlite.execute(
                "UPDATE snippet_groups SET name = ?, color_hex = ? WHERE id = ?;",
                parameters: [.text(g.name), .text(g.colorHex), .text(g.id)]
            )
            return g
        }
        notifyObservers()
        return updated
    }

    public func deleteGroup(id: String, moveSnippetsToGroupID: String? = nil) throws {
        try lock.withLock {
            try sqlite.inTransaction {
                try sqlite.execute(
                    "UPDATE snippets SET group_id = ? WHERE group_id = ?;",
                    parameters: [moveSnippetsToGroupID.map(SQLiteValue.text) ?? .null, .text(id)]
                )
                try sqlite.execute("DELETE FROM snippet_groups WHERE id = ?;", parameters: [.text(id)])
            }
            for i in _snippets.indices where _snippets[i].groupID == id {
                _snippets[i].groupID = moveSnippetsToGroupID
            }
            _groups.removeAll { $0.id == id }
        }
        notifyObservers()
    }

    public func reorderGroups(orderedIDs: [String]) throws {
        try lock.withLock {
            let byID = Dictionary(uniqueKeysWithValues: _groups.map { ($0.id, $0) })
            var reordered: [SnippetGroup] = []
            var seen = Set<String>()
            for id in orderedIDs {
                if var g = byID[id] {
                    g.sortOrder = reordered.count
                    reordered.append(g)
                    seen.insert(id)
                }
            }
            for var g in _groups where !seen.contains(g.id) {
                g.sortOrder = reordered.count
                reordered.append(g)
            }
            try sqlite.inTransaction {
                for g in reordered {
                    try sqlite.execute(
                        "UPDATE snippet_groups SET sort_order = ? WHERE id = ?;",
                        parameters: [.int(Int64(g.sortOrder)), .text(g.id)]
                    )
                }
            }
            _groups = reordered
        }
        notifyObservers()
    }

    // MARK: - Snippets CRUD

    @discardableResult
    public func createSnippet(_ snippet: SnippetItem) throws -> SnippetItem {
        let trimmedTitle = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedContent = snippet.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty || !trimmedContent.isEmpty else {
            throw ClipboardError.emptySnippet
        }
        let saved: SnippetItem = try lock.withLock {
            var item = snippet
            if item.sortOrder == 0 && !_snippets.isEmpty {
                item.sortOrder = (_snippets.map(\.sortOrder).max() ?? 0) + 1
            }
            try insertSnippetLocked(item)
            _snippets.append(item)
            sortSnippetsLocked()
            return item
        }
        notifyObservers()
        return saved
    }

    @discardableResult
    public func createSnippet(
        title: String,
        content: String,
        category: SnippetCategory = .text,
        codeLanguage: String? = nil,
        scriptLanguage: SnippetScriptLanguage? = nil,
        outputMode: SnippetOutputMode = .paste,
        groupID: String? = nil,
        triggerKeyword: String? = nil
    ) throws -> SnippetItem {
        let item = SnippetItem(
            title: title,
            content: content,
            category: category,
            codeLanguage: codeLanguage,
            scriptLanguage: scriptLanguage,
            outputMode: outputMode,
            groupID: groupID,
            triggerKeyword: triggerKeyword
        )
        return try createSnippet(item)
    }

    public func snippet(withID id: String) -> SnippetItem? {
        lock.withLock { _snippets.first(where: { $0.id == id }) }
    }

    public func snippets(inGroup groupID: String? = nil, category: SnippetCategory? = nil) -> [SnippetItem] {
        lock.withLock {
            _snippets.filter { item in
                if let groupID, !groupID.isEmpty, groupID != "all" {
                    guard item.groupID == groupID else { return false }
                }
                if let category {
                    guard item.category == category else { return false }
                }
                return true
            }
        }
    }

    @discardableResult
    public func updateSnippet(_ updatedItem: SnippetItem) throws -> SnippetItem {
        let trimmedTitle = updatedItem.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedContent = updatedItem.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty || !trimmedContent.isEmpty else {
            throw ClipboardError.emptySnippet
        }
        let saved: SnippetItem = try lock.withLock {
            guard let idx = _snippets.firstIndex(where: { $0.id == updatedItem.id }) else {
                throw ClipboardError.snippetNotFound(updatedItem.id)
            }
            var copy = updatedItem
            copy.updatedAt = Date()
            try updateSnippetLocked(copy)
            _snippets[idx] = copy
            sortSnippetsLocked()
            return copy
        }
        notifyObservers()
        return saved
    }

    public func deleteSnippet(id: String) throws {
        try lock.withLock {
            guard _snippets.contains(where: { $0.id == id }) else {
                throw ClipboardError.snippetNotFound(id)
            }
            try sqlite.execute("DELETE FROM snippets WHERE id = ?;", parameters: [.text(id)])
            _snippets.removeAll { $0.id == id }
        }
        notifyObservers()
    }

    public func reorderSnippets(orderedIDs: [String]) throws {
        try lock.withLock {
            let byID = Dictionary(uniqueKeysWithValues: _snippets.map { ($0.id, $0) })
            var reordered: [SnippetItem] = []
            var seen = Set<String>()
            for id in orderedIDs {
                if var item = byID[id] {
                    item.sortOrder = reordered.count
                    reordered.append(item)
                    seen.insert(id)
                }
            }
            for var item in _snippets where !seen.contains(item.id) {
                item.sortOrder = reordered.count
                reordered.append(item)
            }
            try sqlite.inTransaction {
                for item in reordered {
                    try sqlite.execute(
                        "UPDATE snippets SET sort_order = ? WHERE id = ?;",
                        parameters: [.int(Int64(item.sortOrder)), .text(item.id)]
                    )
                }
            }
            _snippets = reordered
        }
        notifyObservers()
    }

    // MARK: - Search, Quick-Select (`⌘1..9`) & Trigger Keyword Matching

    public func quickSelectSnippet(atOneBasedIndex index: Int, inGroup groupID: String? = nil) -> SnippetItem? {
        guard index >= 1 else { return nil }
        let list = snippets(inGroup: groupID)
        let zeroIdx = index - 1
        guard zeroIdx < list.count else { return nil }
        return list[zeroIdx]
    }

    public func search(query rawQuery: String, groupID: String? = nil, category: SnippetCategory? = nil) -> [SnippetSearchMatch] {
        let pool = snippets(inGroup: groupID, category: category)
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return pool.map { SnippetSearchMatch(snippet: $0, score: 100.0 + Double($0.usageCount)) }
        }

        var results: [SnippetSearchMatch] = []
        for item in pool {
            if let kw = item.triggerKeyword, !kw.isEmpty {
                if kw.caseInsensitiveCompare(trimmed) == .orderedSame {
                    results.append(SnippetSearchMatch(snippet: item, score: 1200.0))
                    continue
                }
                if kw.lowercased().hasPrefix(trimmed.lowercased()) {
                    results.append(SnippetSearchMatch(snippet: item, score: 950.0))
                    continue
                }
            }
            if let titleMatch = pinyinEngine.match(query: trimmed, in: item.title) {
                results.append(SnippetSearchMatch(snippet: item, score: titleMatch.score, matchRanges: titleMatch.matchRanges))
                continue
            }
            if let contentMatch = pinyinEngine.match(query: trimmed, in: item.content) {
                results.append(SnippetSearchMatch(snippet: item, score: contentMatch.score * 0.75))
                continue
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.snippet.usageCount != rhs.snippet.usageCount { return lhs.snippet.usageCount > rhs.snippet.usageCount }
            return lhs.snippet.sortOrder < rhs.snippet.sortOrder
        }
    }

    /// Detects if the trailing end of `inputBuffer` matches any snippet's `triggerKeyword` (e.g. `;myph`).
    public func matchTrigger(in inputBuffer: String) -> SnippetTriggerMatch? {
        guard !inputBuffer.isEmpty else { return nil }
        let candidates = lock.withLock {
            _snippets.compactMap { item -> (SnippetItem, String)? in
                guard item.isEnabled,
                      let kw = item.triggerKeyword?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !kw.isEmpty else {
                    return nil
                }
                return (item, kw)
            }
        }
        // Prefer longest matching trigger keyword if one is a suffix of another
        let sorted = candidates.sorted { $0.1.count > $1.1.count }
        for (item, keyword) in sorted {
            if inputBuffer.hasSuffix(keyword) {
                return SnippetTriggerMatch(
                    snippet: item,
                    matchedKeyword: keyword,
                    replacementUTF16Length: keyword.utf16.count
                )
            }
        }
        return nil
    }

    /// Expands a trailing trigger keyword inside `inputBuffer` and returns the updated string + cursor offset.
    public func expandTrigger(
        in inputBuffer: String,
        context: SnippetEvaluationContext? = nil
    ) async throws -> (match: SnippetTriggerMatch, expandedBuffer: String, result: SnippetEvaluationResult)? {
        guard let triggerMatch = matchTrigger(in: inputBuffer) else { return nil }
        let evalContext = resolveContext(context)
        let evalResult = try await templateEngine.evaluate(snippet: triggerMatch.snippet, context: evalContext)
        try incrementUsageCount(id: triggerMatch.snippet.id)

        let prefixEnd = inputBuffer.index(inputBuffer.endIndex, offsetBy: -triggerMatch.matchedKeyword.count)
        let prefix = String(inputBuffer[..<prefixEnd])
        let fullExpanded = prefix + evalResult.renderedText

        let adjustedCharCursor = evalResult.cursorOffset.map { prefix.count + $0 }
        let adjustedUTF16Cursor = evalResult.cursorUTF16Offset.map { prefix.utf16.count + $0 }

        let finalResult = SnippetEvaluationResult(
            renderedText: evalResult.renderedText,
            cursorOffset: adjustedCharCursor,
            cursorUTF16Offset: adjustedUTF16Cursor,
            interactiveFields: evalResult.interactiveFields,
            outputMode: evalResult.outputMode,
            scriptExitCode: evalResult.scriptExitCode,
            scriptError: evalResult.scriptError
        )
        return (triggerMatch, fullExpanded, finalResult)
    }

    // MARK: - Evaluation & Execution

    public func evaluate(
        snippetID: String,
        context: SnippetEvaluationContext? = nil
    ) async throws -> SnippetEvaluationResult {
        guard let snippet = snippet(withID: snippetID) else {
            throw ClipboardError.snippetNotFound(snippetID)
        }
        guard snippet.isEnabled else {
            throw ClipboardError.snippetDisabled(snippet.title)
        }
        let evalContext = resolveContext(context)
        let result = try await templateEngine.evaluate(snippet: snippet, context: evalContext)
        try incrementUsageCount(id: snippetID)
        return result
    }

    /// Evaluates a snippet and applies its `SnippetOutputMode` (`.paste`, `.copy`, `.silent`, `.topNotification`).
    @discardableResult
    public func execute(
        snippetID: String,
        context: SnippetEvaluationContext? = nil,
        triggerSystemPaste: Bool = false
    ) async throws -> SnippetEvaluationResult {
        let result = try await evaluate(snippetID: snippetID, context: context)
        switch result.outputMode {
        case .paste:
            let changeCount = pasteboardClient.writePlainText(result.renderedText)
            clipboardStore?.suppressChangeCount(changeCount)
            if triggerSystemPaste {
                _ = pasteEventDispatcher.sendPasteShortcut()
            }
        case .copy:
            let changeCount = pasteboardClient.writePlainText(result.renderedText)
            clipboardStore?.suppressChangeCount(changeCount)
        case .silent, .topNotification:
            break
        }
        return result
    }

    // MARK: - JSON / `.orisnp` Import & Export

    public func exportArchiveData(
        snippetIDs: [String]? = nil,
        groupIDs: [String]? = nil
    ) throws -> Data {
        let (exportGroups, exportSnippets): ([SnippetGroup], [SnippetItem]) = lock.withLock {
            let selectedSnippets: [SnippetItem]
            if let snippetIDs {
                let idSet = Set(snippetIDs)
                selectedSnippets = _snippets.filter { idSet.contains($0.id) }
            } else {
                selectedSnippets = _snippets
            }

            let referencedGroupIDs = Set(selectedSnippets.compactMap(\.groupID))
            let selectedGroups: [SnippetGroup]
            if let groupIDs {
                let gSet = Set(groupIDs)
                selectedGroups = _groups.filter { gSet.contains($0.id) }
            } else if snippetIDs != nil {
                selectedGroups = _groups.filter { referencedGroupIDs.contains($0.id) }
            } else {
                selectedGroups = _groups
            }
            return (selectedGroups, selectedSnippets)
        }

        let archive = SnippetArchive(groups: exportGroups, snippets: exportSnippets)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    public func exportToFile(
        _ fileURL: URL,
        snippetIDs: [String]? = nil,
        groupIDs: [String]? = nil
    ) throws {
        let data = try exportArchiveData(snippetIDs: snippetIDs, groupIDs: groupIDs)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }

    public func inspectArchiveData(_ data: Data) throws -> (groups: Int, snippets: Int, scriptCount: Int) {
        let archive = try decodeArchive(data)
        let scriptCount = archive.snippets.filter { $0.category == .script }.count
        return (archive.groups.count, archive.snippets.count, scriptCount)
    }

    public func inspectArchiveFile(_ fileURL: URL) throws -> (groups: Int, snippets: Int, scriptCount: Int) {
        let data = try Data(contentsOf: fileURL)
        return try inspectArchiveData(data)
    }

    private func decodeArchive(_ data: Data) throws -> SnippetArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(SnippetArchive.self, from: data)
        } catch {
            let fallbackDecoder = JSONDecoder()
            if let directItems = try? fallbackDecoder.decode([SnippetItem].self, from: data) {
                return SnippetArchive(groups: [], snippets: directItems)
            }
            throw ClipboardError.invalidSnippetArchive(error.localizedDescription)
        }
    }

    @discardableResult
    public func importArchiveData(
        _ data: Data,
        conflictPolicy: SnippetImportConflictPolicy = .duplicateWithNewID,
        disableImportedScripts: Bool = true
    ) throws -> (importedGroups: Int, importedSnippets: Int) {
        let archive = try decodeArchive(data)

        var groupCount = 0
        var snippetCount = 0

        try lock.withLock {
            var workingGroups = _groups
            var workingSnippets = _snippets
            var groupIDRemap: [String: String] = [:]

            try sqlite.inTransaction {
                for group in archive.groups {
                    if let existingIdx = workingGroups.firstIndex(where: { $0.id == group.id }) {
                        switch conflictPolicy {
                        case .overwrite:
                            try sqlite.execute(
                                "UPDATE snippet_groups SET name = ?, color_hex = ?, sort_order = ?, is_built_in = ? WHERE id = ?;",
                                parameters: [
                                    .text(group.name), .text(group.colorHex),
                                    .int(Int64(group.sortOrder)), .int(group.isBuiltIn ? 1 : 0), .text(group.id)
                                ]
                            )
                            workingGroups[existingIdx] = group
                            groupCount += 1
                        case .skipExisting:
                            continue
                        case .duplicateWithNewID:
                            let newID = UUID().uuidString
                            groupIDRemap[group.id] = newID
                            let cloned = SnippetGroup(
                                id: newID,
                                name: group.name,
                                colorHex: group.colorHex,
                                sortOrder: (workingGroups.map(\.sortOrder).max() ?? -1) + 1,
                                isBuiltIn: false
                            )
                            try sqlite.execute(
                                "INSERT INTO snippet_groups (id, name, color_hex, sort_order, is_built_in) VALUES (?, ?, ?, ?, ?);",
                                parameters: [.text(cloned.id), .text(cloned.name), .text(cloned.colorHex), .int(Int64(cloned.sortOrder)), .int(0)]
                            )
                            workingGroups.append(cloned)
                            groupCount += 1
                        }
                    } else {
                        try sqlite.execute(
                            "INSERT INTO snippet_groups (id, name, color_hex, sort_order, is_built_in) VALUES (?, ?, ?, ?, ?);",
                            parameters: [.text(group.id), .text(group.name), .text(group.colorHex), .int(Int64(group.sortOrder)), .int(group.isBuiltIn ? 1 : 0)]
                        )
                        workingGroups.append(group)
                        groupCount += 1
                    }
                }

                for var snippet in archive.snippets {
                    if let gid = snippet.groupID, let mapped = groupIDRemap[gid] {
                        snippet.groupID = mapped
                    }
                    if disableImportedScripts && snippet.category == .script {
                        snippet.isEnabled = false
                    }
                    if let existingIdx = workingSnippets.firstIndex(where: { $0.id == snippet.id }) {
                        switch conflictPolicy {
                        case .overwrite:
                            try updateSnippetLocked(snippet)
                            workingSnippets[existingIdx] = snippet
                            snippetCount += 1
                        case .skipExisting:
                            continue
                        case .duplicateWithNewID:
                            let cloned = SnippetItem(
                                id: UUID().uuidString,
                                title: snippet.title,
                                content: snippet.content,
                                category: snippet.category,
                                codeLanguage: snippet.codeLanguage,
                                scriptLanguage: snippet.scriptLanguage,
                                outputMode: snippet.outputMode,
                                groupID: snippet.groupID,
                                triggerKeyword: snippet.triggerKeyword,
                                sortOrder: (workingSnippets.map(\.sortOrder).max() ?? -1) + 1,
                                createdAt: snippet.createdAt,
                                updatedAt: Date(),
                                usageCount: 0,
                                isEnabled: snippet.isEnabled
                            )
                            try insertSnippetLocked(cloned)
                            workingSnippets.append(cloned)
                            snippetCount += 1
                        }
                    } else {
                        try insertSnippetLocked(snippet)
                        workingSnippets.append(snippet)
                        snippetCount += 1
                    }
                }
            }

            // Assign into live in-memory collections ONLY after transaction commit succeeds.
            _groups = workingGroups.sorted { $0.sortOrder < $1.sortOrder }
            _snippets = workingSnippets
            sortSnippetsLocked()
        }

        notifyObservers()
        return (groupCount, snippetCount)
    }

    @discardableResult
    public func importFromFile(
        _ fileURL: URL,
        conflictPolicy: SnippetImportConflictPolicy = .duplicateWithNewID,
        disableImportedScripts: Bool = true
    ) throws -> (importedGroups: Int, importedSnippets: Int) {
        let data = try Data(contentsOf: fileURL)
        return try importArchiveData(
            data,
            conflictPolicy: conflictPolicy,
            disableImportedScripts: disableImportedScripts
        )
    }

    // MARK: - Private SQLite Helpers

    private func resolveContext(_ provided: SnippetEvaluationContext?) -> SnippetEvaluationContext {
        if let provided { return provided }
        let currentClip = pasteboardClient.readPayload()?.plainText
            ?? clipboardStore?.items.first?.plainText
            ?? ""
        return SnippetEvaluationContext(clipboardText: currentClip)
    }

    private func incrementUsageCount(id: String) throws {
        try lock.withLock {
            guard let idx = _snippets.firstIndex(where: { $0.id == id }) else { return }
            _snippets[idx].usageCount += 1
            let newCount = _snippets[idx].usageCount
            try sqlite.execute(
                "UPDATE snippets SET usage_count = ? WHERE id = ?;",
                parameters: [.int(Int64(newCount)), .text(id)]
            )
        }
        notifyObservers()
    }

    private func insertSnippetLocked(_ item: SnippetItem) throws {
        try sqlite.execute("""
            INSERT INTO snippets (
                id, title, content, category, code_language, script_language,
                output_mode, group_id, trigger_keyword, sort_order,
                created_at, updated_at, usage_count, is_enabled
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, parameters: [
                .text(item.id),
                .text(item.title),
                .text(item.content),
                .text(item.category.rawValue),
                item.codeLanguage.map(SQLiteValue.text) ?? .null,
                item.scriptLanguage.map { .text($0.rawValue) } ?? .null,
                .text(item.outputMode.rawValue),
                item.groupID.map(SQLiteValue.text) ?? .null,
                item.triggerKeyword.map(SQLiteValue.text) ?? .null,
                .int(Int64(item.sortOrder)),
                .double(item.createdAt.timeIntervalSince1970),
                .double(item.updatedAt.timeIntervalSince1970),
                .int(Int64(item.usageCount)),
                .int(item.isEnabled ? 1 : 0)
            ])
    }

    private func updateSnippetLocked(_ item: SnippetItem) throws {
        try sqlite.execute("""
            UPDATE snippets
            SET title = ?, content = ?, category = ?, code_language = ?, script_language = ?,
                output_mode = ?, group_id = ?, trigger_keyword = ?, sort_order = ?,
                updated_at = ?, usage_count = ?, is_enabled = ?
            WHERE id = ?;
            """, parameters: [
                .text(item.title),
                .text(item.content),
                .text(item.category.rawValue),
                item.codeLanguage.map(SQLiteValue.text) ?? .null,
                item.scriptLanguage.map { .text($0.rawValue) } ?? .null,
                .text(item.outputMode.rawValue),
                item.groupID.map(SQLiteValue.text) ?? .null,
                item.triggerKeyword.map(SQLiteValue.text) ?? .null,
                .int(Int64(item.sortOrder)),
                .double(item.updatedAt.timeIntervalSince1970),
                .int(Int64(item.usageCount)),
                .int(item.isEnabled ? 1 : 0),
                .text(item.id)
            ])
    }

    private func decodeSnippet(from row: SQLiteRow) -> SnippetItem? {
        guard let id = row.text("id"),
              let title = row.text("title"),
              let content = row.text("content"),
              let catRaw = row.text("category"),
              let category = SnippetCategory(rawValue: catRaw),
              let outRaw = row.text("output_mode"),
              let outputMode = SnippetOutputMode(rawValue: outRaw) else {
            return nil
        }

        let scriptLang = row.text("script_language").flatMap(SnippetScriptLanguage.init(rawValue:))
        return SnippetItem(
            id: id,
            title: title,
            content: content,
            category: category,
            codeLanguage: row.text("code_language"),
            scriptLanguage: scriptLang,
            outputMode: outputMode,
            groupID: row.text("group_id"),
            triggerKeyword: row.text("trigger_keyword"),
            sortOrder: Int(row.int("sort_order") ?? 0),
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0),
            usageCount: Int(row.int("usage_count") ?? 0),
            isEnabled: (row.int("is_enabled") ?? 1) != 0
        )
    }

    private func sortSnippetsLocked() {
        _snippets.sort { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func notifyObservers() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
