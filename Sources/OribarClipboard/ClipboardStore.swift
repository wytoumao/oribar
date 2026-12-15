import AppKit
import Combine
import Foundation
import OribarCore

public struct ClipboardMergeResult: Hashable, Sendable {
    public let mergedText: String
    public let createdItem: ClipboardItem?
    public let pasteTriggered: Bool
    public let mergedCount: Int

    public init(mergedText: String, createdItem: ClipboardItem?, pasteTriggered: Bool, mergedCount: Int) {
        self.mergedText = mergedText
        self.createdItem = createdItem
        self.pasteTriggered = pasteTriggered
        self.mergedCount = mergedCount
    }
}

/// Manages clipboard history monitoring, SQLite + disk persistence, deduplication,
/// ignored-app filtering, retention pruning, Pinyin/fuzzy search, category filtering,
/// multi-select merge, plain-text paste, and drag-and-drop helpers.
public final class ClipboardStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private let sqlite: SQLiteStore
    private let storageDirectory: URL?
    private let pasteboardClient: PasteboardClient
    private let pasteEventDispatcher: PasteEventDispatching
    private let pinyinEngine: PinyinEngine
    private let lock = NSRecursiveLock()

    private var _configuration: ClipboardConfiguration
    private var _items: [ClipboardItem] = []
    private var lastObservedChangeCount: Int
    private var suppressedChangeCounts: Set<Int> = []
    private var monitorTimer: DispatchSourceTimer?
    private let monitorQueue = DispatchQueue(label: "io.oribar.clipboard.monitor", qos: .utility)

    public var onItemCaptured: (@Sendable (PasteboardPayload, ClipboardItem) -> Void)?

    public var configuration: ClipboardConfiguration {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _configuration
        }
        set {
            lock.lock()
            _configuration = newValue
            _ = try? pruneLocked(referenceDate: Date())
            lock.unlock()
            notifyObservers()
        }
    }

    public var items: [ClipboardItem] {
        lock.lock()
        defer { lock.unlock() }
        return _items
    }

    public var isMonitoring: Bool {
        lock.lock()
        defer { lock.unlock() }
        return monitorTimer != nil
    }

    public init(
        sqlite: SQLiteStore,
        storageDirectory: URL? = nil,
        pasteboardClient: PasteboardClient = SystemPasteboardClient(),
        pasteEventDispatcher: PasteEventDispatching = SystemPasteEventDispatcher(),
        configuration: ClipboardConfiguration = ClipboardConfiguration(),
        pinyinEngine: PinyinEngine = .shared
    ) throws {
        self.sqlite = sqlite
        self.storageDirectory = storageDirectory
        self.pasteboardClient = pasteboardClient
        self.pasteEventDispatcher = pasteEventDispatcher
        self._configuration = configuration
        self.pinyinEngine = pinyinEngine
        self.lastObservedChangeCount = pasteboardClient.currentChangeCount

        if let storageDirectory {
            try FileManager.default.createDirectory(
                at: storageDirectory.appendingPathComponent("Images", isDirectory: true),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: storageDirectory.appendingPathComponent("Thumbnails", isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        try createSchema()
        try reloadFromDatabase()
        lock.withLock {
            cleanupOrphanedDiskAssetsLocked()
        }
    }

    deinit {
        stopMonitoring()
    }

    // MARK: - Schema & Persistence

    private func createSchema() throws {
        try sqlite.execute("""
            CREATE TABLE IF NOT EXISTS clipboard_items (
                id TEXT NOT NULL PRIMARY KEY,
                kind TEXT NOT NULL,
                plain_text TEXT NOT NULL,
                rtf_data BLOB,
                html_string TEXT,
                image_path TEXT,
                thumbnail_path TEXT,
                image_blob BLOB,
                thumbnail_blob BLOB,
                image_width INTEGER,
                image_height INTEGER,
                ocr_text TEXT,
                file_urls_json TEXT,
                file_utis_json TEXT,
                web_url TEXT,
                color_hex TEXT,
                color_display TEXT,
                source_bundle_id TEXT,
                source_app_name TEXT,
                is_from_handoff INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                last_used_at REAL NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                group_id TEXT,
                character_count INTEGER NOT NULL DEFAULT 0,
                line_count INTEGER NOT NULL DEFAULT 0,
                byte_size INTEGER NOT NULL DEFAULT 0,
                content_hash TEXT NOT NULL
            );
            """)
        try sqlite.execute("CREATE INDEX IF NOT EXISTS idx_clipboard_order ON clipboard_items(is_pinned DESC, last_used_at DESC);")
        try sqlite.execute("CREATE INDEX IF NOT EXISTS idx_clipboard_hash ON clipboard_items(content_hash);")
        try sqlite.execute("CREATE INDEX IF NOT EXISTS idx_clipboard_kind ON clipboard_items(kind);")
    }

    public func reloadFromDatabase() throws {
        lock.lock()
        defer { lock.unlock() }

        let rows = try sqlite.query("""
            SELECT id, kind, plain_text, rtf_data, html_string,
                   image_path, thumbnail_path, image_blob, thumbnail_blob,
                   image_width, image_height, ocr_text,
                   file_urls_json, file_utis_json, web_url, color_hex, color_display,
                   source_bundle_id, source_app_name, is_from_handoff,
                   created_at, updated_at, last_used_at, is_pinned, group_id,
                   character_count, line_count, byte_size, content_hash
            FROM clipboard_items
            ORDER BY is_pinned DESC, last_used_at DESC, created_at DESC, rowid DESC;
            """)

        var loaded: [ClipboardItem] = []
        loaded.reserveCapacity(rows.count)
        for row in rows {
            if let item = decodeItem(from: row) {
                loaded.append(item)
            }
        }
        _items = loaded
        notifyObservers()
    }

    // MARK: - Monitoring

    public func startMonitoring() {
        lock.lock()
        defer { lock.unlock() }
        guard monitorTimer == nil else { return }

        lastObservedChangeCount = pasteboardClient.currentChangeCount
        let interval = max(0.05, _configuration.pollingInterval)
        let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            _ = try? self?.pollOnce()
        }
        monitorTimer = timer
        timer.resume()
    }

    public func stopMonitoring() {
        lock.lock()
        let timer = monitorTimer
        monitorTimer = nil
        lock.unlock()
        timer?.cancel()
    }

    /// Suppresses automatic capture for an internal programmatic write with `changeCount`.
    public func suppressChangeCount(_ changeCount: Int) {
        lock.lock()
        suppressedChangeCounts.insert(changeCount)
        if changeCount > lastObservedChangeCount {
            lastObservedChangeCount = changeCount
        }
        lock.unlock()
    }

    /// Checks `pasteboardClient.currentChangeCount` once and captures if changed and permitted.
    @discardableResult
    public func pollOnce(at date: Date = Date()) throws -> ClipboardItem? {
        let currentCount = pasteboardClient.currentChangeCount
        lock.lock()
        let unchanged = (currentCount == lastObservedChangeCount)
        let isSuppressed = suppressedChangeCounts.remove(currentCount) != nil
        if !unchanged {
            lastObservedChangeCount = currentCount
        }
        lock.unlock()

        if unchanged || isSuppressed {
            return nil
        }

        guard let payload = pasteboardClient.readPayload() else {
            return nil
        }
        return try capture(payload, at: date)
    }

    // MARK: - Capture & CRUD

    /// Captures a pasteboard payload subject to ignored-app filtering, deduplication, and retention pruning.
    @discardableResult
    public func capture(_ payload: PasteboardPayload, at date: Date = Date()) throws -> ClipboardItem? {
        lock.lock()
        let config = _configuration
        lock.unlock()

        if payload.isConcealedOrAutoGenerated {
            return nil
        }
        if let bundleID = payload.sourceBundleID, !bundleID.isEmpty {
            if config.ignoredBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                return nil
            }
        }
        if payload.isFromHandoff && !config.recordHandoffClipboard {
            return nil
        }

        guard var newItem = ClipboardContentClassifier.classify(
            payload: payload,
            pureTextCopyMode: config.pureTextCopyMode,
            timestamp: date
        ) else {
            return nil
        }

        let storedItem: ClipboardItem = try lock.withLock {
            if let existingIndex = _items.firstIndex(where: { $0.contentHash == newItem.contentHash }) {
                var existing = _items[existingIndex]
                existing.lastUsedAt = date
                existing.updatedAt = date
                if let bundle = payload.sourceBundleID { existing.sourceBundleID = bundle }
                if let appName = payload.sourceAppName { existing.sourceAppName = appName }
                existing.isFromHandoff = payload.isFromHandoff

                try sqlite.execute(
                    """
                    UPDATE clipboard_items
                    SET last_used_at = ?, updated_at = ?, source_bundle_id = ?, source_app_name = ?, is_from_handoff = ?
                    WHERE id = ?;
                    """,
                    parameters: [
                        .double(existing.lastUsedAt.timeIntervalSince1970),
                        .double(existing.updatedAt.timeIntervalSince1970),
                        existing.sourceBundleID.map(SQLiteValue.text) ?? .null,
                        existing.sourceAppName.map(SQLiteValue.text) ?? .null,
                        .int(existing.isFromHandoff ? 1 : 0),
                        .text(existing.id)
                    ]
                )

                _items[existingIndex] = existing
                sortInMemoryLocked()
                return existing
            }

            if newItem.kind == .image {
                newItem = try persistImageFilesIfConfigured(for: newItem)
            }

            do {
                try insertItemToSQLiteLocked(newItem)
            } catch {
                removeDiskAssets(for: newItem)
                throw error
            }
            _items.insert(newItem, at: 0)
            sortInMemoryLocked()
            _ = try pruneLocked(referenceDate: date)
            return newItem
        }

        notifyObservers()
        onItemCaptured?(payload, storedItem)

        if config.autoOCRImages && storedItem.kind == .image,
           let imgData = loadImageData(for: storedItem.id) {
            Task.detached(priority: .utility) { [weak self] in
                guard let ocr = await ClipboardContentClassifier.recognizeTextInImage(imgData) else { return }
                try? self?.setOCRText(ocr, forItemID: storedItem.id)
            }
        }

        return storedItem
    }

    @discardableResult
    public func addText(
        _ text: String,
        rtfData: Data? = nil,
        htmlString: String? = nil,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        isFromHandoff: Bool = false,
        at date: Date = Date()
    ) throws -> ClipboardItem? {
        let payload = PasteboardPayload(
            plainText: text,
            rtfData: rtfData,
            htmlString: htmlString,
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            isFromHandoff: isFromHandoff
        )
        return try capture(payload, at: date)
    }

    public func item(withID id: String) -> ClipboardItem? {
        lock.lock()
        defer { lock.unlock() }
        return _items.first(where: { $0.id == id })
    }

    public func setOCRText(_ ocrText: String?, forItemID id: String) throws {
        try lock.withLock {
            guard let idx = _items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound(id)
            }
            _items[idx].ocrText = ocrText
            try sqlite.execute(
                "UPDATE clipboard_items SET ocr_text = ? WHERE id = ?;",
                parameters: [ocrText.map(SQLiteValue.text) ?? .null, .text(id)]
            )
        }
        notifyObservers()
    }

    @discardableResult
    public func togglePin(id: String) throws -> ClipboardItem {
        let updated: ClipboardItem = try lock.withLock {
            guard let idx = _items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound(id)
            }
            var item = _items[idx]
            item.isPinned.toggle()
            item.updatedAt = Date()
            try sqlite.execute(
                "UPDATE clipboard_items SET is_pinned = ?, updated_at = ? WHERE id = ?;",
                parameters: [.int(item.isPinned ? 1 : 0), .double(item.updatedAt.timeIntervalSince1970), .text(id)]
            )
            _items[idx] = item
            sortInMemoryLocked()
            return item
        }
        notifyObservers()
        return updated
    }

    @discardableResult
    public func setPinned(_ pinned: Bool, id: String) throws -> ClipboardItem {
        let updated: ClipboardItem = try lock.withLock {
            guard let idx = _items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound(id)
            }
            var item = _items[idx]
            item.isPinned = pinned
            item.updatedAt = Date()
            try sqlite.execute(
                "UPDATE clipboard_items SET is_pinned = ?, updated_at = ? WHERE id = ?;",
                parameters: [.int(pinned ? 1 : 0), .double(item.updatedAt.timeIntervalSince1970), .text(id)]
            )
            _items[idx] = item
            sortInMemoryLocked()
            return item
        }
        notifyObservers()
        return updated
    }

    @discardableResult
    public func updateText(id: String, newText: String, at date: Date = Date()) throws -> ClipboardItem {
        let updated: ClipboardItem = try lock.withLock {
            guard let idx = _items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound(id)
            }
            var item = _items[idx]
            guard item.kind == .text || item.kind == .link || item.kind == .color else {
                throw ClipboardError.invalidEditTarget(id)
            }

            let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsedColor = ClipboardContentClassifier.parseColor(trimmed) {
                item.kind = .color
                item.colorHex = parsedColor.normalizedHex
                item.colorDisplayString = trimmed
                item.webURL = nil
            } else if let webURL = ClipboardContentClassifier.parseWebURL(trimmed) {
                item.kind = .link
                item.webURL = webURL.absoluteString
                item.colorHex = nil
                item.colorDisplayString = nil
            } else {
                item.kind = .text
                item.webURL = nil
                item.colorHex = nil
                item.colorDisplayString = nil
            }

            item.plainText = newText
            item.rtfData = nil
            item.htmlString = nil
            item.updatedAt = date
            item.characterCount = newText.count
            item.lineCount = newText.isEmpty ? 0 : newText.components(separatedBy: .newlines).count
            item.byteSize = newText.utf8.count
            item.contentHash = ClipboardContentClassifier.computeHash(
                kind: item.kind,
                text: item.kind == .color ? (item.colorHex ?? newText) : (item.kind == .link ? (item.webURL ?? newText) : newText),
                rtf: nil,
                html: nil,
                image: nil,
                filePaths: []
            )

            try sqlite.execute("""
                UPDATE clipboard_items
                SET kind = ?, plain_text = ?, rtf_data = NULL, html_string = NULL,
                    web_url = ?, color_hex = ?, color_display = ?,
                    updated_at = ?, character_count = ?, line_count = ?, byte_size = ?, content_hash = ?
                WHERE id = ?;
                """, parameters: [
                    .text(item.kind.rawValue),
                    .text(item.plainText),
                    item.webURL.map(SQLiteValue.text) ?? .null,
                    item.colorHex.map(SQLiteValue.text) ?? .null,
                    item.colorDisplayString.map(SQLiteValue.text) ?? .null,
                    .double(item.updatedAt.timeIntervalSince1970),
                    .int(Int64(item.characterCount)),
                    .int(Int64(item.lineCount)),
                    .int(Int64(item.byteSize)),
                    .text(item.contentHash),
                    .text(item.id)
                ])

            _items[idx] = item
            return item
        }
        notifyObservers()
        return updated
    }

    public func assignGroup(_ groupID: String?, toItemID id: String) throws {
        try lock.withLock {
            guard let idx = _items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound(id)
            }
            _items[idx].groupID = groupID
            try sqlite.execute(
                "UPDATE clipboard_items SET group_id = ? WHERE id = ?;",
                parameters: [groupID.map(SQLiteValue.text) ?? .null, .text(id)]
            )
        }
        notifyObservers()
    }

    public func delete(id: String) throws {
        try delete(ids: [id])
    }

    public func delete(ids: [String]) throws {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }

        try lock.withLock {
            let removed = _items.filter { idSet.contains($0.id) }
            guard !removed.isEmpty else { return }

            try sqlite.inTransaction {
                for item in removed {
                    try sqlite.execute("DELETE FROM clipboard_items WHERE id = ?;", parameters: [.text(item.id)])
                }
            }
            for item in removed {
                removeDiskAssets(for: item)
            }
            _items.removeAll { idSet.contains($0.id) }
        }
        notifyObservers()
    }

    @discardableResult
    public func clearUnpinned() throws -> Int {
        let deletedCount: Int = try lock.withLock {
            let targets = _items.filter { !$0.isPinned }
            guard !targets.isEmpty else { return 0 }
            try sqlite.inTransaction {
                try sqlite.execute("DELETE FROM clipboard_items WHERE is_pinned = 0;")
            }
            for item in targets {
                removeDiskAssets(for: item)
            }
            _items.removeAll { !$0.isPinned }
            return targets.count
        }
        if deletedCount > 0 { notifyObservers() }
        return deletedCount
    }

    @discardableResult
    public func clearAll(includingPinned: Bool = false) throws -> Int {
        if !includingPinned {
            return try clearUnpinned()
        }
        let deletedCount: Int = try lock.withLock {
            let count = _items.count
            guard count > 0 else { return 0 }
            try sqlite.inTransaction {
                try sqlite.execute("DELETE FROM clipboard_items;")
            }
            for item in _items {
                removeDiskAssets(for: item)
            }
            _items.removeAll()
            return count
        }
        if deletedCount > 0 { notifyObservers() }
        return deletedCount
    }

    @discardableResult
    public func deleteItems(forSourceBundleID bundleID: String) throws -> Int {
        let count: Int = try lock.withLock {
            let targets = _items.filter {
                $0.sourceBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
            }
            guard !targets.isEmpty else { return 0 }
            try sqlite.inTransaction {
                for item in targets {
                    try sqlite.execute("DELETE FROM clipboard_items WHERE id = ?;", parameters: [.text(item.id)])
                }
            }
            for item in targets {
                removeDiskAssets(for: item)
            }
            let targetIDs = Set(targets.map(\.id))
            _items.removeAll { targetIDs.contains($0.id) }
            return targets.count
        }
        if count > 0 { notifyObservers() }
        return count
    }

    /// Enforces `maxItems` (unpinned count) and `retentionDays`, always preserving pinned items.
    @discardableResult
    public func pruneRetention(referenceDate: Date = Date()) throws -> Int {
        let pruned = try lock.withLock {
            try pruneLocked(referenceDate: referenceDate)
        }
        if pruned > 0 { notifyObservers() }
        return pruned
    }

    // MARK: - Search & Category Filtering

    public func firstHighlightedIndex(in list: [ClipboardItem]) -> Int? {
        guard !list.isEmpty else { return nil }
        switch configuration.firstRowHighlight {
        case .firstRow:
            return 0
        case .firstUnpinnedRow:
            return list.firstIndex(where: { !$0.isPinned }) ?? 0
        }
    }

    public func filterItems(
        category: ClipboardFilterCategory = .all,
        groupID: String? = nil
    ) -> [ClipboardItem] {
        lock.lock()
        let snapshot = _items
        lock.unlock()

        return snapshot.filter { item in
            guard category.matches(item) else { return false }
            if let groupID, !groupID.isEmpty, groupID != "all" {
                if groupID == "clipboard" {
                    return item.groupID == nil || item.groupID == "clipboard"
                }
                return item.groupID == groupID
            }
            return true
        }
    }

    public func search(
        query rawQuery: String,
        filter: ClipboardFilterCategory = .all,
        groupID: String? = nil,
        limit: Int? = nil
    ) -> [ClipboardSearchMatch] {
        let candidates = filterItems(category: filter, groupID: groupID)
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            let sliced = limit.map { Array(candidates.prefix($0)) } ?? candidates
            return sliced.map { item in
                ClipboardSearchMatch(item: item, score: item.isPinned ? 1000 : 100, matchRanges: [])
            }
        }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var matches: [ClipboardSearchMatch] = []

        for item in candidates {
            if let match = matchItem(item, fullQuery: trimmed, tokens: tokens) {
                matches.append(match)
            }
        }

        matches.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.item.isPinned != rhs.item.isPinned {
                return lhs.item.isPinned && !rhs.item.isPinned
            }
            return lhs.item.lastUsedAt > rhs.item.lastUsedAt
        }

        if let limit, matches.count > limit {
            return Array(matches.prefix(limit))
        }
        return matches
    }

    private func matchItem(
        _ item: ClipboardItem,
        fullQuery: String,
        tokens: [String]
    ) -> ClipboardSearchMatch? {
        // 1. Direct Pinyin/substring match against primary plainText
        if let primary = pinyinEngine.match(query: fullQuery, in: item.plainText) {
            let bonus = item.isPinned ? 50.0 : 0.0
            return ClipboardSearchMatch(item: item, score: primary.score + bonus, matchRanges: primary.matchRanges)
        }

        // 2. Match against secondary searchable fields (OCR text, filenames, URL, hex, app name)
        var extraFields: [String] = []
        if let ocrText = item.ocrText, !ocrText.isEmpty { extraFields.append(ocrText) }
        if !item.fileURLs.isEmpty {
            extraFields.append(contentsOf: item.fileURLs.map { URL(fileURLWithPath: $0).lastPathComponent })
        }
        if let webURL = item.webURL { extraFields.append(webURL) }
        if let colorHex = item.colorHex { extraFields.append(colorHex) }
        if let appName = item.sourceAppName { extraFields.append(appName) }

        for field in extraFields {
            if let secondary = pinyinEngine.match(query: fullQuery, in: field) {
                let bonus = item.isPinned ? 50.0 : 0.0
                return ClipboardSearchMatch(item: item, score: (secondary.score * 0.9) + bonus, matchRanges: [])
            }
        }

        // 3. Multi-token AND match across searchableText
        let corpus = item.searchableText
        if tokens.count > 1 {
            var tokenScoreSum = 0.0
            var allMatched = true
            var rangesInPlainText: [MatchRange] = []

            for token in tokens {
                if let m = pinyinEngine.match(query: token, in: item.plainText) {
                    tokenScoreSum += m.score
                    rangesInPlainText.append(contentsOf: m.matchRanges)
                } else if let m = pinyinEngine.match(query: token, in: corpus) {
                    tokenScoreSum += m.score * 0.85
                } else {
                    allMatched = false
                    break
                }
            }
            if allMatched {
                let avgScore = (tokenScoreSum / Double(tokens.count)) + (item.isPinned ? 50.0 : 0.0)
                return ClipboardSearchMatch(item: item, score: avgScore, matchRanges: rangesInPlainText)
            }
        }

        // 4. Fuzzy subsequence fallback
        if let fuzzy = fuzzySubsequenceMatch(query: fullQuery, in: item.plainText) {
            return ClipboardSearchMatch(
                item: item,
                score: fuzzy.score + (item.isPinned ? 50.0 : 0.0),
                matchRanges: fuzzy.ranges
            )
        }
        if let fuzzyCorpus = fuzzySubsequenceMatch(query: fullQuery, in: corpus) {
            return ClipboardSearchMatch(
                item: item,
                score: (fuzzyCorpus.score * 0.85) + (item.isPinned ? 50.0 : 0.0),
                matchRanges: []
            )
        }
        return nil
    }

    private func fuzzySubsequenceMatch(query rawQuery: String, in target: String) -> (score: Double, ranges: [MatchRange])? {
        let query = pinyinEngine.stripTones(rawQuery).replacingOccurrences(of: " ", with: "")
        guard query.count >= 2, !target.isEmpty else { return nil }

        let qChars = Array(query)
        var qIdx = 0
        var matchedIndices: [String.Index] = []
        var idx = target.startIndex

        while idx < target.endIndex && qIdx < qChars.count {
            let lowered = pinyinEngine.stripTones(String(target[idx]))
            if lowered == String(qChars[qIdx]) {
                matchedIndices.append(idx)
                qIdx += 1
            }
            idx = target.index(after: idx)
        }

        guard qIdx == qChars.count else { return nil }

        var ranges: [MatchRange] = []
        var runStart = matchedIndices[0]
        var runEnd = target.index(after: runStart)
        var consecutiveCount = 0

        for pos in matchedIndices.dropFirst() {
            if pos == runEnd {
                runEnd = target.index(after: pos)
                consecutiveCount += 1
            } else {
                if let mr = MatchRange(range: runStart..<runEnd, in: target) {
                    ranges.append(mr)
                }
                runStart = pos
                runEnd = target.index(after: pos)
            }
        }
        if let mr = MatchRange(range: runStart..<runEnd, in: target) {
            ranges.append(mr)
        }

        let span = target.distance(from: matchedIndices.first!, to: matchedIndices.last!) + 1
        let compactness = Double(qChars.count) / Double(max(1, span))
        let score = 320.0 + compactness * 120.0 + Double(consecutiveCount) * 15.0
        return (score, ranges)
    }

    // MARK: - Paste, Merge, Export & Drag Helpers

    /// Copies item to pasteboard (`plainText`, `formatted`, or `automatic`), optionally moves it to top,
    /// and optionally dispatches synthetic `⌘V`.
    @discardableResult
    public func paste(
        itemID: String,
        mode: ClipboardPasteMode = .automatic,
        moveToTop: Bool = true,
        triggerSystemPaste: Bool = false,
        at date: Date = Date()
    ) throws -> ClipboardItem {
        guard let item = item(withID: itemID) else {
            throw ClipboardError.itemNotFound(itemID)
        }

        let usePlainText: Bool = {
            switch mode {
            case .plainText:
                switch item.kind {
                case .image:
                    let fallback = (item.ocrText?.isEmpty == false ? item.ocrText : nil) ?? item.plainText
                    return !fallback.isEmpty
                case .file:
                    return !item.fileURLs.isEmpty || !item.plainText.isEmpty
                case .text, .link, .color:
                    return true
                }
            case .formatted:
                return false
            case .automatic:
                return (item.kind == .text || item.kind == .link || item.kind == .color) && configuration.defaultPlainText
            }
        }()

        let newChangeCount: Int
        if usePlainText {
            let textToPaste: String = {
                switch item.kind {
                case .file:
                    return item.fileURLs.isEmpty ? item.plainText : item.fileURLs.joined(separator: "\n")
                case .image:
                    return (item.ocrText?.isEmpty == false ? item.ocrText : nil) ?? item.plainText
                case .text, .link, .color:
                    return item.plainText
                }
            }()
            newChangeCount = pasteboardClient.writePlainText(textToPaste)
        } else {
            let fullImage = item.kind == .image ? (loadImageData(for: item.id) ?? item.thumbnailData) : nil
            let payload = PasteboardPayload(
                plainText: item.kind == .image ? nil : item.plainText,
                rtfData: item.rtfData,
                htmlString: item.htmlString,
                imageData: fullImage,
                imageUTI: fullImage != nil ? "public.png" : nil,
                fileURLs: item.fileURLs.map { URL(fileURLWithPath: $0) }
            )
            newChangeCount = pasteboardClient.writePayload(payload)
        }
        suppressChangeCount(newChangeCount)

        var resultingItem = item
        if moveToTop {
            resultingItem = try lock.withLock {
                guard let idx = _items.firstIndex(where: { $0.id == itemID }) else {
                    throw ClipboardError.itemNotFound(itemID)
                }
                _items[idx].lastUsedAt = date
                _items[idx].updatedAt = date
                try sqlite.execute(
                    "UPDATE clipboard_items SET last_used_at = ?, updated_at = ? WHERE id = ?;",
                    parameters: [.double(date.timeIntervalSince1970), .double(date.timeIntervalSince1970), .text(itemID)]
                )
                let updated = _items[idx]
                sortInMemoryLocked()
                return updated
            }
            notifyObservers()
        }

        if triggerSystemPaste {
            _ = pasteEventDispatcher.sendPasteShortcut()
        }
        return resultingItem
    }

    @discardableResult
    public func dispatchSystemPaste() -> Bool {
        pasteEventDispatcher.sendPasteShortcut()
    }

    /// Merges multiple selected clipboard items (`Enter` merge & paste, or `⌘C` merge into new item).
    @discardableResult
    public func mergeItems(
        ids: [String],
        separator: ClipboardMergeSeparator = .newline,
        order: ClipboardMergeOrder = .ascending,
        saveAsNewItem: Bool = false,
        writeToPasteboard: Bool = true,
        triggerSystemPaste: Bool = false,
        at date: Date = Date()
    ) throws -> ClipboardMergeResult {
        lock.lock()
        let byID = Dictionary(uniqueKeysWithValues: _items.map { ($0.id, $0) })
        lock.unlock()

        var selected = ids.compactMap { byID[$0] }
        guard !selected.isEmpty else {
            throw ClipboardError.emptyMergeSelection
        }
        if order == .descending {
            selected.reverse()
        }

        let segments: [String] = selected.compactMap { item in
            switch item.kind {
            case .text, .link, .color:
                return item.plainText
            case .file:
                return item.fileURLs.isEmpty ? item.plainText : item.fileURLs.joined(separator: separator.stringValue.isEmpty ? " " : "\n")
            case .image:
                return (item.ocrText?.isEmpty == false) ? item.ocrText : (item.plainText.isEmpty ? nil : item.plainText)
            }
        }
        let mergedText = segments.joined(separator: separator.stringValue)

        var createdItem: ClipboardItem?
        if saveAsNewItem {
            createdItem = try addText(
                mergedText,
                sourceBundleID: "io.oribar.app",
                sourceAppName: "Oribar",
                at: date
            )
        }

        if writeToPasteboard {
            let changeCount = pasteboardClient.writePlainText(mergedText)
            suppressChangeCount(changeCount)
        }

        let pasted = triggerSystemPaste ? pasteEventDispatcher.sendPasteShortcut() : false
        return ClipboardMergeResult(
            mergedText: mergedText,
            createdItem: createdItem,
            pasteTriggered: pasted,
            mergedCount: selected.count
        )
    }

    /// Saves a clipboard item to Desktop (or specified folder) as `.txt`, `.png`, or original file copy.
    public func saveToDesktop(itemID: String, destinationDirectory: URL? = nil) throws -> URL {
        guard let item = item(withID: itemID) else {
            throw ClipboardError.itemNotFound(itemID)
        }
        let targetDir = destinationDirectory ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let timestamp = Self.exportTimestampFormatter.string(from: Date())
        switch item.kind {
        case .image:
            guard let data = loadImageData(for: item.id) else {
                throw ClipboardError.exportFailed("Image data missing")
            }
            let dest = uniqueFileURL(in: targetDir, baseName: "Clipboard_\(timestamp)", ext: "png")
            try data.write(to: dest, options: .atomic)
            return dest

        case .file:
            guard let firstPath = item.fileURLs.first else {
                throw ClipboardError.exportFailed("No file URL present")
            }
            let src = URL(fileURLWithPath: firstPath)
            let base = src.deletingPathExtension().lastPathComponent
            let ext = src.pathExtension
            let dest = uniqueFileURL(in: targetDir, baseName: base, ext: ext)
            try FileManager.default.copyItem(at: src, to: dest)
            return dest

        case .text, .link, .color:
            let dest = uniqueFileURL(in: targetDir, baseName: "Clipboard_\(timestamp)", ext: "txt")
            try Data(item.plainText.utf8).write(to: dest, options: .atomic)
            return dest
        }
    }

    /// Prepares a `ClipboardDragPayload` for AppKit drag-and-drop sessions (`NSDraggingSession`).
    public func makeDragPayload(
        for itemIDs: [String],
        stagingDirectory: URL? = nil
    ) throws -> ClipboardDragPayload {
        lock.lock()
        let byID = Dictionary(uniqueKeysWithValues: _items.map { ($0.id, $0) })
        lock.unlock()

        let selected = itemIDs.compactMap { byID[$0] }
        guard !selected.isEmpty else {
            throw ClipboardError.emptyMergeSelection
        }

        var urls: [URL] = []
        var imageData: Data?
        var textParts: [String] = []

        for item in selected {
            switch item.kind {
            case .file:
                urls.append(contentsOf: item.fileURLs.map { URL(fileURLWithPath: $0) })
            case .image:
                if let data = loadImageData(for: item.id) {
                    if imageData == nil { imageData = data }
                    let dir = stagingDirectory ?? FileManager.default.temporaryDirectory
                    let staged = uniqueFileURL(in: dir, baseName: "OribarDrag_\(item.id.prefix(8))", ext: "png")
                    try? data.write(to: staged, options: .atomic)
                    urls.append(staged)
                }
            case .text, .link, .color:
                textParts.append(item.plainText)
            }
        }

        let joinedText = textParts.isEmpty ? nil : textParts.joined(separator: "\n")
        return ClipboardDragPayload(
            itemIDs: selected.map(\.id),
            fileURLs: urls,
            plainText: joinedText,
            primaryImageData: imageData
        )
    }

    // MARK: - Media & Storage Analytics

    public func loadImageData(for itemID: String) -> Data? {
        lock.lock()
        let item = _items.first(where: { $0.id == itemID })
        lock.unlock()
        guard let item else { return nil }

        if let mem = item.imageData, !mem.isEmpty {
            return mem
        }
        if let rel = item.imageRelativePath, let dir = storageDirectory {
            let url = dir.appendingPathComponent(rel)
            if let disk = try? Data(contentsOf: url), !disk.isEmpty {
                return disk
            }
        }
        if let rows = try? sqlite.query("SELECT image_blob FROM clipboard_items WHERE id = ? LIMIT 1;", parameters: [.text(itemID)]),
           let blob = rows.first?.blob("image_blob"), !blob.isEmpty {
            return blob
        }
        return nil
    }

    public func loadThumbnailData(for itemID: String) -> Data? {
        lock.lock()
        let item = _items.first(where: { $0.id == itemID })
        lock.unlock()
        guard let item else { return nil }

        if let mem = item.thumbnailData, !mem.isEmpty {
            return mem
        }
        if let rel = item.thumbnailRelativePath, let dir = storageDirectory {
            let url = dir.appendingPathComponent(rel)
            if let disk = try? Data(contentsOf: url), !disk.isEmpty {
                return disk
            }
        }
        if let rows = try? sqlite.query("SELECT thumbnail_blob FROM clipboard_items WHERE id = ? LIMIT 1;", parameters: [.text(itemID)]),
           let blob = rows.first?.blob("thumbnail_blob"), !blob.isEmpty {
            return blob
        }
        return nil
    }

    public func storageStatsByApp() -> [ClipboardAppStorageStats] {
        lock.lock()
        let snapshot = _items
        lock.unlock()

        var grouped: [String: (appName: String, count: Int, bytes: Int64)] = [:]
        for item in snapshot {
            let bundle = item.sourceBundleID ?? "unknown"
            let appName = item.sourceAppName ?? bundle
            let current = grouped[bundle] ?? (appName, 0, 0)
            grouped[bundle] = (appName, current.count + 1, current.bytes + Int64(item.byteSize))
        }

        return grouped
            .map { ClipboardAppStorageStats(bundleID: $0.key, appName: $0.value.appName, itemCount: $0.value.count, totalBytes: $0.value.bytes) }
            .sorted { $0.totalBytes > $1.totalBytes }
    }

    // MARK: - Private Helpers

    private func persistImageFilesIfConfigured(for item: ClipboardItem) throws -> ClipboardItem {
        var updated = item
        guard let storageDirectory else { return updated }

        if let imageData = updated.imageData {
            let rel = "Images/\(updated.id).png"
            let url = storageDirectory.appendingPathComponent(rel)
            try imageData.write(to: url, options: .atomic)
            updated.imageRelativePath = rel
        }
        if let thumbData = updated.thumbnailData {
            let rel = "Thumbnails/\(updated.id).png"
            let url = storageDirectory.appendingPathComponent(rel)
            try thumbData.write(to: url, options: .atomic)
            updated.thumbnailRelativePath = rel
        }
        return updated
    }

    private func removeDiskAssets(for item: ClipboardItem) {
        guard let storageDirectory else { return }
        if let rel = item.imageRelativePath {
            try? FileManager.default.removeItem(at: storageDirectory.appendingPathComponent(rel))
        }
        if let rel = item.thumbnailRelativePath {
            try? FileManager.default.removeItem(at: storageDirectory.appendingPathComponent(rel))
        }
    }

    private func insertItemToSQLiteLocked(_ item: ClipboardItem) throws {
        let fileURLsJSON = try encodeStringArray(item.fileURLs)
        let fileUTIsJSON = try encodeStringArray(item.fileUTIs)

        // When disk storage is configured, avoid duplicating huge image blobs inside SQLite.
        let sqliteImageBlob: SQLiteValue = (storageDirectory == nil)
            ? (item.imageData.map(SQLiteValue.blob) ?? .null)
            : .null
        let sqliteThumbBlob: SQLiteValue = (storageDirectory == nil)
            ? (item.thumbnailData.map(SQLiteValue.blob) ?? .null)
            : .null

        try sqlite.execute("""
            INSERT INTO clipboard_items (
                id, kind, plain_text, rtf_data, html_string,
                image_path, thumbnail_path, image_blob, thumbnail_blob,
                image_width, image_height, ocr_text,
                file_urls_json, file_utis_json, web_url, color_hex, color_display,
                source_bundle_id, source_app_name, is_from_handoff,
                created_at, updated_at, last_used_at, is_pinned, group_id,
                character_count, line_count, byte_size, content_hash
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, parameters: [
                .text(item.id),
                .text(item.kind.rawValue),
                .text(item.plainText),
                item.rtfData.map(SQLiteValue.blob) ?? .null,
                item.htmlString.map(SQLiteValue.text) ?? .null,
                item.imageRelativePath.map(SQLiteValue.text) ?? .null,
                item.thumbnailRelativePath.map(SQLiteValue.text) ?? .null,
                sqliteImageBlob,
                sqliteThumbBlob,
                item.imagePixelWidth.map { .int(Int64($0)) } ?? .null,
                item.imagePixelHeight.map { .int(Int64($0)) } ?? .null,
                item.ocrText.map(SQLiteValue.text) ?? .null,
                fileURLsJSON.map(SQLiteValue.text) ?? .null,
                fileUTIsJSON.map(SQLiteValue.text) ?? .null,
                item.webURL.map(SQLiteValue.text) ?? .null,
                item.colorHex.map(SQLiteValue.text) ?? .null,
                item.colorDisplayString.map(SQLiteValue.text) ?? .null,
                item.sourceBundleID.map(SQLiteValue.text) ?? .null,
                item.sourceAppName.map(SQLiteValue.text) ?? .null,
                .int(item.isFromHandoff ? 1 : 0),
                .double(item.createdAt.timeIntervalSince1970),
                .double(item.updatedAt.timeIntervalSince1970),
                .double(item.lastUsedAt.timeIntervalSince1970),
                .int(item.isPinned ? 1 : 0),
                item.groupID.map(SQLiteValue.text) ?? .null,
                .int(Int64(item.characterCount)),
                .int(Int64(item.lineCount)),
                .int(Int64(item.byteSize)),
                .text(item.contentHash)
            ])
    }

    private func decodeItem(from row: SQLiteRow) -> ClipboardItem? {
        guard let id = row.text("id"),
              let kindRaw = row.text("kind"),
              let kind = ClipboardItemKind(rawValue: kindRaw),
              let plainText = row.text("plain_text") else {
            return nil
        }

        let imagePath = row.text("image_path")
        let thumbPath = row.text("thumbnail_path")
        var thumbData = row.blob("thumbnail_blob")
        if thumbData == nil, let thumbPath, let storageDirectory {
            thumbData = try? Data(contentsOf: storageDirectory.appendingPathComponent(thumbPath))
        }

        return ClipboardItem(
            id: id,
            kind: kind,
            plainText: plainText,
            rtfData: row.blob("rtf_data"),
            htmlString: row.text("html_string"),
            imageRelativePath: imagePath,
            thumbnailRelativePath: thumbPath,
            imageData: row.blob("image_blob"),
            thumbnailData: thumbData,
            imagePixelWidth: row.int("image_width").map(Int.init),
            imagePixelHeight: row.int("image_height").map(Int.init),
            ocrText: row.text("ocr_text"),
            fileURLs: decodeStringArray(row.text("file_urls_json")),
            fileUTIs: decodeStringArray(row.text("file_utis_json")),
            webURL: row.text("web_url"),
            colorHex: row.text("color_hex"),
            colorDisplayString: row.text("color_display"),
            sourceBundleID: row.text("source_bundle_id"),
            sourceAppName: row.text("source_app_name"),
            isFromHandoff: (row.int("is_from_handoff") ?? 0) != 0,
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0),
            lastUsedAt: Date(timeIntervalSince1970: row.double("last_used_at") ?? 0),
            isPinned: (row.int("is_pinned") ?? 0) != 0,
            groupID: row.text("group_id"),
            characterCount: row.int("character_count").map(Int.init),
            lineCount: row.int("line_count").map(Int.init),
            byteSize: row.int("byte_size").map(Int.init),
            contentHash: row.text("content_hash") ?? ""
        )
    }

    private func pruneLocked(referenceDate: Date) throws -> Int {
        var idsToDelete: [ClipboardItem] = []

        if _configuration.retentionDays > 0 {
            let cutoff = referenceDate.addingTimeInterval(-Double(_configuration.retentionDays) * 86400.0)
            let expired = _items.filter { !$0.isPinned && $0.lastUsedAt < cutoff }
            idsToDelete.append(contentsOf: expired)
        }

        let expiredSet = Set(idsToDelete.map(\.id))
        if _configuration.maxItems > 0 {
            let remainingUnpinned = _items.filter { !$0.isPinned && !expiredSet.contains($0.id) }
            if remainingUnpinned.count > _configuration.maxItems {
                let overflow = remainingUnpinned.dropFirst(_configuration.maxItems)
                idsToDelete.append(contentsOf: overflow)
            }
        }

        guard !idsToDelete.isEmpty else { return 0 }
        let removeIDs = Set(idsToDelete.map(\.id))

        try sqlite.inTransaction {
            for item in idsToDelete {
                try sqlite.execute("DELETE FROM clipboard_items WHERE id = ?;", parameters: [.text(item.id)])
            }
        }
        for item in idsToDelete {
            removeDiskAssets(for: item)
        }
        _items.removeAll { removeIDs.contains($0.id) }
        return removeIDs.count
    }

    private func cleanupOrphanedDiskAssetsLocked() {
        guard let storageDirectory else { return }
        let activeImagePaths = Set(_items.compactMap(\.imageRelativePath).map { storageDirectory.appendingPathComponent($0).standardizedFileURL.path })
        let activeThumbPaths = Set(_items.compactMap(\.thumbnailRelativePath).map { storageDirectory.appendingPathComponent($0).standardizedFileURL.path })
        let fm = FileManager.default

        for (subdir, activePaths) in [("Images", activeImagePaths), ("Thumbnails", activeThumbPaths)] {
            let dirURL = storageDirectory.appendingPathComponent(subdir, isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) else { continue }
            for fileURL in files where !activePaths.contains(fileURL.standardizedFileURL.path) {
                try? fm.removeItem(at: fileURL)
            }
        }
    }

    private func sortInMemoryLocked() {
        _items.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            if lhs.lastUsedAt != rhs.lastUsedAt {
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private func encodeStringArray(_ array: [String]) throws -> String? {
        guard !array.isEmpty else { return nil }
        let data = try JSONEncoder().encode(array)
        return String(data: data, encoding: .utf8)
    }

    private func decodeStringArray(_ raw: String?) -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded
    }

    private func uniqueFileURL(in directory: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        let makeName: (Int) -> String = { attempt in
            let suffix = attempt == 0 ? "" : "_\(attempt)"
            return ext.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(ext)"
        }
        var attempt = 0
        while true {
            let candidate = directory.appendingPathComponent(makeName(attempt))
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            attempt += 1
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

    private static let exportTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return df
    }()
}
