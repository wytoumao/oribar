import AppKit
import CoreGraphics
import Foundation
import OribarCore
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OribarClipboard

@Suite("ClipboardStore")
struct ClipboardStoreTests {
    private func makeTestImageData(width: Int, height: Int, utType: UTType) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        ctx.setFillColor(CGColor(red: 0.0, green: 0.53, blue: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try #require(ctx.makeImage())

        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, utType.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-clipboard-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func capturesAllContentTypesAndPersistsAcrossSQLiteReload() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("clipboard.sqlite3")
        let storageDir = tempDir.appendingPathComponent("Pasteboard", isDirectory: true)
        let pb = InMemoryPasteboardClient()

        let store = try ClipboardStore(
            sqlite: try SQLiteStore(url: dbURL),
            storageDirectory: storageDir,
            pasteboardClient: pb
        )

        let baseDate = Date(timeIntervalSince1970: 1_765_000_000)

        // 1. Rich Text (plain + RTF + HTML)
        let rtfData = Data("{\\rtf1 Hello Rich}".utf8)
        let html = "<b>Hello Rich</b>"
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "Hello Rich\nLine 2",
            rtfData: rtfData,
            htmlString: html,
            sourceBundleID: "com.apple.Notes",
            sourceAppName: "Notes"
        ))
        let textItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(1)))
        #expect(textItem.kind == .text)
        #expect(textItem.hasRichFormatting)
        #expect(textItem.characterCount == 17)
        #expect(textItem.lineCount == 2)
        #expect(textItem.sourceBundleID == "com.apple.Notes")
        #expect(textItem.sourceAppName == "Notes")

        // 2. PNG Image with thumbnail metadata & disk storage
        let pngBytes = try makeTestImageData(width: 400, height: 240, utType: .png)
        pb.simulateExternalCopy(PasteboardPayload(
            imageData: pngBytes,
            imageUTI: "public.png",
            sourceBundleID: "com.apple.Preview",
            sourceAppName: "Preview"
        ))
        let pngItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(2)))
        #expect(pngItem.kind == .image)
        #expect(pngItem.imagePixelWidth == 400)
        #expect(pngItem.imagePixelHeight == 240)
        #expect(pngItem.imageRelativePath == "Images/\(pngItem.id).png")
        #expect(pngItem.thumbnailRelativePath == "Thumbnails/\(pngItem.id).png")
        #expect(pngItem.thumbnailData != nil)

        // 3. TIFF Image normalized to PNG + thumbnail
        let tiffBytes = try makeTestImageData(width: 120, height: 80, utType: .tiff)
        pb.simulateExternalCopy(PasteboardPayload(
            imageData: tiffBytes,
            imageUTI: "public.tiff",
            sourceBundleID: "com.apple.Screenshot",
            sourceAppName: "Screenshot"
        ))
        let tiffItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(3)))
        #expect(tiffItem.kind == .image)
        #expect(tiffItem.imagePixelWidth == 120)
        #expect(tiffItem.imagePixelHeight == 80)

        // 4. Web URL
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "https://example.com/integrations.html",
            sourceBundleID: "com.apple.Safari",
            sourceAppName: "Safari"
        ))
        let linkItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(4)))
        #expect(linkItem.kind == .link)
        #expect(linkItem.webURL == "https://example.com/integrations.html")

        // 5. Hex & CSS Colors
        pb.simulateExternalCopy(PasteboardPayload(plainText: "#ff2d55"))
        let hexColorItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(5)))
        #expect(hexColorItem.kind == .color)
        #expect(hexColorItem.colorHex == "#FF2D55")

        pb.simulateExternalCopy(PasteboardPayload(plainText: "rgb(0, 136, 254)"))
        let rgbColorItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(6)))
        #expect(rgbColorItem.kind == .color)
        #expect(rgbColorItem.colorHex == "#0088FE")

        // 6. File URL
        let sampleFile = tempDir.appendingPathComponent("report.md")
        try Data("# Report".utf8).write(to: sampleFile)
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "report.md",
            fileURLs: [sampleFile],
            sourceBundleID: "com.apple.finder",
            sourceAppName: "Finder"
        ))
        let fileItem = try #require(try store.pollOnce(at: baseDate.addingTimeInterval(7)))
        #expect(fileItem.kind == .file)
        #expect(fileItem.fileURLs == [sampleFile.path])
        #expect(fileItem.fileUTIs.first?.contains("markdown") == true || !fileItem.fileUTIs.isEmpty)

        // Reopen store from SQLite + disk
        let reopened = try ClipboardStore(
            sqlite: try SQLiteStore(url: dbURL),
            storageDirectory: storageDir,
            pasteboardClient: pb
        )
        #expect(reopened.items.count == 7)
        #expect(reopened.loadImageData(for: pngItem.id) != nil)
        #expect(reopened.loadThumbnailData(for: pngItem.id) != nil)
        let reloadedText = try #require(reopened.item(withID: textItem.id))
        #expect(reloadedText.rtfData == rtfData)
        #expect(reloadedText.htmlString == html)
    }

    @Test func systemPasteboardUniqueNameRoundTrip() throws {
        let uniquePB = NSPasteboard.withUniqueName()
        let client = SystemPasteboardClient(
            pasteboard: uniquePB,
            frontmostAppProvider: { ("com.apple.TextEdit", "TextEdit") }
        )
        let store = try ClipboardStore(
            sqlite: try .inMemory(),
            pasteboardClient: client
        )

        uniquePB.clearContents()
        uniquePB.setString("System pasteboard round-trip", forType: .string)

        let captured = try #require(try store.pollOnce())
        #expect(captured.plainText == "System pasteboard round-trip")
        #expect(captured.sourceBundleID == "com.apple.TextEdit")

        // Polling again without change returns nil
        #expect(try store.pollOnce() == nil)
    }

    @Test func ignoredAppsConcealedAndHandoffFiltering() throws {
        let pb = InMemoryPasteboardClient()
        let config = ClipboardConfiguration(
            recordHandoffClipboard: false,
            ignoredBundleIDs: ClipboardConfiguration.extendedDefaultIgnoredBundleIDs
        )
        let store = try ClipboardStore(
            sqlite: try .inMemory(),
            pasteboardClient: pb,
            configuration: config
        )

        let ignoredApps = [
            "com.agilebits.onepassword7",
            "com.1password.1password",
            "com.1password.safari",
            "com.apple.keychainaccess",
            "com.apple.Passwords",
            "com.bitwarden.desktop"
        ]
        for bundle in ignoredApps {
            pb.simulateExternalCopy(PasteboardPayload(plainText: "secret-\(bundle)", sourceBundleID: bundle))
            #expect(try store.pollOnce() == nil)
        }

        // Concealed / auto-generated pasteboard markers are always ignored
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "otp-123456",
            sourceBundleID: "com.example.NormalApp",
            isConcealedOrAutoGenerated: true
        ))
        #expect(try store.pollOnce() == nil)

        // Handoff ignored when recordHandoffClipboard == false
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "from-iphone",
            sourceBundleID: "com.apple.Safari",
            isFromHandoff: true
        ))
        #expect(try store.pollOnce() == nil)

        // Normal app succeeds
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "public text",
            sourceBundleID: "com.apple.Safari",
            sourceAppName: "Safari"
        ))
        #expect(try store.pollOnce()?.plainText == "public text")

        // Enable Handoff recording
        var updatedConfig = store.configuration
        updatedConfig.recordHandoffClipboard = true
        store.configuration = updatedConfig
        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "from-ipad",
            isFromHandoff: true
        ))
        let handoffItem = try #require(try store.pollOnce())
        #expect(handoffItem.isFromHandoff)
    }

    @Test func deduplicationRetentionPinningInlineEditAndClearUnpinned() throws {
        let config = ClipboardConfiguration(maxItems: 3, retentionDays: 30)
        let store = try ClipboardStore(sqlite: try .inMemory(), configuration: config)
        let t0 = Date(timeIntervalSince1970: 1_797_150_000)

        let a = try #require(try store.addText("Alpha", at: t0.addingTimeInterval(1)))
        let b = try #require(try store.addText("Beta", at: t0.addingTimeInterval(2)))
        try store.togglePin(id: a.id)

        // Duplicate "Beta" updates timestamp instead of adding a duplicate row
        let bDup = try #require(try store.addText("Beta", at: t0.addingTimeInterval(5)))
        #expect(bDup.id == b.id)
        #expect(store.items.count == 2)

        // Add 3 more unpinned items -> maxItems = 3 unpinned items; pinned 'Alpha' must stay!
        _ = try store.addText("Gamma", at: t0.addingTimeInterval(6))
        _ = try store.addText("Delta", at: t0.addingTimeInterval(7))
        _ = try store.addText("Epsilon", at: t0.addingTimeInterval(8))

        let ids = store.items.map(\.plainText)
        #expect(ids.contains("Alpha")) // Pinned is preserved even though oldest
        #expect(ids == ["Alpha", "Epsilon", "Delta", "Gamma"])

        // Inline edit on Gamma updates text & strips formatting
        let edited = try store.updateText(id: store.items.last!.id, newText: "#00FFAA", at: t0.addingTimeInterval(9))
        #expect(edited.kind == .color)
        #expect(edited.colorHex == "#00FFAA")

        // Retention days pruning removes expired unpinned items while keeping pinned & recent items
        var relaxedCapacity = store.configuration
        relaxedCapacity.maxItems = 10
        store.configuration = relaxedCapacity
        _ = try store.addText("Stale", at: t0.addingTimeInterval(-40 * 86400))
        let pruned = try store.pruneRetention(referenceDate: t0.addingTimeInterval(10))
        #expect(pruned == 1)
        #expect(store.items.contains(where: { $0.id == a.id }))
        #expect(!store.items.contains(where: { $0.plainText == "Stale" }))

        // Clear unpinned keeps pinned only
        let clearedCount = try store.clearUnpinned()
        #expect(clearedCount == 3)
        #expect(store.items.map(\.id) == [a.id])
    }

    @Test func pinyinFuzzySearchAndCategoryFilterTabs() throws {
        let store = try ClipboardStore(sqlite: try .inMemory())
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)

        let song = try #require(try store.addText("网易云音乐歌词", at: t0.addingTimeInterval(1)))
        let bank = try #require(try store.addText("招商银行账单", at: t0.addingTimeInterval(2)))
        let link = try #require(try store.addText("https://github.com/swiftlang", at: t0.addingTimeInterval(3)))
        let color = try #require(try store.addText("#1D82E6", at: t0.addingTimeInterval(4)))
        let code = try #require(try store.addText("OribarClipboardManager", at: t0.addingTimeInterval(5)))
        let pngData = try makeTestImageData(width: 64, height: 64, utType: .png)
        let img = try #require(try store.capture(PasteboardPayload(imageData: pngData, imageUTI: "public.png"), at: t0.addingTimeInterval(6)))
        try store.setOCRText("Invoice Total 998", forItemID: img.id)
        try store.setPinned(true, id: bank.id)

        // Pinyin initials & full pinyin
        let wyyResults = store.search(query: "wyy")
        #expect(wyyResults.first?.item.id == song.id)
        #expect(!wyyResults.first!.matchRanges.isEmpty)

        let fullPinyinResults = store.search(query: "wangyiyun")
        #expect(fullPinyinResults.first?.item.id == song.id)

        // Polyphone initials ('yh' for 银行)
        #expect(store.search(query: "yh").first?.item.id == bank.id)

        // Fuzzy subsequence
        #expect(store.search(query: "obcm").first?.item.id == code.id)

        // OCR text search on image item
        #expect(store.search(query: "invoice").first?.item.id == img.id)

        // All 7 filter tabs
        #expect(store.search(query: "", filter: .all).count == 6)
        #expect(store.search(query: "", filter: .text).map(\.item.id).contains(song.id))
        #expect(store.search(query: "", filter: .image).map(\.item.id) == [img.id])
        #expect(store.search(query: "", filter: .link).map(\.item.id) == [link.id])
        #expect(store.search(query: "", filter: .color).map(\.item.id) == [color.id])
        #expect(store.search(query: "", filter: .pinned).map(\.item.id) == [bank.id])
        #expect(store.search(query: "", filter: .file).isEmpty)
    }

    @Test func plainTextPasteMoveToTopMultiSelectMergeAndDragHelpers() throws {
        let pb = InMemoryPasteboardClient()
        let config = ClipboardConfiguration(defaultPlainText: false, firstRowHighlight: .firstUnpinnedRow)
        let store = try ClipboardStore(
            sqlite: try .inMemory(),
            pasteboardClient: pb,
            configuration: config
        )
        let t0 = Date().addingTimeInterval(-100)

        let first = try #require(try store.addText(
            "Line One",
            rtfData: Data("{\\rtf1 Line One}".utf8),
            htmlString: "<b>Line One</b>",
            at: t0.addingTimeInterval(1)
        ))
        let second = try #require(try store.addText("Line Two", at: t0.addingTimeInterval(2)))
        let pinnedItem = try #require(try store.addText("Pinned Header", at: t0.addingTimeInterval(3)))
        try store.setPinned(true, id: pinnedItem.id)

        // First unpinned row highlight index skips pinned row
        #expect(store.firstHighlightedIndex(in: store.items) == 1)

        // Plain-text paste (`Option+V`) strips RTF/HTML and moves item to top of unpinned
        _ = try store.paste(itemID: first.id, mode: .plainText, moveToTop: true, at: t0.addingTimeInterval(10))
        let lastWritten = try #require(pb.readPayload())
        #expect(lastWritten.plainText == "Line One")
        #expect(lastWritten.rtfData == nil)
        #expect(lastWritten.htmlString == nil)
        #expect(store.items[1].id == first.id) // right below pinnedItem

        // Suppressing changeCount prevents pollOnce from re-capturing our own paste
        #expect(try store.pollOnce() == nil)

        // Formatted paste preserves RTF and HTML
        _ = try store.paste(itemID: first.id, mode: .formatted, moveToTop: false, at: t0.addingTimeInterval(11))
        #expect(pb.readPayload()?.rtfData != nil)
        #expect(pb.readPayload()?.htmlString == "<b>Line One</b>")

        // Multi-select merge ascending with newline and saving as new entry
        let mergeAsc = try store.mergeItems(
            ids: [first.id, second.id],
            separator: .newline,
            order: .ascending,
            saveAsNewItem: true,
            at: t0.addingTimeInterval(12)
        )
        #expect(mergeAsc.mergedText == "Line One\nLine Two")
        #expect(mergeAsc.createdItem != nil)
        #expect(pb.readPayload()?.plainText == "Line One\nLine Two")

        // Multi-select merge descending continuous
        let mergeDesc = try store.mergeItems(
            ids: [first.id, second.id],
            separator: .continuous,
            order: .descending,
            saveAsNewItem: false,
            at: t0.addingTimeInterval(13)
        )
        #expect(mergeDesc.mergedText == "Line TwoLine One")

        // Drag payload & presentation helpers
        let drag = try store.makeDragPayload(for: [first.id, second.id])
        #expect(drag.plainText == "Line One\nLine Two")
        #expect(drag.makePasteboardItems().count == 1)
        #expect(first.listPresentation.hasRichFormatting)
        #expect(first.cardPresentation.headline == "Line One")
    }

    @Test func saveToDesktopAndPerAppStorageStats() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try ClipboardStore(sqlite: try .inMemory())
        let item = try #require(try store.addText(
            "Desktop export content",
            sourceBundleID: "com.apple.Safari",
            sourceAppName: "Safari"
        ))
        _ = try store.addText(
            "Notes content",
            sourceBundleID: "com.apple.Notes",
            sourceAppName: "Notes"
        )

        let exportedURL = try store.saveToDesktop(itemID: item.id, destinationDirectory: tempDir)
        #expect(FileManager.default.fileExists(atPath: exportedURL.path))
        #expect(try String(contentsOf: exportedURL, encoding: .utf8) == "Desktop export content")

        let stats = store.storageStatsByApp()
        #expect(stats.count == 2)
        let deleted = try store.deleteItems(forSourceBundleID: "com.apple.Safari")
        #expect(deleted == 1)
        #expect(store.items.count == 1)
    }

    @Test func backgroundMonitoringPureTextCopyModeAndInvalidEdit() async throws {
        let pb = InMemoryPasteboardClient()
        let config = ClipboardConfiguration(
            maxItems: ClipboardCapacityPreset.unlimited.rawValue,
            retentionDays: 0,
            pureTextCopyMode: true,
            pollingInterval: 0.05
        )
        let store = try ClipboardStore(
            sqlite: try .inMemory(),
            pasteboardClient: pb,
            configuration: config
        )

        store.startMonitoring()
        #expect(store.isMonitoring)

        pb.simulateExternalCopy(PasteboardPayload(
            plainText: "Background captured text",
            rtfData: Data("{\\rtf1 ignored}".utf8),
            htmlString: "<b>ignored</b>"
        ))

        var waited = 0
        while store.items.isEmpty && waited < 40 {
            try await Task.sleep(nanoseconds: 25_000_000)
            waited += 1
        }
        store.stopMonitoring()
        #expect(!store.isMonitoring)

        let captured = try #require(store.items.first)
        #expect(captured.plainText == "Background captured text")
        #expect(captured.rtfData == nil)
        #expect(captured.htmlString == nil)

        // Pure text copy mode ignores image-only payloads
        let pngData = try makeTestImageData(width: 16, height: 16, utType: .png)
        pb.simulateExternalCopy(PasteboardPayload(imageData: pngData, imageUTI: "public.png"))
        #expect(try store.pollOnce() == nil)

        // Switching off pureTextCopyMode allows image capture, and inline edit rejects images
        var fullConfig = store.configuration
        fullConfig.pureTextCopyMode = false
        store.configuration = fullConfig
        pb.simulateExternalCopy(PasteboardPayload(imageData: pngData, imageUTI: "public.png"))
        let imgItem = try #require(try store.pollOnce())
        #expect(throws: ClipboardError.invalidEditTarget(imgItem.id)) {
            try store.updateText(id: imgItem.id, newText: "not allowed")
        }
    }

    @Test func htmlOnlySystemPasteboardFallbackAndSettingsSnapshotInit() throws {
        let uniquePB = NSPasteboard.withUniqueName()
        let client = SystemPasteboardClient(
            pasteboard: uniquePB,
            frontmostAppProvider: { ("com.apple.Safari", "Safari") }
        )
        let config = ClipboardConfiguration(snapshot: .default)
        #expect(config.maxItems == 500)
        #expect(config.retentionDays == 60)
        #expect(config.ignoredBundleIDs.contains("com.apple.keychainaccess"))
        #expect(config.ignoredBundleIDs.contains("com.1password.1password"))
        #expect(config.ignoredBundleIDs.contains("com.bitwarden.desktop"))
        #expect(config.ignoredBundleIDs.contains("org.keepassxc.keepassxc"))

        let store = try ClipboardStore(
            sqlite: try .inMemory(),
            pasteboardClient: client,
            configuration: config
        )

        uniquePB.clearContents()
        uniquePB.setString("<div>Hello &amp; <b>Welcome</b></div>", forType: .html)

        let captured = try #require(try store.pollOnce())
        #expect(captured.kind == .text)
        #expect(captured.plainText == "Hello & Welcome")
        #expect(captured.htmlString == "<div>Hello &amp; <b>Welcome</b></div>")

        // Verify org.nspasteboard.TransientType is ignored
        uniquePB.clearContents()
        uniquePB.setString("ephemeral-secret", forType: .string)
        uniquePB.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        #expect(try store.pollOnce() == nil)
    }

    @Test func configurationChangePrunesImmediatelyAndCleansOrphanDiskAssets() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("clip_orphan.sqlite3")
        let storageDir = tempDir.appendingPathComponent("Pasteboard", isDirectory: true)
        let pb = InMemoryPasteboardClient()

        let store = try ClipboardStore(
            sqlite: try SQLiteStore(url: dbURL),
            storageDirectory: storageDir,
            pasteboardClient: pb
        )

        let imgDir = storageDir.appendingPathComponent("Images", isDirectory: true)
        let orphanFile = imgDir.appendingPathComponent("orphan-leftover.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: orphanFile)

        let storeReloaded = try ClipboardStore(
            sqlite: try SQLiteStore(url: dbURL),
            storageDirectory: storageDir,
            pasteboardClient: pb
        )
        #expect(!FileManager.default.fileExists(atPath: orphanFile.path))

        let baseDate = Date()
        for i in 1...5 {
            _ = try storeReloaded.addText("item-\(i)", at: baseDate.addingTimeInterval(Double(i)))
        }
        #expect(storeReloaded.items.count == 5)

        var cfg = storeReloaded.configuration
        cfg.maxItems = 2
        storeReloaded.configuration = cfg
        #expect(storeReloaded.items.count == 2)
        #expect(storeReloaded.items.map(\.plainText) == ["item-5", "item-4"])
        _ = store
    }
}
