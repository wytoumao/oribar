import Foundation
import SQLite3

/// Parameter value bound to a `SQLiteStore` prepared statement.
public enum SQLiteValue: Sendable, Hashable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

/// Typed row dictionary returned by `SQLiteStore.query`.
public struct SQLiteRow: Sendable, Hashable {
    public let columns: [String: SQLiteValue]

    public init(columns: [String: SQLiteValue]) {
        self.columns = columns
    }

    public func text(_ column: String) -> String? {
        if case .text(let value) = columns[column] { return value }
        return nil
    }

    public func int(_ column: String) -> Int64? {
        if case .int(let value) = columns[column] { return value }
        return nil
    }

    public func double(_ column: String) -> Double? {
        if case .double(let value) = columns[column] { return value }
        if case .int(let value) = columns[column] { return Double(value) }
        return nil
    }

    public func blob(_ column: String) -> Data? {
        if case .blob(let value) = columns[column] { return value }
        return nil
    }
}

public enum SQLiteError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        case .stepFailed(let msg): return "SQLite step failed: \(msg)"
        case .executionFailed(let msg): return "SQLite execution failed: \(msg)"
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Clean, thread-safe native C `sqlite3` wrapper with WAL support, prepared statements,
/// transactions, and a built-in `keyvalue` store for lightweight persisted settings.
public final class SQLiteStore: @unchecked Sendable {
    public let databasePath: String
    public let databaseURL: URL
    private let lock = NSRecursiveLock()
    private var db: OpaquePointer?

    /// Opens or creates a SQLite database at `url`.
    public convenience init(url: URL, enableWAL: Bool = true) throws {
        try self.init(path: url.path, enableWAL: enableWAL)
    }

    /// Opens or creates a SQLite database at `path` (pass `":memory:"` for an isolated in-memory database).
    public init(path: String, enableWAL: Bool = true) throws {
        self.databasePath = path
        self.databaseURL = URL(fileURLWithPath: path)
        let isMemory = (path == ":memory:")

        if !isMemory {
            try FileManager.default.createDirectory(
                at: self.databaseURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle { sqlite3_close_v2(handle) }
            throw SQLiteError.openFailed(message)
        }

        self.db = handle
        sqlite3_busy_timeout(handle, 5000)

        if enableWAL && !isMemory {
            try execute("PRAGMA journal_mode=WAL;")
        }
        try execute("PRAGMA foreign_keys=ON;")
        try execute("""
            CREATE TABLE IF NOT EXISTS keyvalue (
                key TEXT NOT NULL PRIMARY KEY,
                value BLOB
            );
            """)
    }

    public static func inMemory() throws -> SQLiteStore {
        try SQLiteStore(path: ":memory:", enableWAL: false)
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
        lock.unlock()
    }

    public func execute(_ sql: String, parameters: [SQLiteValue] = []) throws {
        lock.lock()
        defer { lock.unlock() }
        try executeLocked(sql, parameters: parameters)
    }

    public func executeBatch(_ sql: String, parameterBatches: [[SQLiteValue]]) throws {
        guard !parameterBatches.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.executionFailed("Database is closed") }
        var stmt: OpaquePointer?
        let prepRC = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRC == SQLITE_OK, let stmt else {
            throw SQLiteError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        for parameters in parameterBatches {
            try bindLocked(stmt: stmt, parameters: parameters)
            let stepRC = sqlite3_step(stmt)
            if stepRC != SQLITE_DONE && stepRC != SQLITE_ROW {
                throw SQLiteError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
    }

    public func query(_ sql: String, parameters: [SQLiteValue] = []) throws -> [SQLiteRow] {
        lock.lock()
        defer { lock.unlock() }
        return try queryLocked(sql, parameters: parameters)
    }

    public func inTransaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        try executeLocked("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let result = try block()
            try executeLocked("COMMIT;")
            return result
        } catch {
            try? executeLocked("ROLLBACK;")
            throw error
        }
    }

    public var lastInsertRowID: Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return 0 }
        return sqlite3_last_insert_rowid(db)
    }

    public var userVersion: Int {
        get {
            guard let rows = try? query("PRAGMA user_version;"),
                  let val = rows.first?.int("user_version") else {
                return 0
            }
            return Int(val)
        }
        set {
            try? execute("PRAGMA user_version = \(max(0, newValue));")
        }
    }

    /// Runs schema migration closures sequentially for any version strictly greater than `userVersion`.
    public func migrate(to targetVersion: Int, steps: [(version: Int, apply: (SQLiteStore) throws -> Void)]) throws {
        try lock.withLock {
            let current = userVersion
            guard current < targetVersion else { return }
            let sorted = steps.filter { $0.version > current && $0.version <= targetVersion }
                .sorted { $0.version < $1.version }
            try inTransaction {
                for step in sorted {
                    try step.apply(self)
                }
                try executeLocked("PRAGMA user_version = \(targetVersion);")
            }
        }
    }

    // MARK: - Key-Value Helpers

    public func setValue(_ data: Data?, forKey key: String) throws {
        if let data {
            try execute(
                "INSERT INTO keyvalue (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                parameters: [.text(key), .blob(data)]
            )
        } else {
            try execute("DELETE FROM keyvalue WHERE key = ?;", parameters: [.text(key)])
        }
    }

    public func data(forKey key: String) throws -> Data? {
        let rows = try query("SELECT value FROM keyvalue WHERE key = ? LIMIT 1;", parameters: [.text(key)])
        return rows.first?.blob("value")
    }

    public func setCodable<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        try setValue(data, forKey: key)
    }

    /// Writes `value` with `secure_delete` enabled and checkpoints/truncates the WAL afterwards so the
    /// previous row bytes (e.g. a legacy plaintext secret) are zeroed instead of lingering in free pages.
    public func setCodableScrubbingPreviousValue<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        try lock.withLock {
            let previous = (try? queryLocked("PRAGMA secure_delete;", parameters: []))?.first?.int("secure_delete") ?? 0
            _ = try? queryLocked("PRAGMA secure_delete = ON;", parameters: [])
            defer { _ = try? queryLocked("PRAGMA secure_delete = \(previous == 0 ? "OFF" : "ON");", parameters: []) }
            try executeLocked(
                "INSERT INTO keyvalue (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                parameters: [.text(key), .blob(data)]
            )
            if databasePath != ":memory:" {
                _ = try? queryLocked("PRAGMA wal_checkpoint(TRUNCATE);", parameters: [])
            }
        }
    }

    public func codable<T: Decodable>(_ type: T.Type, forKey key: String) throws -> T? {
        guard let data = try data(forKey: key) else { return nil }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Locked Internals

    private func executeLocked(_ sql: String, parameters: [SQLiteValue] = []) throws {
        guard let db else { throw SQLiteError.executionFailed("Database is closed") }
        if parameters.isEmpty {
            var errPtr: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
            if rc != SQLITE_OK {
                let msg = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
                sqlite3_free(errPtr)
                throw SQLiteError.executionFailed(msg)
            }
            return
        }

        let stmt = try prepareLocked(sql, parameters: parameters)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw SQLiteError.stepFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func queryLocked(_ sql: String, parameters: [SQLiteValue]) throws -> [SQLiteRow] {
        guard let db else { throw SQLiteError.executionFailed("Database is closed") }
        let stmt = try prepareLocked(sql, parameters: parameters)
        defer { sqlite3_finalize(stmt) }

        var rows: [SQLiteRow] = []
        let colCount = sqlite3_column_count(stmt)

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                for i in 0..<colCount {
                    let name = String(cString: sqlite3_column_name(stmt, i))
                    let type = sqlite3_column_type(stmt, i)
                    let value: SQLiteValue
                    switch type {
                    case SQLITE_NULL:
                        value = .null
                    case SQLITE_INTEGER:
                        value = .int(sqlite3_column_int64(stmt, i))
                    case SQLITE_FLOAT:
                        value = .double(sqlite3_column_double(stmt, i))
                    case SQLITE_TEXT:
                        if let cStr = sqlite3_column_text(stmt, i) {
                            value = .text(String(cString: cStr))
                        } else {
                            value = .text("")
                        }
                    case SQLITE_BLOB:
                        let byteCount = Int(sqlite3_column_bytes(stmt, i))
                        if byteCount > 0, let bytes = sqlite3_column_blob(stmt, i) {
                            value = .blob(Data(bytes: bytes, count: byteCount))
                        } else {
                            value = .blob(Data())
                        }
                    default:
                        value = .null
                    }
                    dict[name] = value
                }
                rows.append(SQLiteRow(columns: dict))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
        return rows
    }

    private func prepareLocked(_ sql: String, parameters: [SQLiteValue]) throws -> OpaquePointer {
        guard let db else { throw SQLiteError.prepareFailed("Database is closed") }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw SQLiteError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }

        do {
            try bindLocked(stmt: stmt, parameters: parameters)
        } catch {
            sqlite3_finalize(stmt)
            throw error
        }

        return stmt
    }

    private func bindLocked(stmt: OpaquePointer, parameters: [SQLiteValue]) throws {
        guard let db else { throw SQLiteError.prepareFailed("Database is closed") }
        for (index, param) in parameters.enumerated() {
            let bindIndex = Int32(index + 1)
            let bindRC: Int32
            switch param {
            case .null:
                bindRC = sqlite3_bind_null(stmt, bindIndex)
            case .int(let v):
                bindRC = sqlite3_bind_int64(stmt, bindIndex, v)
            case .double(let v):
                bindRC = sqlite3_bind_double(stmt, bindIndex, v)
            case .text(let s):
                bindRC = sqlite3_bind_text(stmt, bindIndex, s, -1, sqliteTransient)
            case .blob(let data):
                if data.isEmpty {
                    var emptyByte: UInt8 = 0
                    bindRC = withUnsafePointer(to: &emptyByte) { ptr in
                        sqlite3_bind_blob(stmt, bindIndex, ptr, 0, sqliteTransient)
                    }
                } else {
                    bindRC = data.withUnsafeBytes { rawBuf in
                        sqlite3_bind_blob(stmt, bindIndex, rawBuf.baseAddress, Int32(data.count), sqliteTransient)
                    }
                }
            }
            if bindRC != SQLITE_OK {
                throw SQLiteError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }
}
