import Foundation
import OribarCore
import Testing
@testable import OribarSearch

@Suite("50,000-File Scale, Cancellation & SQLite Batch Performance", .serialized)
struct SearchPerformanceAndResponsivenessTests {

    private static func makeRealistic50kEntries() -> [IndexedFileEntry] {
        var entries: [IndexedFileEntry] = []
        entries.reserveCapacity(50_000)

        let dirTemplates = [
            "/Users/demo/Documents/Engineering/Workspace/BackendServices/Module",
            "/Users/demo/Documents/Projects/OribarSuite/Sources/Components",
            "/Users/demo/Downloads/Archive/2026_Q4_Design_Assets/Screens",
            "/Users/demo/Desktop/Notes/Architecture/ReferenceSpecs"
        ]
        let extensions = ["swift", "md", "json", "pdf", "png", "ts", "txt", "yml"]

        for i in 0..<50_000 {
            let dir = "\(dirTemplates[i % dirTemplates.count])_\(i % 40)"
            let ext = extensions[i % extensions.count]
            let name: String
            switch i {
            case 12_345:
                name = "safari_bookmark_exporter_guide.\(ext)"
            case 23_456:
                name = "网易云音乐歌词同步脚本.\(ext)"
            case 34_567:
                name = "quarterly_financial_report_2026.\(ext)"
            case 45_678:
                name = "SafariReleaseChecklist.\(ext)"
            default:
                if i % 10 == 0 {
                    name = "项目阶段总结与研发规划_doc_\(i).\(ext)"
                } else {
                    name = "service_component_handler_impl_\(i).\(ext)"
                }
            }
            let pf = (i % 10 == 0 || i == 23_456) ? nil : name
            let pi = (i % 10 == 0 || i == 23_456) ? nil : name
            entries.append(IndexedFileEntry(
                path: "\(dir)/\(name)",
                name: name,
                parentPath: dir,
                fileExtension: ext,
                isDirectory: false,
                isHidden: false,
                sizeBytes: Int64(1024 + (i % 8192)),
                modifiedAt: 1_765_000_000.0 + Double(i),
                createdAt: 1_764_000_000.0,
                pinyinFull: pf,
                pinyinInitials: pi
            ))
        }
        return entries
    }

    @Test func fiftyThousandFileSearchLatencyUnder150ms() async throws {
        let engine = FileIndexEngine(store: nil, eagerLoad: false)
        let fixtures = Self.makeRealistic50kEntries()
        engine.upsertEntriesBatch(fixtures)
        #expect(engine.snapshotEntries().count == 50_000)

        let provider = LocalFileSearchProvider(indexEngine: engine)
        let ctx = SearchContext(
            maxResults: 50,
            fuzzyAppSearch: true,
            appSearchPaths: ["/Applications"],
            fileSearchPaths: ["/Users/demo/Documents"],
            exclusionPaths: [],
            excludedFolderNames: ["node_modules", ".git", ".build"],
            excludedSuffixes: [".noindex"]
        )

        let cases: [(query: String, expectNonEmpty: Bool, expectedSubstring: String?)] = [
            ("safari", true, "safari"),
            ("wangyiyun", true, "网易云音乐"),
            ("wyy", true, "网易云音乐"),
            ("report", true, "report"),
            ("zzznotfound", false, nil)
        ]

        // Warm once for Pinyin cache stability on Chinese fixtures, then measure every case. Nothing caches results, so
        // each run searches all 50,000 files again. The fastest of three counts: a machine that is busy for a moment
        // slows one run, slower code slows all of them.
        _ = await provider.search(query: SearchQuery(rawText: "wyy"), context: ctx)

        for testCase in cases {
            var hits: [SearchItem] = []
            var elapsedMs = Double.infinity
            for _ in 0..<3 {
                let start = DispatchTime.now().uptimeNanoseconds
                hits = await provider.search(query: SearchQuery(rawText: testCase.query), context: ctx)
                elapsedMs = min(elapsedMs, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0)
            }

            print("[PerfBenchmark] 50k_search query='\(testCase.query)' hits=\(hits.count) durationMs=\(String(format: "%.2f", elapsedMs))")

            if testCase.expectNonEmpty {
                #expect(!hits.isEmpty)
                if let expected = testCase.expectedSubstring {
                    #expect(hits.contains { $0.title.localizedCaseInsensitiveContains(expected) })
                }
            } else {
                #expect(hits.isEmpty)
            }
            #if DEBUG
            let maxLatencyMs = 250.0
            #else
            let maxLatencyMs = 150.0
            #endif
            #expect(elapsedMs < maxLatencyMs)
        }
    }

    @Test func rapidKeystrokeCancellationExitsPromptly() async throws {
        let engine = FileIndexEngine(store: nil, eagerLoad: false)
        engine.upsertEntriesBatch(Self.makeRealistic50kEntries())
        let provider = LocalFileSearchProvider(indexEngine: engine)
        let ctx = SearchContext(maxResults: 50)

        let start = DispatchTime.now().uptimeNanoseconds
        let searchTask = Task.detached(priority: .userInitiated) {
            await provider.search(query: SearchQuery(rawText: "service"), context: ctx)
        }
        searchTask.cancel()
        let result = await searchTask.value
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0

        print("[PerfBenchmark] rapid_cancel durationMs=\(String(format: "%.2f", elapsedMs)) returnedCount=\(result.count)")
        #expect(elapsedMs < 100.0)
    }

    @Test func oneThousandUpsertsOn50kEngineUnder150ms() {
        let engine = FileIndexEngine(store: nil, eagerLoad: false)
        engine.upsertEntriesBatch(Self.makeRealistic50kEntries())
        _ = engine.snapshotEntries()

        let start = DispatchTime.now().uptimeNanoseconds
        for i in 0..<1_000 {
            engine.upsertEntry(IndexedFileEntry(
                path: "/Users/demo/Documents/FSEventBurst/file_\(i).swift",
                name: "file_\(i).swift",
                parentPath: "/Users/demo/Documents/FSEventBurst",
                fileExtension: "swift",
                isDirectory: false,
                pinyinFull: "file_\(i).swift",
                pinyinInitials: "file_\(i).swift"
            ))
        }
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
        print("[PerfBenchmark] 1000_fsevent_upserts_on_50k durationMs=\(String(format: "%.2f", elapsedMs))")

        #expect(elapsedMs < 150.0)
        #expect(engine.snapshotEntries().count == 51_000)
    }

    @Test func sqliteBatchAndUsageRankerCachePerformance() throws {
        let store = try SQLiteStore.inMemory()
        try store.execute("""
            CREATE TABLE IF NOT EXISTS bench_items (
                id TEXT NOT NULL PRIMARY KEY,
                val INTEGER NOT NULL
            );
            """)

        var batches: [[SQLiteValue]] = []
        batches.reserveCapacity(10_000)
        for i in 0..<10_000 {
            batches.append([.text("row-\(i)"), .int(Int64(i))])
        }

        let batchStart = DispatchTime.now().uptimeNanoseconds
        try store.inTransaction {
            try store.executeBatch("INSERT INTO bench_items (id, val) VALUES (?, ?);", parameterBatches: batches)
        }
        let batchMs = Double(DispatchTime.now().uptimeNanoseconds - batchStart) / 1_000_000.0
        print("[PerfBenchmark] sqlite_batch_10k durationMs=\(String(format: "%.2f", batchMs))")

        let countRows = try store.query("SELECT count(*) AS cnt FROM bench_items;")
        #expect(countRows.first?.int("cnt") == 10_000)
        #expect(batchMs < 500.0)

        let ranker = try UsageRanker(store: store)
        for i in 0..<5 {
            try ranker.recordFeatureUsage(i % 2 == 0 ? .launcher : .clipboard)
        }
        // First read warms cache; subsequent cached reads must be < 5 ms
        _ = ranker.dailyUsageStats()

        let statsStart = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<20 {
            _ = ranker.dailyUsageStats()
            _ = ranker.usageMedalMilestone()
        }
        let cachedMs = Double(DispatchTime.now().uptimeNanoseconds - statsStart) / 1_000_000.0
        print("[PerfBenchmark] usage_ranker_20_cached_reads durationMs=\(String(format: "%.3f", cachedMs))")
        #expect(cachedMs < 5.0)
    }
}
