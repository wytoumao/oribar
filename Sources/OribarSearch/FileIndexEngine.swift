import AppKit
import CoreServices
import Foundation
import OribarCore

/// Indexed filesystem entry cached in memory and persisted to SQLite.
public struct IndexedFileEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let parentPath: String
    public let fileExtension: String
    public let isDirectory: Bool
    public let isHidden: Bool
    public let sizeBytes: Int64
    public let modifiedAt: TimeInterval
    public let createdAt: TimeInterval
    public let pinyinFull: String
    public let pinyinInitials: String
    public let nameSearchMask: UInt64

    private enum CodingKeys: String, CodingKey {
        case path
        case name
        case parentPath
        case fileExtension
        case isDirectory
        case isHidden
        case sizeBytes
        case modifiedAt
        case createdAt
        case pinyinFull
        case pinyinInitials
    }

    public init(
        path: String,
        name: String? = nil,
        parentPath: String? = nil,
        fileExtension: String? = nil,
        isDirectory: Bool,
        isHidden: Bool? = nil,
        sizeBytes: Int64 = 0,
        modifiedAt: TimeInterval = 0,
        createdAt: TimeInterval = 0,
        pinyinFull: String? = nil,
        pinyinInitials: String? = nil
    ) {
        let url = URL(fileURLWithPath: path)
        let resolvedName = name ?? url.lastPathComponent
        let resolvedPF = pinyinFull ?? PinyinEngine.shared.fullPinyin(of: resolvedName)
        let resolvedPI = pinyinInitials ?? PinyinEngine.shared.initials(of: resolvedName)
        self.path = path
        self.name = resolvedName
        self.parentPath = parentPath ?? url.deletingLastPathComponent().path
        self.fileExtension = fileExtension ?? (isDirectory ? "" : url.pathExtension.lowercased())
        self.isDirectory = isDirectory
        self.isHidden = isHidden ?? resolvedName.hasPrefix(".")
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.createdAt = createdAt
        self.pinyinFull = resolvedPF
        self.pinyinInitials = resolvedPI
        self.nameSearchMask = PinyinEngine.shared.nameSearchBitmask(
            name: resolvedName,
            pinyinFull: resolvedPF,
            pinyinInitials: resolvedPI
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let path = try c.decode(String.self, forKey: .path)
        let name = try c.decode(String.self, forKey: .name)
        let parentPath = try c.decode(String.self, forKey: .parentPath)
        let fileExtension = try c.decode(String.self, forKey: .fileExtension)
        let isDirectory = try c.decode(Bool.self, forKey: .isDirectory)
        let isHidden = try c.decode(Bool.self, forKey: .isHidden)
        let sizeBytes = try c.decode(Int64.self, forKey: .sizeBytes)
        let modifiedAt = try c.decode(TimeInterval.self, forKey: .modifiedAt)
        let createdAt = try c.decode(TimeInterval.self, forKey: .createdAt)
        let pinyinFull = try c.decode(String.self, forKey: .pinyinFull)
        let pinyinInitials = try c.decode(String.self, forKey: .pinyinInitials)
        self.init(
            path: path,
            name: name,
            parentPath: parentPath,
            fileExtension: fileExtension,
            isDirectory: isDirectory,
            isHidden: isHidden,
            sizeBytes: sizeBytes,
            modifiedAt: modifiedAt,
            createdAt: createdAt,
            pinyinFull: pinyinFull,
            pinyinInitials: pinyinInitials
        )
    }
}

/// Diagnostic snapshot exposed in Settings > Search > File Index Check.
public struct IndexDiagnostics: Codable, Hashable, Sendable {
    public let indexedPaths: [String]
    public let totalCount: Int
    public let fileCount: Int
    public let folderCount: Int
    public let lastDurationMs: Double
    public let lastIndexedAt: Date?
    public let warnsLargeIndex: Bool

    public init(
        indexedPaths: [String],
        totalCount: Int,
        fileCount: Int,
        folderCount: Int,
        lastDurationMs: Double,
        lastIndexedAt: Date?
    ) {
        self.indexedPaths = indexedPaths
        self.totalCount = totalCount
        self.fileCount = fileCount
        self.folderCount = folderCount
        self.lastDurationMs = lastDurationMs
        self.lastIndexedAt = lastIndexedAt
        self.warnsLargeIndex = totalCount > 500_000
    }
}

/// Evaluates all 3 Oribar exclusion rules: path, suffix, and folder name.
public struct SearchExclusionEvaluator: Sendable {
    public let expandedExclusionPaths: [String]
    public let excludedFolderNames: Set<String>
    public let excludedSuffixes: [String]

    public init(
        exclusionPaths: [String],
        excludedFolderNames: Set<String>,
        excludedSuffixes: [String]
    ) {
        var expanded: [String] = []
        for raw in exclusionPaths where !raw.isEmpty {
            let tildeExpanded = (raw as NSString).expandingTildeInPath
            let trimmed = tildeExpanded.hasSuffix("/") && tildeExpanded.count > 1 ? String(tildeExpanded.dropLast()) : tildeExpanded
            expanded.append(trimmed)
            let resolved = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath().path
            if resolved != trimmed {
                expanded.append(resolved)
            }
        }
        self.expandedExclusionPaths = expanded
        self.excludedFolderNames = excludedFolderNames
        self.excludedSuffixes = excludedSuffixes.map { $0.lowercased() }
    }

    public func isExcluded(path: String, name: String, isDirectory: Bool) -> Bool {
        if isDirectory && excludedFolderNames.contains(name) {
            return true
        }
        if !excludedSuffixes.isEmpty {
            let nameUTF8 = name.utf8
            let nameIsASCII = nameUTF8.allSatisfy { $0 < 128 }
            var cachedLowerName: String?
            for suffix in excludedSuffixes where !suffix.isEmpty {
                let sUTF8 = suffix.utf8
                if nameIsASCII && sUTF8.allSatisfy({ $0 < 128 }) {
                    guard nameUTF8.count >= sUTF8.count else { continue }
                    var ni = nameUTF8.index(nameUTF8.endIndex, offsetBy: -sUTF8.count)
                    var si = sUTF8.startIndex
                    var matched = true
                    while si < sUTF8.endIndex {
                        let nb = nameUTF8[ni]
                        let lnb = (nb >= 65 && nb <= 90) ? (nb + 32) : nb
                        if lnb != sUTF8[si] {
                            matched = false
                            break
                        }
                        ni = nameUTF8.index(after: ni)
                        si = sUTF8.index(after: si)
                    }
                    if matched { return true }
                } else {
                    let lowerName = cachedLowerName ?? name.lowercased()
                    cachedLowerName = lowerName
                    if lowerName.hasSuffix(suffix) {
                        return true
                    }
                }
            }
        }
        if !expandedExclusionPaths.isEmpty {
            for excl in expandedExclusionPaths where !excl.isEmpty {
                if path == excl || path.hasPrefix(excl + "/") {
                    return true
                }
            }
            let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            if resolvedPath != path {
                for excl in expandedExclusionPaths where !excl.isEmpty {
                    if resolvedPath == excl || resolvedPath.hasPrefix(excl + "/") {
                        return true
                    }
                }
            }
        }
        return false
    }
}

/// Proprietary local file index engine with SQLite persistence, FSEvents watching,
/// WeChat/Parallels path discovery, and <15ms in-memory search.
public final class FileIndexEngine: @unchecked Sendable {
    private let store: SQLiteStore?
    private let lock = NSLock()
    private var entriesByPath: [String: IndexedFileEntry] = [:]
    private var orderedEntries: [IndexedFileEntry] = []
    private var uniqueParentPaths: [String] = []
    private var orderedParentIDs: [Int32] = []
    private var orderedEntriesDirty = false
    private var lastDiagnostics = IndexDiagnostics(
        indexedPaths: [],
        totalCount: 0,
        fileCount: 0,
        folderCount: 0,
        lastDurationMs: 0,
        lastIndexedAt: nil
    )

    private var fsEventStream: FSEventStreamRef?
    private let fsEventQueue = DispatchQueue(label: "io.oribar.search.fsevents", qos: .utility)

    public static func hasHiddenPathComponent(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    public init(store: SQLiteStore? = nil, eagerLoad: Bool = true) {
        self.store = store
        if let store {
            try? Self.createSchema(in: store)
            if eagerLoad {
                loadFromSQLite()
            }
        }
    }

    deinit {
        stopWatching()
    }

    private static func createSchema(in store: SQLiteStore) throws {
        try store.execute("""
            CREATE TABLE IF NOT EXISTS search_index (
                path TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                parent_path TEXT NOT NULL,
                file_extension TEXT NOT NULL,
                is_directory INTEGER NOT NULL,
                is_hidden INTEGER NOT NULL,
                size_bytes INTEGER NOT NULL,
                modified_at REAL NOT NULL,
                created_at REAL NOT NULL,
                pinyin_full TEXT NOT NULL,
                pinyin_initials TEXT NOT NULL
            );
            """)
        try store.execute("CREATE INDEX IF NOT EXISTS idx_search_name ON search_index(name);")
        try store.execute("CREATE INDEX IF NOT EXISTS idx_search_ext ON search_index(file_extension);")
    }

    public func loadFromSQLite() {
        guard let store,
              let rows = try? store.query("""
                  SELECT path, name, parent_path, file_extension, is_directory, is_hidden,
                         size_bytes, modified_at, created_at, pinyin_full, pinyin_initials
                  FROM search_index;
                  """) else {
            return
        }
        var map: [String: IndexedFileEntry] = [:]
        map.reserveCapacity(rows.count)
        var list: [IndexedFileEntry] = []
        list.reserveCapacity(rows.count)
        var files = 0
        var folders = 0
        for row in rows {
            guard let path = row.text("path"), let name = row.text("name") else { continue }
            let isDir = (row.int("is_directory") ?? 0) != 0
            if isDir { folders += 1 } else { files += 1 }
            let entry = IndexedFileEntry(
                path: path,
                name: name,
                parentPath: row.text("parent_path"),
                fileExtension: row.text("file_extension"),
                isDirectory: isDir,
                isHidden: ((row.int("is_hidden") ?? 0) != 0) || Self.hasHiddenPathComponent(path),
                sizeBytes: row.int("size_bytes") ?? 0,
                modifiedAt: row.double("modified_at") ?? 0,
                createdAt: row.double("created_at") ?? 0,
                pinyinFull: row.text("pinyin_full"),
                pinyinInitials: row.text("pinyin_initials")
            )
            map[path] = entry
            list.append(entry)
        }
        let (uniqParents, parentIDs) = Self.buildParentDirectoryMap(for: list)
        lock.lock()
        entriesByPath = map
        orderedEntries = list
        uniqueParentPaths = uniqParents
        orderedParentIDs = parentIDs
        orderedEntriesDirty = false
        lastDiagnostics = IndexDiagnostics(
            indexedPaths: lastDiagnostics.indexedPaths,
            totalCount: list.count,
            fileCount: files,
            folderCount: folders,
            lastDurationMs: lastDiagnostics.lastDurationMs,
            lastIndexedAt: lastDiagnostics.lastIndexedAt
        )
        lock.unlock()
    }

    /// Concurrently crawls `paths`, applies all 3 exclusion rules, updates memory cache, and persists to SQLite.
    @discardableResult
    public func rebuildIndex(
        paths: [String],
        exclusionPaths: [String] = [],
        excludedFolderNames: Set<String> = ["node_modules", ".git", ".build"],
        excludedSuffixes: [String] = [".noindex"],
        includeHidden: Bool = false,
        maxDepthPerRoot: Int = 6,
        maxEntriesTotal: Int = 150_000
    ) async -> IndexDiagnostics {
        let startTime = DispatchTime.now()
        let expandedPaths = paths.map { ($0 as NSString).expandingTildeInPath }
        let exclusions = SearchExclusionEvaluator(
            exclusionPaths: exclusionPaths,
            excludedFolderNames: excludedFolderNames,
            excludedSuffixes: excludedSuffixes
        )

        let crawled: [IndexedFileEntry] = await withTaskGroup(of: [IndexedFileEntry].self) { group in
            for root in expandedPaths {
                group.addTask {
                    Self.crawlDirectory(
                        rootPath: root,
                        exclusions: exclusions,
                        includeHidden: includeHidden,
                        maxDepth: maxDepthPerRoot,
                        maxEntries: maxEntriesTotal
                    )
                }
            }
            var combined: [IndexedFileEntry] = []
            for await batch in group {
                combined.append(contentsOf: batch)
                if combined.count >= maxEntriesTotal { break }
            }
            return combined
        }

        var map: [String: IndexedFileEntry] = [:]
        map.reserveCapacity(crawled.count)
        var files = 0
        var folders = 0
        for entry in crawled {
            if map[entry.path] == nil {
                map[entry.path] = entry
                if entry.isDirectory { folders += 1 } else { files += 1 }
            }
        }
        let deduped = Array(map.values)

        let elapsedNs = DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds
        let durationMs = Double(elapsedNs) / 1_000_000.0
        let diag = IndexDiagnostics(
            indexedPaths: expandedPaths,
            totalCount: deduped.count,
            fileCount: files,
            folderCount: folders,
            lastDurationMs: durationMs,
            lastIndexedAt: Date()
        )

        commitIndex(map: map, deduped: deduped, diag: diag)

        persistEntriesToSQLite(deduped)
        return diag
    }

    private func commitIndex(map: [String: IndexedFileEntry], deduped: [IndexedFileEntry], diag: IndexDiagnostics) {
        let (uniqParents, parentIDs) = Self.buildParentDirectoryMap(for: deduped)
        lock.lock()
        entriesByPath = map
        orderedEntries = deduped
        uniqueParentPaths = uniqParents
        orderedParentIDs = parentIDs
        orderedEntriesDirty = false
        lastDiagnostics = diag
        lock.unlock()
    }

    public func upsertEntry(_ entry: IndexedFileEntry) {
        upsertEntriesBatch([entry])
    }

    public func upsertEntriesBatch(_ entries: [IndexedFileEntry]) {
        guard !entries.isEmpty else { return }
        lock.lock()
        for entry in entries {
            entriesByPath[entry.path] = entry
        }
        orderedEntriesDirty = true
        lock.unlock()

        guard let store else { return }
        let sql = """
            INSERT INTO search_index (
                path, name, parent_path, file_extension, is_directory, is_hidden,
                size_bytes, modified_at, created_at, pinyin_full, pinyin_initials
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(path) DO UPDATE SET
                name = excluded.name,
                parent_path = excluded.parent_path,
                file_extension = excluded.file_extension,
                is_directory = excluded.is_directory,
                is_hidden = excluded.is_hidden,
                size_bytes = excluded.size_bytes,
                modified_at = excluded.modified_at,
                created_at = excluded.created_at,
                pinyin_full = excluded.pinyin_full,
                pinyin_initials = excluded.pinyin_initials;
            """
        let batches = entries.map { Self.sqlParameters(for: $0) }
        try? store.inTransaction {
            try store.executeBatch(sql, parameterBatches: batches)
        }
    }

    public func removeEntry(atPath path: String) {
        removeEntriesBatch(atPaths: [path])
    }

    public func removeEntriesBatch(atPaths paths: [String]) {
        guard !paths.isEmpty else { return }
        lock.lock()
        for path in paths {
            if entriesByPath.removeValue(forKey: path) != nil {
                orderedEntriesDirty = true
            }
        }
        lock.unlock()

        guard let store else { return }
        let batches = paths.map { [SQLiteValue.text($0)] }
        try? store.inTransaction {
            try store.executeBatch("DELETE FROM search_index WHERE path = ?;", parameterBatches: batches)
        }
    }

    public func diagnostics() -> IndexDiagnostics {
        lock.lock()
        defer { lock.unlock() }
        return lastDiagnostics
    }

    private static func buildParentDirectoryMap(for entries: [IndexedFileEntry]) -> ([String], [Int32]) {
        var unique: [String] = []
        var idByPath: [String: Int32] = [:]
        var ids: [Int32] = []
        unique.reserveCapacity(min(entries.count, 1024))
        idByPath.reserveCapacity(min(entries.count, 1024))
        ids.reserveCapacity(entries.count)

        for entry in entries {
            if let existing = idByPath[entry.parentPath] {
                ids.append(existing)
            } else {
                let newID = Int32(unique.count)
                unique.append(entry.parentPath)
                idByPath[entry.parentPath] = newID
                ids.append(newID)
            }
        }
        return (unique, ids)
    }

    private func rebuildOrderedSnapshotLocked() {
        guard orderedEntriesDirty else { return }
        let list = Array(entriesByPath.values)
        let (uniqParents, parentIDs) = Self.buildParentDirectoryMap(for: list)
        orderedEntries = list
        uniqueParentPaths = uniqParents
        orderedParentIDs = parentIDs
        orderedEntriesDirty = false
    }

    public func snapshotEntries() -> [IndexedFileEntry] {
        lock.lock()
        defer { lock.unlock() }
        rebuildOrderedSnapshotLocked()
        return orderedEntries
    }

    public func snapshotForSearch() -> (entries: [IndexedFileEntry], uniqueParentPaths: [String], parentIDs: [Int32]) {
        lock.lock()
        defer { lock.unlock() }
        rebuildOrderedSnapshotLocked()
        return (orderedEntries, uniqueParentPaths, orderedParentIDs)
    }

    // MARK: - FSEvents Real-Time Incremental Watcher

    public func startWatching(
        paths: [String],
        exclusionPaths: [String] = [],
        excludedFolderNames: Set<String> = ["node_modules", ".git", ".build"],
        excludedSuffixes: [String] = [".noindex"]
    ) {
        stopWatching()
        let expanded = paths.map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard !expanded.isEmpty else { return }

        let contextBox = FSEventWatcherContext(
            engine: self,
            exclusions: SearchExclusionEvaluator(
                exclusionPaths: exclusionPaths,
                excludedFolderNames: excludedFolderNames,
                excludedSuffixes: excludedSuffixes
            )
        )
        let unmanaged = Unmanaged.passRetained(contextBox)

        var fsContext = FSEventStreamContext(
            version: 0,
            info: unmanaged.toOpaque(),
            retain: nil,
            release: releaseFSEventWatcherContext,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        if let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fileIndexFSEventCallback,
            &fsContext,
            expanded as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) {
            FSEventStreamSetDispatchQueue(stream, fsEventQueue)
            FSEventStreamStart(stream)
            lock.lock()
            fsEventStream = stream
            lock.unlock()
        } else {
            unmanaged.release()
        }
    }

    public func stopWatching() {
        lock.lock()
        let stream = fsEventStream
        fsEventStream = nil
        lock.unlock()

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    // MARK: - WeChat & Parallels Path Discovery

    public static func discoverParallelsPaths(homeDirectory: String = NSHomeDirectory()) -> [String] {
        let candidates = [
            "\(homeDirectory)/Applications (Parallels)",
            "\(homeDirectory)/Parallels"
        ]
        return candidates.filter { FileManager.default.fileExists(atPath: $0) }
    }

    public static func discoverWeChatCachePaths(homeDirectory: String = NSHomeDirectory()) -> [String] {
        let roots = [
            "\(homeDirectory)/Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat",
            "\(homeDirectory)/Library/Containers/com.tencent.WeWorkMac/Data/Library/Application Support/WXWork"
        ]
        var found: [String] = []
        let fm = FileManager.default
        for root in roots {
            guard fm.fileExists(atPath: root),
                  let enumerator = fm.enumerator(
                      at: URL(fileURLWithPath: root),
                      includingPropertiesForKeys: [.isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }
            while let url = enumerator.nextObject() as? URL {
                if url.lastPathComponent == "MessageTemp" {
                    found.append(url.path)
                    enumerator.skipDescendants()
                } else if enumerator.level > 5 {
                    enumerator.skipDescendants()
                }
            }
        }
        return found
    }

    // MARK: - Internal Crawl & SQLite Helpers

    private static func crawlDirectory(
        rootPath: String,
        exclusions: SearchExclusionEvaluator,
        includeHidden: Bool,
        maxDepth: Int,
        maxEntries: Int
    ) -> [IndexedFileEntry] {
        let fm = FileManager.default
        var rootIsDir: ObjCBool = false
        guard fm.fileExists(atPath: rootPath, isDirectory: &rootIsDir), rootIsDir.boolValue else {
            return []
        }

        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isHiddenKey,
            .fileSizeKey, .contentModificationDateKey, .creationDateKey
        ]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden {
            options.insert(.skipsHiddenFiles)
        }

        guard let enumerator = fm.enumerator(
            at: URL(fileURLWithPath: rootPath),
            includingPropertiesForKeys: keys,
            options: options
        ) else {
            return []
        }

        // Default system Library skip when indexing ~/ directly (still allow explicitly added CloudStorage/Mobile Documents)
        let isUserHomeRoot = (rootPath == NSHomeDirectory())
        var entries: [IndexedFileEntry] = []

        while let url = enumerator.nextObject() as? URL {
            if entries.count >= maxEntries { break }
            let depth = enumerator.level
            let name = url.lastPathComponent
            let vals = try? url.resourceValues(forKeys: Set(keys))
            let isPackage = vals?.isPackage ?? false
            let isDir = (vals?.isDirectory ?? false) && !isPackage

            if isUserHomeRoot && depth == 1 && name == "Library" && isDir {
                enumerator.skipDescendants()
                continue
            }

            if !includeHidden && (name.hasPrefix(".") || (vals?.isHidden ?? false) || Self.hasHiddenPathComponent(url.path)) {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            if exclusions.isExcluded(path: url.path, name: name, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            if depth > maxDepth {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            let entry = IndexedFileEntry(
                path: url.path,
                name: name,
                parentPath: url.deletingLastPathComponent().path,
                fileExtension: isDir ? "" : url.pathExtension.lowercased(),
                isDirectory: isDir,
                isHidden: (vals?.isHidden ?? false) || name.hasPrefix(".") || Self.hasHiddenPathComponent(url.path),
                sizeBytes: Int64(vals?.fileSize ?? 0),
                modifiedAt: vals?.contentModificationDate?.timeIntervalSince1970 ?? 0,
                createdAt: vals?.creationDate?.timeIntervalSince1970 ?? 0
            )
            entries.append(entry)
        }

        return entries
    }

    fileprivate static func makeEntry(at url: URL, isDirectory: Bool) -> IndexedFileEntry? {
        let vals = try? url.resourceValues(forKeys: [
            .isPackageKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey
        ])
        let actualDir = isDirectory && !(vals?.isPackage ?? false)
        return IndexedFileEntry(
            path: url.path,
            name: url.lastPathComponent,
            parentPath: url.deletingLastPathComponent().path,
            fileExtension: actualDir ? "" : url.pathExtension.lowercased(),
            isDirectory: actualDir,
            isHidden: (vals?.isHidden ?? false) || url.lastPathComponent.hasPrefix(".") || hasHiddenPathComponent(url.path),
            sizeBytes: Int64(vals?.fileSize ?? 0),
            modifiedAt: vals?.contentModificationDate?.timeIntervalSince1970 ?? 0,
            createdAt: vals?.creationDate?.timeIntervalSince1970 ?? 0
        )
    }

    private static func sqlParameters(for entry: IndexedFileEntry) -> [SQLiteValue] {
        [
            .text(entry.path),
            .text(entry.name),
            .text(entry.parentPath),
            .text(entry.fileExtension),
            .int(entry.isDirectory ? 1 : 0),
            .int(entry.isHidden ? 1 : 0),
            .int(entry.sizeBytes),
            .double(entry.modifiedAt),
            .double(entry.createdAt),
            .text(entry.pinyinFull),
            .text(entry.pinyinInitials)
        ]
    }

    private func persistEntriesToSQLite(_ entries: [IndexedFileEntry]) {
        guard let store else { return }
        try? store.inTransaction {
            try store.execute("DELETE FROM search_index;")
        }
        let insertSQL = """
            INSERT OR REPLACE INTO search_index (
                path, name, parent_path, file_extension, is_directory, is_hidden,
                size_bytes, modified_at, created_at, pinyin_full, pinyin_initials
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        let chunkSize = 2000
        var start = 0
        while start < entries.count {
            let end = min(start + chunkSize, entries.count)
            let batches = entries[start..<end].map { Self.sqlParameters(for: $0) }
            try? store.inTransaction {
                try store.executeBatch(insertSQL, parameterBatches: batches)
            }
            start = end
        }
    }
}

private final class FSEventWatcherContext {
    weak var engine: FileIndexEngine?
    let exclusions: SearchExclusionEvaluator

    init(engine: FileIndexEngine, exclusions: SearchExclusionEvaluator) {
        self.engine = engine
        self.exclusions = exclusions
    }
}

private func releaseFSEventWatcherContext(_ ptr: UnsafeRawPointer?) {
    guard let ptr else { return }
    Unmanaged<FSEventWatcherContext>.fromOpaque(ptr).release()
}

private func fileIndexFSEventCallback(
    _: ConstFSEventStreamRef,
    _ clientCallBackInfo: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _: UnsafePointer<FSEventStreamEventFlags>,
    _: UnsafePointer<FSEventStreamEventId>
) {
    guard let info = clientCallBackInfo else { return }
    let ctx = Unmanaged<FSEventWatcherContext>.fromOpaque(info).takeUnretainedValue()
    guard let engine = ctx.engine,
          let pathArray = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else {
        return
    }

    var upserts: [IndexedFileEntry] = []
    var removals: [String] = []
    for idx in 0..<min(numEvents, pathArray.count) {
        let rawPath = pathArray[idx]
        let cleaned = rawPath.hasSuffix("/") && rawPath.count > 1 ? String(rawPath.dropLast()) : rawPath
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: cleaned, isDirectory: &isDir) {
            let url = URL(fileURLWithPath: cleaned)
            if !ctx.exclusions.isExcluded(path: cleaned, name: url.lastPathComponent, isDirectory: isDir.boolValue) {
                if let entry = FileIndexEngine.makeEntry(at: url, isDirectory: isDir.boolValue) {
                    upserts.append(entry)
                }
            }
        } else {
            removals.append(cleaned)
        }
    }
    engine.upsertEntriesBatch(upserts)
    engine.removeEntriesBatch(atPaths: removals)
}

// MARK: - Spotlight MDQuery Fallback & Full-Text Search

/// Runs Spotlight `MDQuery` (`NSMetadataQuery`) searches with timeout and local text-content fallback.
public final class SpotlightSearchEngine: @unchecked Sendable {
    public init() {}

    public func searchFullText(
        term: String,
        scopes: [String] = [],
        indexedEntries: [IndexedFileEntry] = [],
        limit: Int = 40,
        timeoutSeconds: TimeInterval = 0.8
    ) async -> [IndexedFileEntry] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        async let mdMatches = runMDQuery(term: trimmed, scopes: scopes, limit: limit, timeoutSeconds: timeoutSeconds)
        let localMatches = searchLocalTextFiles(term: trimmed, entries: indexedEntries, limit: limit)

        let spotlightResults = await mdMatches
        var seen = Set<String>()
        var combined: [IndexedFileEntry] = []
        for entry in spotlightResults + localMatches {
            if !seen.contains(entry.path) {
                seen.insert(entry.path)
                combined.append(entry)
                if combined.count >= limit { break }
            }
        }
        return combined
    }

    private func runMDQuery(
        term: String,
        scopes: [String],
        limit: Int,
        timeoutSeconds: TimeInterval
    ) async -> [IndexedFileEntry] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let escaped = term.replacingOccurrences(of: "\"", with: "\\\"")
                let queryString = "kMDItemTextContent == \"*\(escaped)*\"cd || kMDItemDisplayName == \"*\(escaped)*\"cd"
                guard let mdQuery = MDQueryCreate(kCFAllocatorDefault, queryString as CFString, nil, nil) else {
                    continuation.resume(returning: [])
                    return
                }
                if !scopes.isEmpty {
                    let expanded = scopes.map { ($0 as NSString).expandingTildeInPath }
                    MDQuerySetSearchScope(mdQuery, expanded as CFArray, 0)
                }
                MDQuerySetMaxCount(mdQuery, CFIndex(limit))

                let started = MDQueryExecute(mdQuery, CFOptionFlags(kMDQueryWantsUpdates.rawValue))
                guard started else {
                    continuation.resume(returning: [])
                    return
                }

                let deadline = Date().addingTimeInterval(timeoutSeconds)
                while MDQueryIsGatheringComplete(mdQuery) == false && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.03)
                }
                MDQueryStop(mdQuery)

                let count = min(limit, MDQueryGetResultCount(mdQuery))
                var out: [IndexedFileEntry] = []
                out.reserveCapacity(count)
                for idx in 0..<count {
                    guard let rawPtr = MDQueryGetResultAtIndex(mdQuery, idx) else { continue }
                    let item = Unmanaged<MDItem>.fromOpaque(rawPtr).takeUnretainedValue()
                    guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
                        out.append(IndexedFileEntry(path: path, isDirectory: isDir.boolValue))
                    }
                }
                continuation.resume(returning: out)
            }
        }
    }

    /// Scans indexed plain-text/code/markdown files for `term` when Spotlight index is absent or lagging.
    public func searchLocalTextFiles(
        term: String,
        entries: [IndexedFileEntry],
        limit: Int = 40
    ) -> [IndexedFileEntry] {
        let textExts = Set(PreviewContentBuilder.sourceCodeLanguages.keys)
            .union(PreviewContentBuilder.markdownExtensions)
        var matches: [IndexedFileEntry] = []

        for entry in entries where !entry.isDirectory {
            guard textExts.contains(entry.fileExtension), entry.sizeBytes <= 512_000 else { continue }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: entry.path), options: [.mappedIfSafe]),
                  let text = String(data: data, encoding: .utf8) else {
                continue
            }
            if text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                matches.append(entry)
                if matches.count >= limit { break }
            }
        }
        return matches
    }
}

// MARK: - Finder ⌘X Cut & Move Helper

public enum FinderCutMoveError: Error, LocalizedError, Equatable {
    case sourceMissing(String)
    case cannotMoveIntoSelf(source: String, destination: String)
    case partialMoveFailure(moved: [URL], underlyingMessage: String)

    public var errorDescription: String? {
        switch self {
        case .sourceMissing(let path):
            return "Source item does not exist: \(path)"
        case .cannotMoveIntoSelf(let source, let dest):
            return "Cannot move directory '\(source)' into itself or subdirectory '\(dest)'"
        case .partialMoveFailure(let moved, let msg):
            return "Moved \(moved.count) item(s) before error: \(msg)"
        }
    }
}

/// Manages Finder `⌘X` cut-and-move state using `NSPasteboard` and safe `FileManager` moves.
public final class FinderCutMoveHelper: @unchecked Sendable {
    public static let shared = FinderCutMoveHelper()
    public static let cutMarkerPasteboardType = NSPasteboard.PasteboardType("io.oribar.finder.cut")

    private let pasteboard: NSPasteboard
    private let lock = NSLock()
    private var stagedCutURLs: [URL] = []
    private var stagedPasteboardChangeCount: Int?

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public func stageCut(urls: [URL], writeToPasteboard: Bool = true) {
        var recordedChangeCount: Int?
        if writeToPasteboard {
            pasteboard.clearContents()
            pasteboard.writeObjects(urls as [NSURL])
            if let encoded = try? JSONEncoder().encode(urls.map { $0.path }) {
                pasteboard.setData(encoded, forType: Self.cutMarkerPasteboardType)
            }
            recordedChangeCount = pasteboard.changeCount
        }
        lock.lock()
        stagedCutURLs = urls
        stagedPasteboardChangeCount = recordedChangeCount
        lock.unlock()
    }

    public func currentStagedCutURLs(readFromPasteboardIfEmpty: Bool = true) -> [URL] {
        lock.lock()
        let current = stagedCutURLs
        let expectedChangeCount = stagedPasteboardChangeCount
        lock.unlock()
        if !current.isEmpty {
            return current
        }
        // Only trust the pasteboard cut marker if its changeCount matches our own `stageCut` write.
        if readFromPasteboardIfEmpty,
           let expectedChangeCount,
           pasteboard.changeCount == expectedChangeCount,
           let data = pasteboard.data(forType: Self.cutMarkerPasteboardType),
           let paths = try? JSONDecoder().decode([String].self, from: data) {
            return paths.map { URL(fileURLWithPath: $0) }
        }
        return []
    }

    public func clearStagedCut(clearPasteboardMarker: Bool = true) {
        lock.lock()
        let expectedChangeCount = stagedPasteboardChangeCount
        stagedCutURLs.removeAll()
        stagedPasteboardChangeCount = nil
        lock.unlock()
        if clearPasteboardMarker,
           let expectedChangeCount,
           pasteboard.changeCount == expectedChangeCount {
            pasteboard.clearContents()
        }
    }

    /// Moves all staged cut URLs into `destinationDirectory`, returning the moved destination URLs.
    @discardableResult
    public func pasteMoveCutItems(to destinationDirectory: URL) throws -> [URL] {
        let sources = currentStagedCutURLs()
        guard !sources.isEmpty else { return [] }
        do {
            let moved = try Self.moveItems(sources, toDirectory: destinationDirectory)
            clearStagedCut()
            return moved
        } catch let FinderCutMoveError.partialMoveFailure(moved, underlyingMessage) {
            let movedFilenames = Set(moved.map(\.lastPathComponent))
            lock.lock()
            stagedCutURLs.removeAll { movedFilenames.contains($0.lastPathComponent) }
            lock.unlock()
            throw FinderCutMoveError.partialMoveFailure(moved: moved, underlyingMessage: underlyingMessage)
        }
    }

    public static func validateMoveSources(_ sources: [URL], toDirectory destinationDirectory: URL) throws {
        let fm = FileManager.default
        let destStd = destinationDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        for src in sources {
            let srcStd = src.standardizedFileURL.resolvingSymlinksInPath().path
            guard fm.fileExists(atPath: srcStd) else {
                throw FinderCutMoveError.sourceMissing(src.path)
            }
            if destStd == srcStd || destStd.hasPrefix(srcStd + "/") {
                throw FinderCutMoveError.cannotMoveIntoSelf(source: src.path, destination: destinationDirectory.path)
            }
        }
    }

    public static func moveItems(_ sources: [URL], toDirectory destinationDirectory: URL) throws -> [URL] {
        try validateMoveSources(sources, toDirectory: destinationDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        var moved: [URL] = []
        for src in sources {
            let dest = uniqueDestinationURL(forFileName: src.lastPathComponent, in: destinationDirectory)
            do {
                try fm.moveItem(at: src, to: dest)
                moved.append(dest)
            } catch {
                if moved.isEmpty {
                    throw error
                }
                throw FinderCutMoveError.partialMoveFailure(moved: moved, underlyingMessage: error.localizedDescription)
            }
        }
        return moved
    }

    public static func copyItems(_ sources: [URL], toDirectory destinationDirectory: URL) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        var copied: [URL] = []
        for src in sources {
            let dest = uniqueDestinationURL(forFileName: src.lastPathComponent, in: destinationDirectory)
            try fm.copyItem(at: src, to: dest)
            copied.append(dest)
        }
        return copied
    }

    public static func uniqueDestinationURL(forFileName name: String, in directory: URL) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(name)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 2
        while true {
            let nextName = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            let nextURL = directory.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            counter += 1
        }
    }
}

// MARK: - Local File & Document Search Provider

/// Searches indexed local files & folders with Pinyin, exclusion rules, `,` folder filter,
/// `.` hidden dotfiles, `'` Spotlight full-text fallback, and rich `PreviewContent`.
public final class LocalFileSearchProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.files"
    public let displayName = "Local Files & Folders"
    public let supportedCategories: [SearchCategory] = [.file, .folder]
    public let supportsExtensionMode = true

    public let indexEngine: FileIndexEngine
    public let spotlightEngine: SpotlightSearchEngine
    private let settingsStore: SettingsStore
    private let cutHelper: FinderCutMoveHelper

    public init(
        indexEngine: FileIndexEngine,
        spotlightEngine: SpotlightSearchEngine = SpotlightSearchEngine(),
        settingsStore: SettingsStore = .shared,
        cutHelper: FinderCutMoveHelper = .shared
    ) {
        self.indexEngine = indexEngine
        self.spotlightEngine = spotlightEngine
        self.settingsStore = settingsStore
        self.cutHelper = cutHelper
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        // Path navigation (`/` or `~`) is handled by `FileNavigationProvider`
        if query.isPathNavigation {
            return []
        }

        let spec = ParsedQuerySpec(query: query)
        if spec.pastedPath != nil || spec.pastedURL != nil {
            return []
        }

        let (entries, uniqueParentPaths, parentIDs) = indexEngine.snapshotForSearch()
        let exclusions = SearchExclusionEvaluator(
            exclusionPaths: context.exclusionPaths,
            excludedFolderNames: context.excludedFolderNames,
            excludedSuffixes: context.excludedSuffixes
        )

        // Full-text search (`'keyword`)
        if query.prefix == .fullText {
            guard !spec.isEmpty else { return [] }
            let fullTextTerm = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
            let hits = await spotlightEngine.searchFullText(
                term: fullTextTerm,
                scopes: context.fileSearchPaths,
                indexedEntries: entries,
                limit: context.maxResults
            )
            return hits
                .filter { !exclusions.isExcluded(path: $0.path, name: $0.name, isDirectory: $0.isDirectory) }
                .enumerated()
                .map { idx, entry in
                    makeSearchItem(from: entry, score: 850.0 - Double(idx), matchRanges: [])
                }
        }

        guard !spec.isEmpty, !entries.isEmpty else { return [] }

        let foldersOnly = (query.prefix == .foldersOnly)
        let includeHidden = (query.prefix == .hiddenFiles)
        let nowTs = Date().timeIntervalSince1970

        // Precompute lossless bitmasks per OR-branch and directory subtitle bits ONCE across unique directories.
        struct PrecheckTerm: Sendable {
            let termIndex: Int
            let raw: String
            let isASCII: Bool
            let mask: UInt64
        }
        struct ScoredCandidate: Sendable {
            let entry: IndexedFileEntry
            let score: Double
            let matchRanges: [MatchRange]
        }

        var uniqueTerms: [PrecheckTerm] = []
        var termIndexByRaw: [String: Int] = [:]
        var branchPrechecks: [[PrecheckTerm]] = []
        branchPrechecks.reserveCapacity(spec.orBranches.count)

        for branch in spec.orBranches {
            var terms: [PrecheckTerm] = []
            terms.reserveCapacity(branch.count)
            for rawTerm in branch {
                let t = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { continue }
                let idx: Int
                let item: PrecheckTerm
                if let existing = termIndexByRaw[t] {
                    idx = existing
                    item = uniqueTerms[idx]
                } else {
                    idx = uniqueTerms.count
                    let norm = PinyinEngine.shared.stripTones(t)
                    item = PrecheckTerm(
                        termIndex: idx,
                        raw: t,
                        isASCII: t.utf8.allSatisfy { $0 < 128 },
                        mask: PinyinEngine.queryRequiredBitmask(for: norm)
                    )
                    uniqueTerms.append(item)
                    termIndexByRaw[t] = idx
                }
                terms.append(item)
            }
            if !terms.isEmpty {
                branchPrechecks.append(terms)
            }
        }
        guard !branchPrechecks.isEmpty else { return [] }

        let canUsePrefilter = uniqueTerms.count <= 64
        let dirBitsByID: [UInt64] = uniqueParentPaths.map { parentPath in
            var bits: UInt64 = 0
            let subIsASCII = parentPath.utf8.allSatisfy { $0 < 128 }
            let checkPinyin = !subIsASCII || (!parentPath.hasPrefix("/") && parentPath.count <= 48)
            for uTerm in uniqueTerms where uTerm.termIndex < 64 {
                let hit: Bool
                if subIsASCII && uTerm.isASCII {
                    hit = PinyinEngine.asciiContainsCaseInsensitive(uTerm.raw, in: parentPath)
                        || (checkPinyin && PinyinEngine.shared.match(query: uTerm.raw, in: parentPath) != nil)
                } else {
                    hit = (parentPath.range(of: uTerm.raw, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
                        || ((PinyinEngine.shared.containsHanzi(parentPath) || checkPinyin) && PinyinEngine.shared.match(query: uTerm.raw, in: parentPath) != nil)
                }
                if hit {
                    bits |= (UInt64(1) << UInt64(uTerm.termIndex))
                }
            }
            return bits
        }
        let immutableBranches = branchPrechecks
        let anyDirMatched = dirBitsByID.contains { $0 != 0 }
        let singleTerm = (immutableBranches.count == 1 && immutableBranches[0].count == 1) ? immutableBranches[0][0] : nil
        let fuzzyPruneThreshold = (spec.extensionHint != nil) ? 780.0 : 600.0
        let maxResults = context.maxResults

        @Sendable
        func scanRange(start: Int, end: Int) -> [ScoredCandidate] {
            var localCandidates: [ScoredCandidate] = []
            localCandidates.reserveCapacity(min(maxResults, 64))
            var highScoreCount = 0

            for idx in start..<end {
                if ((idx - start) & 511) == 0, Task.isCancelled { return [] }
                let entry = entries[idx]
                if foldersOnly && !entry.isDirectory { continue }
                if !includeHidden && (entry.isHidden || FileIndexEngine.hasHiddenPathComponent(entry.path)) { continue }

                var dirMatched = false
                if canUsePrefilter {
                    let parentID = Int(parentIDs[idx])
                    if let single = singleTerm {
                        dirMatched = anyDirMatched && ((dirBitsByID[parentID] & 1) != 0)
                        if (entry.nameSearchMask & single.mask) != single.mask && !dirMatched {
                            continue
                        }
                    } else {
                        let dBits: UInt64 = anyDirMatched ? dirBitsByID[parentID] : 0
                        dirMatched = (dBits != 0)
                        let entryMask = entry.nameSearchMask
                        var anyBranchSurvived = false
                        for branch in immutableBranches {
                            var allTermsOK = true
                            for term in branch {
                                if (entryMask & term.mask) != term.mask && ((dBits >> UInt64(term.termIndex)) & 1) == 0 {
                                    allTermsOK = false
                                    break
                                }
                            }
                            if allTermsOK {
                                anyBranchSurvived = true
                                break
                            }
                        }
                        if !anyBranchSurvived {
                            continue
                        }
                    }
                } else {
                    dirMatched = true
                }

                if exclusions.isExcluded(path: entry.path, name: entry.name, isDirectory: entry.isDirectory) { continue }

                let allowFuzzy = highScoreCount < maxResults
                let entryHasNonASCII = (entry.nameSearchMask & PinyinEngine.nonASCIIBit) != 0
                guard let eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: entry.name,
                    subtitle: dirMatched ? entry.parentPath : "",
                    keywords: entry.fileExtension.isEmpty ? [] : [entry.fileExtension],
                    fileExtension: entry.fileExtension,
                    pinyinFull: entryHasNonASCII ? entry.pinyinFull : nil,
                    pinyinInitials: entryHasNonASCII ? entry.pinyinInitials : nil,
                    fuzzyEnabled: allowFuzzy
                ) else {
                    continue
                }

                let ageHours = max(0, (nowTs - entry.modifiedAt) / 3600.0)
                let recencyBonus = exp(-ageHours / 168.0) * 15.0
                let folderBonus = (entry.isDirectory && foldersOnly) ? 30.0 : 0.0
                let totalScore = eval.score + recencyBonus + folderBonus
                if totalScore >= fuzzyPruneThreshold {
                    highScoreCount += 1
                }

                localCandidates.append(ScoredCandidate(
                    entry: entry,
                    score: totalScore,
                    matchRanges: eval.matchRanges
                ))
            }

            if localCandidates.count > maxResults {
                localCandidates.sort { $0.score > $1.score }
                return Array(localCandidates.prefix(maxResults))
            }
            return localCandidates
        }

        let shardCount = min(8, max(1, entries.count / 4096))
        var mergedCandidates: [ScoredCandidate] = []

        if shardCount == 1 {
            mergedCandidates = scanRange(start: 0, end: entries.count)
        } else {
            let chunkSize = (entries.count + shardCount - 1) / shardCount
            mergedCandidates = await withTaskGroup(of: [ScoredCandidate].self) { group in
                var offset = 0
                while offset < entries.count {
                    let s = offset
                    let e = min(offset + chunkSize, entries.count)
                    group.addTask {
                        scanRange(start: s, end: e)
                    }
                    offset = e
                }
                var collected: [ScoredCandidate] = []
                collected.reserveCapacity(min(entries.count, maxResults * shardCount))
                for await part in group {
                    collected.append(contentsOf: part)
                }
                return collected
            }
        }

        if Task.isCancelled { return [] }
        mergedCandidates.sort { $0.score > $1.score }
        let topCandidates = mergedCandidates.prefix(maxResults)
        return topCandidates.map { c in
            makeSearchItem(from: c.entry, score: c.score, matchRanges: c.matchRanges)
        }
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        guard item.category == .folder, let folderPath = item.filePath else { return [] }
        let prefix = folderPath.hasSuffix("/") ? folderPath : (folderPath + "/")
        let subSpec = ParsedQuerySpec(query: SearchQuery(rawText: subQuery))

        var children = indexEngine.snapshotEntries().filter { entry in
            entry.path.hasPrefix(prefix) && entry.path != folderPath
        }

        // Fall back to recursive filesystem scan across all nested depths if directory wasn't pre-indexed
        if children.isEmpty {
            let url = URL(fileURLWithPath: folderPath)
            let exclusions = SearchExclusionEvaluator(
                exclusionPaths: context.exclusionPaths,
                excludedFolderNames: context.excludedFolderNames,
                excludedSuffixes: context.excludedSuffixes
            )
            if let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) {
                while let childURL = enumerator.nextObject() as? URL, children.count < 1000 {
                    let vals = try? childURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey])
                    let isDir = (vals?.isDirectory ?? false) && !(vals?.isPackage ?? false)
                    if exclusions.isExcluded(path: childURL.path, name: childURL.lastPathComponent, isDirectory: isDir) {
                        if isDir { enumerator.skipDescendants() }
                        continue
                    }
                    if enumerator.level > 6 {
                        if isDir { enumerator.skipDescendants() }
                        continue
                    }
                    children.append(IndexedFileEntry(
                        path: childURL.path,
                        isDirectory: isDir,
                        sizeBytes: Int64(vals?.fileSize ?? 0),
                        modifiedAt: vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
                    ))
                }
            }
        }

        var out: [SearchItem] = []
        for entry in children {
            if subSpec.isEmpty {
                out.append(makeSearchItem(from: entry, score: entry.isDirectory ? 600.0 : 500.0, matchRanges: []))
            } else if let eval = SearchQueryMatcher.evaluate(
                spec: subSpec,
                title: entry.name,
                subtitle: entry.parentPath,
                fileExtension: entry.fileExtension,
                pinyinFull: entry.pinyinFull,
                pinyinInitials: entry.pinyinInitials,
                fuzzyEnabled: true
            ) {
                out.append(makeSearchItem(from: entry, score: eval.score, matchRanges: eval.matchRanges))
            }
        }
        return out.sorted { $0.score > $1.score }
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        guard let path = item.filePath else {
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
        return try executeFileAction(action, path: path, item: item)
    }

    public func executeFileAction(_ action: ActionItem, path: String, item: SearchItem) throws -> ActionExecutionResult {
        let url = URL(fileURLWithPath: path)
        switch action.kind {
        case .open:
            _ = FileActionExecutor.openFile(at: path)
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .enterFolder:
            let navPath = path.hasSuffix("/") ? path : path + "/"
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                enteredExtensionMode: .fileNavigation(path: navPath),
                updatedQuery: navPath
            )

        case .copy:
            FileActionExecutor.copyFileToPasteboard(at: url)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(url.lastPathComponent)")

        case .showInFinder:
            FileActionExecutor.revealInFinder(path: path)
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .copyPath:
            let formatted = PathCopyFormat.posix.format(path: path)
            FileActionExecutor.copyToPasteboard(formatted)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied path: \(formatted)")

        case .copyMore:
            FileActionExecutor.copyToPasteboard(url.lastPathComponent)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(url.lastPathComponent)")

        case .cdToHere:
            let ok = FileActionExecutor.openInTerminal(directoryPath: path, terminal: settingsStore.snapshot.preferredTerminal)
            return ActionExecutionResult(shouldDismissLauncher: ok)

        case .getInfo:
            FileActionExecutor.showGetInfo(for: path)
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .airDrop:
            let ok = FileActionExecutor.shareViaAirDrop(path: path)
            return ActionExecutionResult(shouldDismissLauncher: ok)

        case .moveToTrash:
            _ = try FileActionExecutor.trashItem(at: path)
            indexEngine.removeEntry(atPath: path)
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Moved \(url.lastPathComponent) to Trash")

        case .openWith:
            _ = FileActionExecutor.openFile(at: path)
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .newDocument:
            let targetDir = item.category == .folder ? path : url.deletingLastPathComponent().path
            if let created = QuickNewDocumentService.createBlankDocument(inDirectory: targetDir, kind: .plainText) {
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Created \(created.lastPathComponent)")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        case .custom(let customID) where customID.hasPrefix("copyPath:"):
            let fmtRaw = String(customID.dropFirst("copyPath:".count))
            let fmt = PathCopyFormat(rawValue: fmtRaw) ?? .posix
            let formatted = fmt.format(path: path)
            FileActionExecutor.copyToPasteboard(formatted)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied path: \(formatted)")

        case .custom(let customID) where customID == "cutFile":
            cutHelper.stageCut(urls: [url])
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Cut \(url.lastPathComponent)")

        case .custom(let customID) where customID == "pasteMoveHere":
            let targetDir = item.category == .folder ? url : url.deletingLastPathComponent()
            let moved = try cutHelper.pasteMoveCutItems(to: targetDir)
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Moved \(moved.count) item(s)")

        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    public func makeSearchItem(
        from entry: IndexedFileEntry,
        score: Double,
        matchRanges: [MatchRange]
    ) -> SearchItem {
        let isImage = PreviewContentBuilder.imageExtensions.contains(entry.fileExtension)
        let preview = PreviewContentBuilder.buildPreview(
            forPath: entry.path,
            maxFolderDepth: 2,
            maxFolderNodes: 120
        )
        let actions = DockActionFactory.fileActions(
            isDirectory: entry.isDirectory,
            isImage: isImage,
            canNewDocumentInFolder: entry.isDirectory
        )
        return SearchItem(
            id: "file:\(entry.path)",
            title: entry.name,
            subtitle: PathCopyFormat.tilde.format(path: entry.parentPath),
            category: entry.isDirectory ? .folder : .file,
            iconName: entry.isDirectory ? "folder.fill" : "doc.fill",
            iconPath: entry.path,
            filePath: entry.path,
            keywords: entry.fileExtension.isEmpty ? [] : [entry.fileExtension],
            supportsSecondaryMode: entry.isDirectory,
            score: score,
            matchRanges: matchRanges,
            actions: actions,
            preview: preview,
            metadata: [
                "extension": entry.fileExtension,
                "sizeBytes": String(entry.sizeBytes),
                "isDirectory": entry.isDirectory ? "true" : "false"
            ]
        )
    }
}
