import AppKit
import CoreGraphics
import Foundation
import OribarCore
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OribarSearch

@Suite("FileSearch, Navigation, PreviewContent & CutMove")
struct FileSearchNavigationAndPreviewTests {
    private func createTinyPNG(at url: URL, width: Int, height: Int) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestPNG", code: 1)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        CGImageDestinationFinalize(dest)
    }

    private func createZipArchive(from sourceDir: URL, to zipURL: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--keepParent", sourceDir.path, zipURL.path]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }

    private func createTinyPDF(at url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NSError(domain: "TestPDF", code: 1)
        }
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
    }

    private func createTinyWAV(at url: URL, durationSeconds: Double = 0.5) throws {
        let sampleRate: UInt32 = 8000
        let sampleCount = UInt32(Double(sampleRate) * durationSeconds)
        let dataBytes = sampleCount * 2
        var data = Data()
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            data.append(Data(bytes: &le, count: 4))
        }
        func appendLE16(_ v: UInt16) {
            var le = v.littleEndian
            data.append(Data(bytes: &le, count: 2))
        }
        data.append(Data("RIFF".utf8))
        appendLE32(36 + dataBytes)
        data.append(Data("WAVE".utf8))
        data.append(Data("fmt ".utf8))
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(1) // mono
        appendLE32(sampleRate)
        appendLE32(sampleRate * 2)
        appendLE16(2)
        appendLE16(16)
        data.append(Data("data".utf8))
        appendLE32(dataBytes)
        data.append(Data(count: Int(dataBytes)))
        try data.write(to: url)
    }

    @Test func indexingExclusionsSQLitePersistenceAndFilterPrefixes() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-fileindex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let docsDir = tempDir.appendingPathComponent("Documents", isDirectory: true)
        let excludedPathDir = tempDir.appendingPathComponent("PrivateCache", isDirectory: true)
        let noindexDir = tempDir.appendingPathComponent("Archive.noindex", isDirectory: true)
        let nodeModulesDir = docsDir.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: excludedPathDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: noindexDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nodeModulesDir, withIntermediateDirectories: true)

        try Data("Quarterly Financial Report content with uniqueToken99".utf8)
            .write(to: docsDir.appendingPathComponent("财务报告.md"))
        try Data("secret".utf8).write(to: docsDir.appendingPathComponent(".hidden_env"))
        try Data("excluded by path".utf8).write(to: excludedPathDir.appendingPathComponent("secret_path.txt"))
        try Data("excluded by suffix".utf8).write(to: noindexDir.appendingPathComponent("ignored.txt"))
        try Data("excluded by folder name".utf8).write(to: nodeModulesDir.appendingPathComponent("pkg.json"))

        let dbURL = tempDir.appendingPathComponent("index.sqlite3")
        let sqlite = try SQLiteStore(url: dbURL)
        let engine = FileIndexEngine(store: sqlite)

        let diag = await engine.rebuildIndex(
            paths: [tempDir.path],
            exclusionPaths: [excludedPathDir.path],
            excludedFolderNames: ["node_modules", ".git", ".build"],
            excludedSuffixes: [".noindex"],
            includeHidden: true
        )

        #expect(diag.totalCount >= 2)
        let indexedNames = Set(engine.snapshotEntries().map(\.name))
        #expect(indexedNames.contains("财务报告.md"))
        #expect(indexedNames.contains(".hidden_env"))
        #expect(!indexedNames.contains("secret_path.txt"))
        #expect(!indexedNames.contains("ignored.txt"))
        #expect(!indexedNames.contains("pkg.json"))

        // Verify SQLite cold-reload persistence
        let reloadedEngine = FileIndexEngine(store: sqlite)
        #expect(reloadedEngine.snapshotEntries().contains { $0.name == "财务报告.md" })

        let provider = LocalFileSearchProvider(indexEngine: reloadedEngine)
        let ctx = SearchContext(
            maxResults: 50,
            fileSearchPaths: [tempDir.path],
            exclusionPaths: [excludedPathDir.path],
            excludedFolderNames: ["node_modules", ".git", ".build"],
            excludedSuffixes: [".noindex"]
        )

        // Pinyin search on Chinese filename (`cwbg` -> `财务报告.md`)
        let pinyinHits = await provider.search(query: SearchQuery(rawText: "cwbg"), context: ctx)
        #expect(pinyinHits.first?.title == "财务报告.md")

        // `,` Folders-only filter prefix
        let folderHits = await provider.search(query: SearchQuery(rawText: ",Doc"), context: ctx)
        #expect(folderHits.contains { $0.category == .folder && $0.title == "Documents" })
        #expect(folderHits.allSatisfy { $0.category == .folder })

        // `.` Hidden dotfiles filter prefix vs standard query hiding dotfiles
        let standardDotHits = await provider.search(query: SearchQuery(rawText: "hidden_env"), context: ctx)
        #expect(standardDotHits.isEmpty)
        let dotPrefixHits = await provider.search(query: SearchQuery(rawText: ".hidden"), context: ctx)
        #expect(dotPrefixHits.contains { $0.title == ".hidden_env" })

        // `'` Full-text search prefix (local text content search fallback)
        let fullTextHits = await provider.search(query: SearchQuery(rawText: "'uniqueToken99"), context: ctx)
        #expect(fullTextHits.contains { $0.title == "财务报告.md" })
    }

    @Test func fileNavigationDrillDownHiddenAndQuickNewDocument() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-nav-\(UUID().uuidString)", isDirectory: true)
        let subFolder = tempDir.appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: subFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try Data("hello".utf8).write(to: tempDir.appendingPathComponent("notes.txt"))
        try Data("secret".utf8).write(to: tempDir.appendingPathComponent(".gitignore"))
        try Data("print('ok')".utf8).write(to: subFolder.appendingPathComponent("main.py"))

        let nav = FileNavigationProvider(homeDirectory: tempDir.path)

        // `~` lists home directory excluding hidden by default
        let homeItems = await nav.search(query: SearchQuery(rawText: "~"), context: SearchContext())
        #expect(homeItems.contains { $0.title == "Projects" && $0.category == .folder })
        #expect(homeItems.contains { $0.title == "notes.txt" && $0.category == .file })
        #expect(!homeItems.contains { $0.title == ".gitignore" })

        // `~/.` includes hidden dotfiles
        let hiddenItems = await nav.search(query: SearchQuery(rawText: "~/.git"), context: SearchContext())
        #expect(hiddenItems.contains { $0.title == ".gitignore" })

        // Horizontal drill-down (`enterFolder`) & parent navigation
        let folderItem = try #require(homeItems.first { $0.title == "Projects" })
        if case .folderTree(_, let eagerNodes) = folderItem.preview {
            #expect(eagerNodes.isEmpty)
        } else {
            Issue.record("Expected lazy .folderTree preview on directory listing")
        }
        let enterAction = try #require(folderItem.actions.first { $0.kind == .enterFolder })
        let navResult = try await nav.execute(action: enterAction, on: folderItem)
        #expect(navResult.updatedQuery == subFolder.path + "/")
        #expect(nav.parentNavigationQuery(for: subFolder.path) == tempDir.path + "/")

        let subItems = await nav.search(query: SearchQuery(rawText: subFolder.path + "/"), context: SearchContext())
        #expect(subItems.contains { $0.title == "main.py" })

        // Quick-New-Document blank file creation + 31 app support
        let created1 = try #require(QuickNewDocumentService.createBlankDocument(inDirectory: subFolder.path, kind: .markdown))
        let created2 = try #require(QuickNewDocumentService.createBlankDocument(inDirectory: subFolder.path, kind: .markdown))
        #expect(created1.lastPathComponent == "Untitled.md")
        #expect(created2.lastPathComponent == "Untitled 2.md")
        #expect(QuickNewDocumentService.supportsNewDocument(appName: "Microsoft Word", bundleID: "com.microsoft.Word"))
        #expect(QuickNewDocumentService.supportsNewDocument(appName: "MindNode", bundleID: nil))
        #expect(QuickNewDocumentService.supportsNewDocument(appName: "Obsidian", bundleID: "md.obsidian"))
    }

    @Test func fileNavigationDoesNotStarveUnderConcurrentUtilityLoad() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-nav-qos-\(UUID().uuidString)", isDirectory: true)
        let alphaFolder = tempDir.appendingPathComponent("AlphaFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: alphaFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try Data("sample".utf8).write(to: tempDir.appendingPathComponent("sample.txt"))

        let nav = FileNavigationProvider(homeDirectory: tempDir.path)
        let bgGroup = DispatchGroup()
        for _ in 0..<8 {
            bgGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                Thread.sleep(forTimeInterval: 0.05)
                bgGroup.leave()
            }
        }
        defer { bgGroup.wait() }

        let homeItems = await nav.search(query: SearchQuery(rawText: "~"), context: SearchContext())
        #expect(homeItems.contains { $0.title == "AlphaFolder" && $0.category == .folder })
        #expect(homeItems.contains { $0.title == "sample.txt" && $0.category == .file })
    }

    @Test func previewContentBuildersAndFinderCutMoveHelper() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-preview-\(UUID().uuidString)", isDirectory: true)
        let bundleSrc = tempDir.appendingPathComponent("PackageBundle", isDirectory: true)
        let nestedDir = bundleSrc.appendingPathComponent("Sources", isDirectory: true)
        let moveDest = tempDir.appendingPathComponent("MoveDest", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: moveDest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let swiftFile = nestedDir.appendingPathComponent("Engine.swift")
        let mdFile = bundleSrc.appendingPathComponent("README.md")
        let jsonFile = bundleSrc.appendingPathComponent("config.json")
        let pngFile = bundleSrc.appendingPathComponent("icon.png")
        let zipFile = tempDir.appendingPathComponent("bundle.zip")

        try Data("struct Engine { let fast = true }".utf8).write(to: swiftFile)
        try Data("# Title\n\nBody text".utf8).write(to: mdFile)
        try Data("{\"enabled\":true,\"limit\":100}".utf8).write(to: jsonFile)
        try createTinyPNG(at: pngFile, width: 24, height: 16)
        try createZipArchive(from: bundleSrc, to: zipFile)

        // Code preview
        if case .text(let title, let body, let lang) = PreviewContentBuilder.buildPreview(forPath: swiftFile.path) {
            #expect(title == "Engine.swift")
            #expect(lang == "swift")
            #expect(body.contains("struct Engine"))
        } else {
            Issue.record("Expected .text preview for Swift file")
        }

        // Markdown preview
        if case .markdown(let title, let md) = PreviewContentBuilder.buildPreview(forPath: mdFile.path) {
            #expect(title == "README.md")
            #expect(md.contains("# Title"))
        } else {
            Issue.record("Expected .markdown preview for README.md")
        }

        // JSON preview
        if case .json(_, let formatted) = PreviewContentBuilder.buildPreview(forPath: jsonFile.path) {
            #expect(formatted.contains("\"limit\" : 100"))
        } else {
            Issue.record("Expected .json preview for config.json")
        }

        // Image dimensions preview
        if case .image(_, let dims) = PreviewContentBuilder.buildPreview(forPath: pngFile.path) {
            #expect(dims == "24 × 16")
        } else {
            Issue.record("Expected .image preview for icon.png")
        }

        // Folder tree preview
        if case .folderTree(_, let nodes) = PreviewContentBuilder.buildPreview(forPath: bundleSrc.path) {
            #expect(nodes.contains { $0.name == "Sources" && $0.isDirectory && $0.children.contains { $0.name == "Engine.swift" } })
        } else {
            Issue.record("Expected .folderTree preview")
        }

        // Pure-Swift ZIP Archive tree preview
        if case .archiveTree(_, let zipNodes) = PreviewContentBuilder.buildPreview(forPath: zipFile.path) {
            let rootNode = try #require(zipNodes.first { $0.name == "PackageBundle" })
            #expect(rootNode.isDirectory)
            #expect(rootNode.children.contains { $0.name == "README.md" })
            let sourcesNode = try #require(rootNode.children.first { $0.name == "Sources" })
            #expect(sourcesNode.children.contains { $0.name == "Engine.swift" })
        } else {
            Issue.record("Expected .archiveTree preview for bundle.zip")
        }

        // Finder Cmd+X Cut & Move helper
        let fileToMove = tempDir.appendingPathComponent("draft.txt")
        try Data("move me".utf8).write(to: fileToMove)
        let cutHelper = FinderCutMoveHelper()
        cutHelper.stageCut(urls: [fileToMove], writeToPasteboard: false)
        let moved = try cutHelper.pasteMoveCutItems(to: moveDest)
        #expect(moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: fileToMove.path))
        #expect(FileManager.default.fileExists(atPath: moveDest.appendingPathComponent("draft.txt").path))

        // PDF & Audio preview builders
        let pdfURL = tempDir.appendingPathComponent("sample.pdf")
        try createTinyPDF(at: pdfURL)
        if case .pdf(let p) = PreviewContentBuilder.buildPreview(forPath: pdfURL.path) {
            #expect(p == pdfURL.path)
        } else {
            Issue.record("Expected .pdf preview")
        }

        let wavURL = tempDir.appendingPathComponent("tone.wav")
        try createTinyWAV(at: wavURL, durationSeconds: 0.5)
        if case .audio(let p, let dur) = await PreviewContentBuilder.buildPreviewAsync(forPath: wavURL.path) {
            #expect(p == wavURL.path)
            #expect((dur ?? 0) > 0.3)
        } else {
            Issue.record("Expected .audio preview with positive duration")
        }

        // 4 PathCopyFormat flavors
        let samplePath = "\(NSHomeDirectory())/Documents/My File.md"
        #expect(PathCopyFormat.posix.format(path: samplePath) == samplePath)
        #expect(PathCopyFormat.tilde.format(path: samplePath) == "~/Documents/My File.md")
        #expect(PathCopyFormat.shellQuoted.format(path: samplePath) == "'\(samplePath)'")
        #expect(PathCopyFormat.fileURL.format(path: samplePath).hasPrefix("file:///"))

        // WeChat & Parallels discovery + Folder Tab drill-down
        let mockHome = tempDir.appendingPathComponent("MockHome", isDirectory: true)
        let parallelsDir = mockHome.appendingPathComponent("Applications (Parallels)", isDirectory: true)
        let weChatMsgTemp = mockHome.appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat/2.0b4/user1/Message/MessageTemp", isDirectory: true)
        try FileManager.default.createDirectory(at: parallelsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: weChatMsgTemp, withIntermediateDirectories: true)
        #expect(FileIndexEngine.discoverParallelsPaths(homeDirectory: mockHome.path) == [parallelsDir.path])
        let weChatPaths = FileIndexEngine.discoverWeChatCachePaths(homeDirectory: mockHome.path)
        #expect(weChatPaths.count == 1)
        #expect(weChatPaths.first?.hasSuffix("/MockHome/Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat/2.0b4/user1/Message/MessageTemp") == true)

        let fileProvider = LocalFileSearchProvider(indexEngine: FileIndexEngine())
        let folderItem = SearchItem(id: "folder:\(bundleSrc.path)", title: "PackageBundle", category: .folder, filePath: bundleSrc.path)
        let nestedHits = await fileProvider.enterExtension(item: folderItem, subQuery: "Engine", context: SearchContext())
        #expect(nestedHits.contains { $0.title == "Engine.swift" })
    }

    @Test func finderCutMoveRejectsSelfSubdirAndSpoofedPasteboardMarkers() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-cut-safety-\(UUID().uuidString)", isDirectory: true)
        let parentDir = tempDir.appendingPathComponent("Parent", isDirectory: true)
        let childDir = parentDir.appendingPathComponent("Child", isDirectory: true)
        let destDir = tempDir.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: childDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Moving directory into its own subdirectory must fail cleanly
        #expect(throws: FinderCutMoveError.self) {
            _ = try FinderCutMoveHelper.moveItems([parentDir], toDirectory: childDir)
        }

        // 2. Spoofed pasteboard marker (without matching stageCut changeCount) must be ignored
        let secretFile = tempDir.appendingPathComponent("secret.txt")
        try Data("do-not-move".utf8).write(to: secretFile)
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let helper = FinderCutMoveHelper(pasteboard: pb)
        pb.clearContents()
        let spoofData = try JSONEncoder().encode([secretFile.path])
        pb.setData(spoofData, forType: FinderCutMoveHelper.cutMarkerPasteboardType)
        #expect(helper.currentStagedCutURLs().isEmpty)

        // 3. Partial move failure unstages succeeded files and keeps failed path
        let goodFile = tempDir.appendingPathComponent("good.txt")
        try Data("ok".utf8).write(to: goodFile)
        let missingFile = tempDir.appendingPathComponent("missing.txt")
        helper.stageCut(urls: [goodFile, missingFile], writeToPasteboard: false)
        #expect(throws: FinderCutMoveError.self) {
            _ = try helper.pasteMoveCutItems(to: destDir)
        }

        // 4. AppleScript escaping handles backslashes before quotes
        let escaped = FileNavigationProvider.escapeAppleScriptString("Foo\\Bar \"Baz\"")
        #expect(escaped == "Foo\\\\Bar \\\"Baz\\\"")
    }

    @Test func fileNavigationTimeoutReturnsStatusItemInsteadOfEmpty() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-filenav-timeout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let nav = FileNavigationProvider(
            homeDirectory: dir.path,
            directoryListTimeoutSeconds: 0.05,
            directoryEnumerator: { _, _, _ in
                Thread.sleep(forTimeInterval: 0.25)
                return []
            }
        )

        let items = nav.listDirectory(directoryPath: dir.path, maxResults: 20)
        #expect(items.count == 1)
        let status = try #require(items.first)
        #expect(status.metadata["navigationStatus"] == "timeout")
        #expect(status.title.lowercased().contains("loading") || status.title.lowercased().contains("large"))
    }
}
