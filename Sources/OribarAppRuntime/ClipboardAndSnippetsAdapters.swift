import AppKit
import Foundation
import OribarClipboard
import OribarCore
import OribarUI

/// Connects `OribarClipboard.ClipboardStore`, `SequentialPasteQueue`, and SQLite `clipboard_groups`
/// to `OribarUI.ClipboardServicing`.
public final class ClipboardAdapter: ClipboardServicing {
    public let clipboardStore: ClipboardStore
    public let sequentialQueue: SequentialPasteQueue
    public let sqliteStore: SQLiteStore
    public let storageDirectory: URL
    public let usageRanker: UsageRanker?
    public var onSequentialQueueChanged: (() -> Void)?
    public var onErrorMessage: ((String) -> Void)?
    @MainActor private var appIconPathCache: [String: String?] = [:]

    public init(
        clipboardStore: ClipboardStore,
        sequentialQueue: SequentialPasteQueue,
        sqliteStore: SQLiteStore,
        storageDirectory: URL,
        usageRanker: UsageRanker? = nil
    ) {
        self.clipboardStore = clipboardStore
        self.sequentialQueue = sequentialQueue
        self.sqliteStore = sqliteStore
        self.storageDirectory = storageDirectory
        self.usageRanker = usageRanker

        try? sqliteStore.execute("""
            CREATE TABLE IF NOT EXISTS clipboard_groups (
                id TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                color_hex TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0
            );
            """)
    }

    @MainActor
    public func loadItems(
        query: String,
        kind: OribarUI.ClipboardItemKind,
        groupID: String?
    ) async -> [ClipboardEntryDTO] {
        let filterCategory = mapFilter(kind)
        let matches = clipboardStore.search(
            query: query,
            filter: filterCategory,
            groupID: groupID,
            limit: 500
        )
        return matches.map { makeDTO(from: $0.item) }
    }

    @MainActor
    public func loadGroups() async -> [ClipboardGroupDTO] {
        guard let rows = try? sqliteStore.query(
            "SELECT id, name, color_hex FROM clipboard_groups ORDER BY sort_order ASC, name ASC;"
        ) else {
            return []
        }
        return rows.compactMap { row in
            guard let id = row.text("id"),
                  let name = row.text("name"),
                  let hex = row.text("color_hex") else {
                return nil
            }
            return ClipboardGroupDTO(id: id, name: name, colorHex: hex)
        }
    }

    @MainActor
    public func createGroup(name: String, colorHex: String) async {
        do {
            let existingCount = try sqliteStore.query("SELECT COUNT(*) AS cnt FROM clipboard_groups;")
                .first?.int("cnt") ?? 0
            let id = UUID().uuidString
            try sqliteStore.execute(
                "INSERT INTO clipboard_groups (id, name, color_hex, sort_order) VALUES (?, ?, ?, ?);",
                parameters: [.text(id), .text(name), .text(colorHex), .int(existingCount)]
            )
        } catch {
            onErrorMessage?("Create group failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func syncPasteboardNow() async {
        _ = try? clipboardStore.pollOnce()
    }

    @MainActor
    public func paste(item: ClipboardEntryDTO, plainText: Bool) async {
        await paste(item: item, plainText: plainText, triggerSystemPaste: true)
    }

    @MainActor
    public func paste(item: ClipboardEntryDTO, plainText: Bool?, triggerSystemPaste: Bool) async {
        let mode: ClipboardPasteMode = {
            switch plainText {
            case .none: return .automatic
            case .some(true): return .plainText
            case .some(false): return .formatted
            }
        }()
        do {
            _ = try clipboardStore.paste(
                itemID: item.id,
                mode: mode,
                moveToTop: true,
                triggerSystemPaste: triggerSystemPaste && AXIsProcessTrusted()
            )
            try? usageRanker?.recordFeatureUsage(.clipboard)
        } catch {
            onErrorMessage?("Paste failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func copy(item: ClipboardEntryDTO) async {
        do {
            _ = try clipboardStore.paste(
                itemID: item.id,
                mode: .automatic,
                moveToTop: false,
                triggerSystemPaste: false
            )
            try? usageRanker?.recordFeatureUsage(.clipboard)
        } catch {
            onErrorMessage?("Copy failed: \(error.localizedDescription)")
        }
    }

    /// Posts ⌘V into the app the clipboard was opened from. When macOS refuses it (no Accessibility permission;
    /// the dispatcher then asks for it), the row is only on the pasteboard, so say so instead of failing silently.
    @MainActor
    public func dispatchSystemPaste() async {
        guard !clipboardStore.dispatchSystemPaste() else { return }
        onErrorMessage?(Self.directPasteNeedsAccessibilityMessage())
    }

    static func directPasteNeedsAccessibilityMessage(
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) -> String {
        OribarL10n.pick(
            en: "Copied. To paste straight into the app, allow Oribar in System Settings › Privacy & Security › Accessibility",
            zh: "已复制。要直接粘贴到当前 App，请在 系统设置 › 隐私与安全性 › 辅助功能 中允许 Oribar",
            language: language
        )
    }

    @MainActor
    public func pasteMerged(items: [ClipboardEntryDTO], separator: String, ascending: Bool) async {
        guard !items.isEmpty else { return }
        do {
            _ = try clipboardStore.mergeItems(
                ids: items.map(\.id),
                separator: .custom(separator),
                order: ascending ? .ascending : .descending,
                saveAsNewItem: false,
                writeToPasteboard: true,
                triggerSystemPaste: AXIsProcessTrusted()
            )
            try? usageRanker?.recordFeatureUsage(.clipboard)
        } catch {
            onErrorMessage?("Merge paste failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func togglePin(itemID: String) async {
        do {
            _ = try clipboardStore.togglePin(id: itemID)
        } catch {
            onErrorMessage?("Pin toggle failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func updateText(itemID: String, newText: String) async {
        do {
            _ = try clipboardStore.updateText(id: itemID, newText: newText)
        } catch {
            onErrorMessage?("Update text failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func delete(itemID: String) async {
        do {
            try clipboardStore.delete(id: itemID)
        } catch {
            onErrorMessage?("Delete item failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func delete(itemIDs: [String]) async {
        guard !itemIDs.isEmpty else { return }
        do {
            try clipboardStore.delete(ids: itemIDs)
        } catch {
            onErrorMessage?("Delete items failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func clearUnpinned() async {
        do {
            _ = try clipboardStore.clearUnpinned()
        } catch {
            onErrorMessage?("Clear clipboard failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func enqueueSequential(items: [ClipboardEntryDTO]) async {
        for dto in items {
            if let existing = clipboardStore.item(withID: dto.id) {
                sequentialQueue.enqueue(item: existing)
            } else {
                sequentialQueue.enqueue(dto.text)
            }
        }
        sequentialQueue.activate()
        onSequentialQueueChanged?()
    }

    @MainActor
    public func splitLinesToSequential(item: ClipboardEntryDTO) async {
        if let existing = clipboardStore.item(withID: item.id) {
            sequentialQueue.splitClipboardItemIntoQueue(existing, delimiter: .newline)
        } else {
            sequentialQueue.splitIntoSequentialQueue(item.text, delimiter: .newline)
        }
        sequentialQueue.activate()
        onSequentialQueueChanged?()
    }

    // MARK: - DTO Mapping

    @MainActor
    public func makeDTO(from item: ClipboardItem) -> ClipboardEntryDTO {
        let resolvedKind: OribarUI.ClipboardItemKind = {
            switch item.kind {
            case .text: return .text
            case .image: return .image
            case .file: return .file
            case .link: return .link
            case .color: return .color
            }
        }()

        let resolvedText: String = {
            if !item.plainText.isEmpty { return item.plainText }
            if item.kind == .file && !item.fileURLs.isEmpty {
                return item.fileURLs.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
            }
            if item.kind == .image {
                return item.ocrText ?? item.singleLineSummary
            }
            return item.singleLineSummary
        }()

        let appName = item.sourceAppName
            ?? item.sourceBundleID
            ?? "System"

        let appIconPath: String? = item.sourceBundleID.flatMap { bundleID in
            if let cached = appIconPathCache[bundleID] {
                return cached
            }
            let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
            appIconPathCache[bundleID] = resolved
            return resolved
        }

        let resolvedImagePath: String? = item.imageRelativePath.map { rel in
            storageDirectory.appendingPathComponent(rel).path
        }

        let thumbData = item.thumbnailData ?? clipboardStore.loadThumbnailData(for: item.id)

        return ClipboardEntryDTO(
            id: item.id,
            kind: resolvedKind,
            text: resolvedText,
            richSummary: item.hasRichFormatting ? "Formatted" : nil,
            sourceAppName: appName,
            sourceBundleID: item.sourceBundleID,
            sourceAppIconPath: appIconPath,
            imagePath: resolvedImagePath,
            thumbnailImageData: thumbData,
            filePaths: item.fileURLs,
            colorHex: item.colorHex,
            isPinned: item.isPinned,
            groupID: item.groupID,
            createdAt: item.lastUsedAt,
            ocrText: item.ocrText
        )
    }

    public func makeSequentialDTOs() -> [ClipboardEntryDTO] {
        sequentialQueue.remainingItems.map { seqItem in
            ClipboardEntryDTO(
                id: seqItem.id,
                kind: seqItem.imageData != nil ? .image : (seqItem.fileURLs.isEmpty ? .text : .file),
                text: seqItem.plainText,
                sourceAppName: "Sequential Queue",
                thumbnailImageData: seqItem.imageData,
                filePaths: seqItem.fileURLs,
                createdAt: seqItem.enqueuedAt
            )
        }
    }

    private func mapFilter(_ kind: OribarUI.ClipboardItemKind) -> ClipboardFilterCategory {
        switch kind {
        case .all: return .all
        case .image: return .image
        case .text: return .text
        case .file: return .file
        case .link: return .link
        case .color: return .color
        }
    }
}

/// Connects `OribarClipboard.SnippetStore` + `SnippetTemplateEngine` (including `.orisnp` import/export)
/// to `OribarUI.SnippetServicing`.
public final class SnippetAdapter: SnippetServicing {
    public let snippetStore: SnippetStore
    public var onErrorMessage: ((String) -> Void)?
    @MainActor private var appIconPathCache: [String: String?] = [:]

    public init(snippetStore: SnippetStore) {
        self.snippetStore = snippetStore
    }

    @MainActor
    public func loadGroups() async -> [SnippetGroupDTO] {
        var list = [SnippetGroupDTO(id: "all", name: "All Snippets", colorHex: "#0088FE")]
        let stored = snippetStore.groups.map {
            SnippetGroupDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex)
        }
        list.append(contentsOf: stored)
        return list
    }

    @MainActor
    public func loadSnippets(groupID: String?, query: String) async -> [SnippetEntryDTO] {
        let effectiveGroup = (groupID == "all") ? nil : groupID
        return snippetStore.search(query: query, groupID: effectiveGroup).map { makeDTO(from: $0.snippet) }
    }

    @MainActor
    public func saveSnippet(_ snippet: SnippetEntryDTO) async {
        let item = makeModel(from: snippet)
        do {
            if snippetStore.snippet(withID: item.id) != nil {
                try snippetStore.updateSnippet(item)
            } else {
                try snippetStore.createSnippet(item)
            }
        } catch {
            onErrorMessage?("Save snippet failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func deleteSnippet(id: String) async {
        do {
            try snippetStore.deleteSnippet(id: id)
        } catch {
            onErrorMessage?("Delete snippet failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func createGroup(id: String, name: String, colorHex: String) async {
        do {
            try snippetStore.createGroup(id: id, name: name, colorHex: colorHex)
        } catch {
            onErrorMessage?("Create snippet group failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func deleteGroup(id: String) async {
        do {
            try snippetStore.deleteGroup(id: id, moveSnippetsToGroupID: nil)
        } catch {
            onErrorMessage?("Delete snippet group failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func runSnippet(_ snippet: SnippetEntryDTO, placeholderValues: [String: String]) async -> String {
        await saveSnippet(snippet)
        let currentClip = NSPasteboard.general.string(forType: .string) ?? ""
        let ctx = SnippetEvaluationContext(clipboardText: currentClip, formValues: placeholderValues)
        do {
            let result = try await snippetStore.execute(
                snippetID: snippet.id,
                context: ctx,
                triggerSystemPaste: AXIsProcessTrusted() && snippet.outputMode == .paste
            )
            return result.renderedText
        } catch {
            onErrorMessage?(error.localizedDescription)
            return error.localizedDescription
        }
    }

    @MainActor
    public func inspectOrisnpArchive(at url: URL) throws -> (groups: Int, snippets: Int, scriptCount: Int) {
        let data = try Data(contentsOf: url)
        do {
            return try snippetStore.inspectArchiveData(data)
        } catch let err as ClipboardError {
            guard case .invalidSnippetArchive = err else {
                throw err
            }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let bundle = try? decoder.decode(OrisnpArchiveBundle.self, from: data) {
            let scripts = bundle.snippets.filter { $0.category == .script }.count
            return (bundle.groups.filter { $0.id != "all" }.count, bundle.snippets.count, scripts)
        }
        let plainList = try decoder.decode([SnippetEntryDTO].self, from: data)
        let scripts = plainList.filter { $0.category == .script }.count
        return (0, plainList.count, scripts)
    }

    /// Imports `.orisnp` JSON supporting both `SnippetStore.SnippetArchive` and `OribarUI.OrisnpArchiveBundle`,
    /// defaulting to `.duplicateWithNewID` and disabling imported script snippets for safety.
    @MainActor
    public func importOrisnpArchive(
        from url: URL,
        conflictPolicy: SnippetImportConflictPolicy = .duplicateWithNewID,
        disableImportedScripts: Bool = true
    ) throws -> [SnippetEntryDTO] {
        let data = try Data(contentsOf: url)
        let beforeIDs = Set(snippetStore.snippets.map(\.id))

        do {
            _ = try snippetStore.importArchiveData(
                data,
                conflictPolicy: conflictPolicy,
                disableImportedScripts: disableImportedScripts
            )
            let newlyAdded = snippetStore.snippets.filter { !beforeIDs.contains($0.id) }
            if !newlyAdded.isEmpty {
                return newlyAdded.map(makeDTO(from:))
            }
            if conflictPolicy == .overwrite {
                let archive = try? JSONDecoder.iso8601Decoder.decode(SnippetArchive.self, from: data)
                let importedIDs = Set(archive?.snippets.map(\.id) ?? [])
                return snippetStore.snippets.filter { importedIDs.contains($0.id) }.map(makeDTO(from:))
            }
            return []
        } catch let err as ClipboardError {
            guard case .invalidSnippetArchive = err else {
                throw err
            }
        }

        let decoder = JSONDecoder.iso8601Decoder
        let archiveToImport: SnippetArchive
        if let bundle = try? decoder.decode(OrisnpArchiveBundle.self, from: data) {
            let mappedGroups = bundle.groups
                .filter { $0.id != "all" }
                .map { SnippetGroup(id: $0.id, name: $0.name, colorHex: $0.colorHex) }
            let mappedSnippets = bundle.snippets.map(makeModel(from:))
            archiveToImport = SnippetArchive(groups: mappedGroups, snippets: mappedSnippets)
        } else {
            let plainList = try decoder.decode([SnippetEntryDTO].self, from: data)
            archiveToImport = SnippetArchive(groups: [], snippets: plainList.map(makeModel(from:)))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let normalizedData = try encoder.encode(archiveToImport)
        _ = try snippetStore.importArchiveData(
            normalizedData,
            conflictPolicy: conflictPolicy,
            disableImportedScripts: disableImportedScripts
        )
        let newlyAdded = snippetStore.snippets.filter { !beforeIDs.contains($0.id) }
        if !newlyAdded.isEmpty {
            return newlyAdded.map(makeDTO(from:))
        }
        let importedIDs = Set(archiveToImport.snippets.map(\.id))
        return snippetStore.snippets.filter { importedIDs.contains($0.id) }.map(makeDTO(from:))
    }

    @MainActor
    public func exportOrisnpArchive(to url: URL) throws {
        try snippetStore.exportToFile(url)
    }

    // MARK: - Mapping Helpers

    private func makeDTO(from item: SnippetItem) -> SnippetEntryDTO {
        let cat: SnippetCategoryKind = {
            switch item.category {
            case .text: return .text
            case .sourceCode: return .code
            case .script: return .script
            case .aiPrompt: return .aiPrompt
            }
        }()
        let lang: OribarUI.SnippetScriptLanguage = {
            switch item.scriptLanguage {
            case .appleScript: return .appleScript
            case .bash, .javascript, .none: return .bash
            case .python3: return .python3
            case .ruby: return .ruby
            case .swift: return .swift
            }
        }()
        let out: OribarUI.SnippetOutputMode = {
            switch item.outputMode {
            case .paste: return .paste
            case .copy: return .copy
            case .silent: return .silent
            case .topNotification: return .notification
            }
        }()

        return SnippetEntryDTO(
            id: item.id,
            title: item.title,
            content: item.content,
            keyword: item.triggerKeyword ?? "",
            groupID: item.groupID ?? "all",
            category: cat,
            scriptLanguage: lang,
            outputMode: out,
            updatedAt: item.updatedAt,
            isEnabled: item.isEnabled
        )
    }

    private func makeModel(from dto: SnippetEntryDTO) -> SnippetItem {
        let cat: SnippetCategory = {
            switch dto.category {
            case .text: return .text
            case .code: return .sourceCode
            case .script: return .script
            case .aiPrompt: return .aiPrompt
            }
        }()
        let lang: OribarClipboard.SnippetScriptLanguage? = {
            guard dto.category == .script else { return nil }
            switch dto.scriptLanguage {
            case .appleScript: return .appleScript
            case .bash: return .bash
            case .python3: return .python3
            case .ruby: return .ruby
            case .swift: return .swift
            }
        }()
        let out: OribarClipboard.SnippetOutputMode = {
            switch dto.outputMode {
            case .paste: return .paste
            case .copy: return .copy
            case .silent: return .silent
            case .notification: return .topNotification
            }
        }()

        return SnippetItem(
            id: dto.id,
            title: dto.title,
            content: dto.content,
            category: cat,
            codeLanguage: dto.category == .code ? "swift" : nil,
            scriptLanguage: lang,
            outputMode: out,
            groupID: dto.groupID == "all" ? nil : dto.groupID,
            triggerKeyword: dto.keyword.isEmpty ? nil : dto.keyword,
            updatedAt: dto.updatedAt,
            isEnabled: dto.isEnabled
        )
    }
}

private extension JSONDecoder {
    static var iso8601Decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
