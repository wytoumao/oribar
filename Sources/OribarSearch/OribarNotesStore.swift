import Foundation
import OribarCore

/// Lightweight quick-note entry persisted in SQLite (`Oribar Notes`, `Option+F`).
public struct OribarNote: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var markdownBody: String
    public var tags: [String]
    public var isPinned: Bool
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        markdownBody: String,
        tags: [String] = [],
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.markdownBody = markdownBody
        self.tags = tags
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var renderedMarkdownDocument: String {
        let heading = title.isEmpty ? "Untitled Note" : title
        return "# \(heading)\n\n\(markdownBody)"
    }
}

/// SQLite-backed store for Oribar Notes (`notes` table in `oribar.sqlite3`).
public final class OribarNotesStore: @unchecked Sendable {
    private let store: SQLiteStore
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(store: SQLiteStore) throws {
        self.store = store
        try store.execute("""
            CREATE TABLE IF NOT EXISTS notes (
                id TEXT NOT NULL PRIMARY KEY,
                title TEXT NOT NULL,
                markdown_body TEXT NOT NULL,
                tags_json TEXT NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """)
        try store.execute("CREATE INDEX IF NOT EXISTS idx_notes_updated ON notes(is_pinned DESC, updated_at DESC);")
    }

    @discardableResult
    public func createNote(
        id: String = UUID().uuidString,
        title: String,
        markdownBody: String,
        tags: [String] = [],
        isPinned: Bool = false,
        at date: Date = Date()
    ) throws -> OribarNote {
        let note = OribarNote(
            id: id,
            title: title,
            markdownBody: markdownBody,
            tags: tags,
            isPinned: isPinned,
            createdAt: date,
            updatedAt: date
        )
        lock.lock()
        defer { lock.unlock() }
        let tagsJSON = (try? String(data: encoder.encode(tags), encoding: .utf8)) ?? "[]"
        try store.execute("""
            INSERT INTO notes (id, title, markdown_body, tags_json, is_pinned, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                markdown_body = excluded.markdown_body,
                tags_json = excluded.tags_json,
                is_pinned = excluded.is_pinned,
                updated_at = excluded.updated_at;
            """, parameters: [
                .text(note.id),
                .text(note.title),
                .text(note.markdownBody),
                .text(tagsJSON),
                .int(note.isPinned ? 1 : 0),
                .double(note.createdAt.timeIntervalSince1970),
                .double(note.updatedAt.timeIntervalSince1970)
            ])
        return note
    }

    @discardableResult
    public func updateNote(
        id: String,
        title: String? = nil,
        markdownBody: String? = nil,
        tags: [String]? = nil,
        isPinned: Bool? = nil,
        at date: Date = Date()
    ) throws -> OribarNote? {
        guard var existing = try note(id: id) else { return nil }
        if let title { existing.title = title }
        if let markdownBody { existing.markdownBody = markdownBody }
        if let tags { existing.tags = tags }
        if let isPinned { existing.isPinned = isPinned }
        existing.updatedAt = date

        lock.lock()
        defer { lock.unlock() }
        let tagsJSON = (try? String(data: encoder.encode(existing.tags), encoding: .utf8)) ?? "[]"
        try store.execute("""
            UPDATE notes
            SET title = ?, markdown_body = ?, tags_json = ?, is_pinned = ?, updated_at = ?
            WHERE id = ?;
            """, parameters: [
                .text(existing.title),
                .text(existing.markdownBody),
                .text(tagsJSON),
                .int(existing.isPinned ? 1 : 0),
                .double(existing.updatedAt.timeIntervalSince1970),
                .text(existing.id)
            ])
        return existing
    }

    @discardableResult
    public func togglePin(id: String) throws -> OribarNote? {
        guard let existing = try note(id: id) else { return nil }
        return try updateNote(id: id, isPinned: !existing.isPinned)
    }

    public func deleteNote(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try store.execute("DELETE FROM notes WHERE id = ?;", parameters: [.text(id)])
    }

    public func note(id: String) throws -> OribarNote? {
        lock.lock()
        defer { lock.unlock() }
        let rows = try store.query(
            "SELECT id, title, markdown_body, tags_json, is_pinned, created_at, updated_at FROM notes WHERE id = ? LIMIT 1;",
            parameters: [.text(id)]
        )
        return rows.first.flatMap(decodeRow)
    }

    public func allNotes(limit: Int = 500) throws -> [OribarNote] {
        lock.lock()
        defer { lock.unlock() }
        let rows = try store.query(
            "SELECT id, title, markdown_body, tags_json, is_pinned, created_at, updated_at FROM notes ORDER BY is_pinned DESC, updated_at DESC LIMIT ?;",
            parameters: [.int(Int64(limit))]
        )
        return rows.compactMap(decodeRow)
    }

    public func searchNotes(query: String, limit: Int = 50) throws -> [OribarNote] {
        let notes = try allNotes(limit: 500)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(notes.prefix(limit))
        }
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: trimmed))
        var scored: [(OribarNote, Double)] = []
        for note in notes {
            if let eval = SearchQueryMatcher.evaluate(
                spec: spec,
                title: note.title,
                subtitle: note.markdownBody,
                keywords: note.tags,
                fuzzyEnabled: true
            ) {
                scored.append((note, eval.score + (note.isPinned ? 40.0 : 0.0)))
            }
        }
        scored.sort { $0.1 > $1.1 }
        return scored.prefix(limit).map(\.0)
    }

    public func exportMarkdown(id: String, to destinationURL: URL) throws {
        guard let note = try note(id: id) else { return }
        try note.renderedMarkdownDocument.write(to: destinationURL, atomically: true, encoding: .utf8)
    }

    private func decodeRow(_ row: SQLiteRow) -> OribarNote? {
        guard let id = row.text("id"),
              let title = row.text("title"),
              let body = row.text("markdown_body") else {
            return nil
        }
        let tagsJSON = row.text("tags_json") ?? "[]"
        let tags = (try? decoder.decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        let isPinned = (row.int("is_pinned") ?? 0) != 0
        let created = Date(timeIntervalSince1970: row.double("created_at") ?? 0)
        let updated = Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
        return OribarNote(
            id: id,
            title: title,
            markdownBody: body,
            tags: tags,
            isPinned: isPinned,
            createdAt: created,
            updatedAt: updated
        )
    }
}

/// Exposes `OribarNotesStore` inside Oribar launcher search (`bwl`, `notes`, `note`, `Option+F`).
public final class OribarNotesProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.oribarnotes"
    public let displayName = "Oribar Notes"
    public let supportedCategories: [SearchCategory] = [.note]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["bwl", "note", "notes", "biji", "bijiben"]

    public let notesStore: OribarNotesStore

    public init(notesStore: OribarNotesStore) {
        self.notesStore = notesStore
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let isChinese = context.preferredLanguage.lowercased().hasPrefix("zh")

        if query.activeExtensionID == "NOTES" {
            return matchNotes(queryText: trimmed, limit: context.maxResults, isChinese: isChinese)
        }

        if triggerKeywords.contains(lower) {
            var items: [SearchItem] = [
                SearchItem(
                    id: "ext:oribarnotes",
                    title: "Oribar Notes",
                    subtitle: isChinese
                        ? "快速新建或浏览 Markdown 笔记（按 Tab 搜索）"
                        : "Quick-create or browse Markdown notes (Tab to search)",
                    category: .note,
                    iconName: "note.text.badge.plus",
                    keywords: triggerKeywords,
                    supportsSecondaryMode: true,
                    score: 950.0,
                    actions: [
                        ActionItem(id: "openNotesPanel", kind: .open, title: "Open Oribar Notes", iconName: "note.text", commandBadge: "O", isPrimary: true),
                        ActionItem(id: "newQuickNote", kind: .newDocument, title: "New Quick Note", iconName: "square.and.pencil", commandBadge: "N")
                    ]
                )
            ]
            items.append(contentsOf: matchNotes(queryText: "", limit: 15, isChinese: isChinese))
            return items
        }

        for kw in triggerKeywords where lower.hasPrefix(kw + " ") {
            let sub = String(trimmed.dropFirst(kw.count + 1))
            return matchNotes(queryText: sub, limit: context.maxResults, isChinese: isChinese)
        }

        guard !trimmed.isEmpty else { return [] }
        return matchNotes(queryText: trimmed, limit: min(20, context.maxResults), isChinese: isChinese)
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        matchNotes(queryText: subQuery, limit: context.maxResults, isChinese: context.preferredLanguage.lowercased().hasPrefix("zh"))
    }

    public func matchNotes(queryText: String, limit: Int = 30, isChinese: Bool = false) -> [SearchItem] {
        guard let notes = try? notesStore.searchNotes(query: queryText, limit: limit) else {
            return []
        }
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))
        return notes.enumerated().map { idx, note in
            let eval = spec.isEmpty
                ? SearchQueryMatcher.MatchEvaluation(score: 500.0 - Double(idx), matchRanges: [])
                : SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: note.title,
                    subtitle: note.markdownBody,
                    keywords: note.tags,
                    fuzzyEnabled: true
                )
            let subtitleSnippet = note.markdownBody
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return SearchItem(
                id: "oribarnote:\(note.id)",
                title: note.title.isEmpty ? (isChinese ? "未命名笔记" : "Untitled Note") : note.title,
                subtitle: subtitleSnippet.isEmpty ? (isChinese ? "Oribar 笔记" : "Oribar Note") : String(subtitleSnippet.prefix(90)),
                category: .note,
                iconName: note.isPinned ? "pin.fill" : "note.text",
                keywords: note.tags,
                score: (eval?.score ?? 400.0) - 20.0 + (note.isPinned ? 25.0 : 0.0),
                matchRanges: eval?.matchRanges ?? [],
                actions: [
                    ActionItem(id: "openNote", kind: .open, title: "Open Note", iconName: "note.text", commandBadge: "O", isPrimary: true),
                    ActionItem(id: "copyNote", kind: .copy, title: "Copy Markdown", iconName: "doc.on.doc", commandBadge: "C"),
                    ActionItem(id: "newNote", kind: .newDocument, title: "New Note", iconName: "square.and.pencil", commandBadge: "N"),
                    ActionItem(id: "deleteNote", kind: .deleteNote, title: "Delete Note", iconName: "trash", commandBadge: "D", requiresConfirmation: true)
                ],
                preview: .markdown(title: note.title, markdown: note.renderedMarkdownDocument),
                metadata: ["noteID": note.id]
            )
        }
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if item.id == "ext:oribarnotes" && action.kind != .newDocument {
            return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .notes)
        }

        let noteID = item.metadata["noteID"]
        switch action.kind {
        case .open:
            return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .notes)
        case .newDocument:
            let created = try notesStore.createNote(title: "Quick Note", markdownBody: "")
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                enteredExtensionMode: .notes,
                bannerMessage: "Created note \(created.title)"
            )
        case .copy:
            if let noteID, let note = try notesStore.note(id: noteID) {
                FileActionExecutor.copyToPasteboard(note.renderedMarkdownDocument)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied Markdown note")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)
        case .deleteNote:
            if let noteID {
                try notesStore.deleteNote(id: noteID)
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Deleted note")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)
        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }
}
