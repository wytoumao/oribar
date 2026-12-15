import Foundation
import Testing
@testable import OribarCore

@Suite("URLSchemeRouter & UsageRanker")
struct URLSchemeRouterAndRankerTests {
    @Test func urlSchemeParsingAndBuilding() throws {
        let cases: [(String, URLRoute)] = [
            ("oribar://open?extensionID=APP&query=safari", .openExtension(extensionID: "APP", query: "safari")),
            ("oribar://open?extensionID=FILE&query=pdf", .openExtension(extensionID: "FILE", query: "pdf")),
            ("oribar://open?extensionID=CLIPBOARD&query=test", .openExtension(extensionID: "CLIPBOARD", query: "test")),
            ("oribar://open?extensionID=TRANSLATE&query=hello", .openExtension(extensionID: "TRANSLATE", query: "hello")),
            ("oribar://notes?query=todo", .notes(query: "todo")),
            ("oribar://screenshot", .screenshot),
            ("oribar://ocr", .ocr),
            ("oribar://settings?tab=appearance", .settings(tab: "appearance")),
            ("oribar://window?preset=left-half", .windowPreset(presetID: "left-half")),
            ("oribar://open?extensionID=TRANSLATE&query=extra", .openExtension(extensionID: "TRANSLATE", query: "extra")),
            ("oribar://settings?tab=general", .settings(tab: "general"))
        ]

        for (raw, expected) in cases {
            let url = try #require(URL(string: raw))
            let parsed = URLSchemeRouter.parse(url)
            #expect(parsed == expected)
        }

        let built = try #require(URLSchemeRouter.buildURL(for: .openExtension(extensionID: "TRANSLATE", query: "app")))
        #expect(built.scheme == "oribar")
        #expect(URLSchemeRouter.parse(built) == .openExtension(extensionID: "TRANSLATE", query: "app"))

        let router = URLSchemeRouter()
        final class Box: @unchecked Sendable { var value: URLRoute? }
        let box = Box()
        router.addHandler { box.value = $0 }
        #expect(router.handle(built))
        #expect(box.value == .openExtension(extensionID: "TRANSLATE", query: "app"))
        #expect(!router.handle(URL(string: "https://example.com")!))
        // Unknown schemes are rejected cleanly
        #expect(!router.handle(URL(string: "unknownscheme://settings?tab=general")!))
        #expect(URLSchemeRouter.parse(URL(string: "unknownscheme://open?extensionID=APP&query=x")!) == nil)
    }

    @Test func usageRankerFrecencyAndAliasPinning() throws {
        let store = try SQLiteStore.inMemory()
        let ranker = try UsageRanker(store: store)
        let now = Date()

        for _ in 0..<5 {
            try ranker.recordLaunch(itemID: "app.a", at: now)
        }
        let stale = now.addingTimeInterval(-10 * 24 * 3600)
        for _ in 0..<2 {
            try ranker.recordLaunch(itemID: "app.b", at: stale)
        }
        try ranker.setAlias("wx", forItemID: "app.c")

        let itemA = SearchItem(id: "app.a", title: "WeCom", category: .app, score: 700)
        let itemB = SearchItem(id: "app.b", title: "WeChat Old", category: .app, score: 700)
        let itemC = SearchItem(id: "app.c", title: "WeChat", category: .app, score: 500)

        let rankedForWX = ranker.rank(items: [itemA, itemB, itemC], query: "wx", now: now)
        #expect(rankedForWX.map(\.id) == ["app.c", "app.a", "app.b"])

        try ranker.recordFeatureUsage(.launcher, at: now)
        try ranker.recordFeatureUsage(.clipboard, at: now)
        #expect(ranker.totalUsageCount() == 2)
    }

    @Test func screenRecordAndDragShelfRoutes() throws {
        let cases: [(String, URLRoute)] = [
            ("oribar://record?format=gif", .screenRecord(format: "gif")),
            ("oribar://record?format=mp4", .screenRecord(format: "mp4")),
            ("oribar://record", .screenRecord(format: nil)),
            ("oribar://screen-record?format=GIF", .screenRecord(format: "gif")),
            ("oribar://screenrecord", .screenRecord(format: nil)),
            ("oribar://shelf", .toggleDragShelf),
            ("oribar://drag-shelf", .toggleDragShelf),
            ("oribar://dragshelf", .toggleDragShelf)
        ]
        for (raw, expected) in cases {
            let url = try #require(URL(string: raw))
            #expect(URLSchemeRouter.parse(url) == expected)
        }

        let gif = try #require(URLSchemeRouter.buildURL(for: .screenRecord(format: "gif")))
        #expect(gif.absoluteString == "oribar://record?format=gif")
        #expect(URLSchemeRouter.parse(gif) == .screenRecord(format: "gif"))

        let plain = try #require(URLSchemeRouter.buildURL(for: .screenRecord(format: nil)))
        #expect(plain.absoluteString == "oribar://record")
        #expect(URLSchemeRouter.parse(plain) == .screenRecord(format: nil))

        let shelf = try #require(URLSchemeRouter.buildURL(for: .toggleDragShelf))
        #expect(shelf.absoluteString == "oribar://shelf")
        #expect(URLSchemeRouter.parse(shelf) == .toggleDragShelf)
    }
}
