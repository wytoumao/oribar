import Foundation
import Testing
@testable import OribarCore

@Suite("SQLiteStore")
struct SQLiteStoreTests {
    private struct SamplePayload: Codable, Equatable {
        let query: String
        let result: String
    }

    @Test func keyValueAndStructuredQueries() throws {
        let store = try SQLiteStore.inMemory()
        let payload = SamplePayload(query: "hello", result: "你好")
        try store.setCodable(payload, forKey: "translateHistory_v2")

        let decoded = try store.codable(SamplePayload.self, forKey: "translateHistory_v2")
        #expect(decoded == payload)

        try store.execute("""
            CREATE TABLE notes (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                score REAL NOT NULL,
                pinned INTEGER NOT NULL,
                raw BLOB
            );
            """)

        let blob = Data([0xDE, 0xAD, 0xBE, 0xEF])
        try store.execute(
            "INSERT INTO notes (id, title, score, pinned, raw) VALUES (?, ?, ?, ?, ?);",
            parameters: [.text("n1"), .text("First Note"), .double(9.5), .int(1), .blob(blob)]
        )

        let rows = try store.query("SELECT * FROM notes WHERE id = ?;", parameters: [.text("n1")])
        #expect(rows.count == 1)
        #expect(rows[0].text("title") == "First Note")
        #expect(rows[0].double("score") == 9.5)
        #expect(rows[0].int("pinned") == 1)
        #expect(rows[0].blob("raw") == blob)
    }

    @Test func transactionRollbackOnFailure() throws {
        let store = try SQLiteStore.inMemory()
        try store.execute("CREATE TABLE items (id INTEGER PRIMARY KEY);")
        try store.execute("INSERT INTO items (id) VALUES (1);")

        struct ForcedError: Error {}
        #expect(throws: ForcedError.self) {
            try store.inTransaction {
                try store.execute("INSERT INTO items (id) VALUES (2);")
                throw ForcedError()
            }
        }

        let rows = try store.query("SELECT id FROM items ORDER BY id;")
        #expect(rows.compactMap { $0.int("id") } == [1])
    }

    @Test func emptyBlobRoundTripAndUserVersionMigration() throws {
        let store = try SQLiteStore.inMemory()
        #expect(store.userVersion == 0)

        try store.migrate(to: 2, steps: [
            (1, { db in
                try db.execute("CREATE TABLE t1 (id TEXT PRIMARY KEY, payload BLOB);")
            }),
            (2, { db in
                try db.execute("ALTER TABLE t1 ADD COLUMN note TEXT;")
            })
        ])
        #expect(store.userVersion == 2)

        try store.execute(
            "INSERT INTO t1 (id, payload, note) VALUES (?, ?, ?);",
            parameters: [.text("empty"), .blob(Data()), .text("ok")]
        )
        let rows = try store.query("SELECT payload, note FROM t1 WHERE id = ?;", parameters: [.text("empty")])
        #expect(rows.count == 1)
        #expect(rows[0].blob("payload") == Data())
        #expect(rows[0].text("note") == "ok")
    }
}
