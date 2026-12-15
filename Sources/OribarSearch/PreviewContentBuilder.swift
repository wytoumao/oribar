import AVFoundation
import Foundation
import OribarCore
import ImageIO
import UniformTypeIdentifiers

/// Builds rich `PreviewContent` payloads for files, folders, `.zip`/`.tar` archives, code, markdown,
/// images, PDFs, audio, and video assets.
public enum PreviewContentBuilder {
    public static let markdownExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mkdown", "mdx", "rmd"
    ]

    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "svg", "icns"
    ]

    public static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "flac", "aiff", "aif", "ogg", "opus", "caf"
    ]

    public static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "ts"
    ]

    public static let archiveExtensions: Set<String> = [
        "zip", "cbz", "jar", "ipa", "tar", "tgz", "gz"
    ]

    public static let sourceCodeLanguages: [String: String] = [
        "swift": "swift",
        "py": "python", "pyw": "python",
        "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "jsx",
        "ts": "typescript", "tsx": "tsx",
        "json": "json", "jsonl": "json",
        "yaml": "yaml", "yml": "yaml",
        "toml": "toml",
        "xml": "xml", "plist": "xml", "svg": "xml", "xib": "xml", "storyboard": "xml", "entitlements": "xml",
        "html": "html", "htm": "html", "vue": "vue", "svelte": "svelte",
        "css": "css", "scss": "scss", "sass": "sass", "less": "less",
        "rs": "rust",
        "go": "go",
        "c": "c", "h": "c",
        "cpp": "cpp", "cc": "cpp", "cxx": "cpp", "hpp": "cpp", "hh": "cpp",
        "m": "objectivec", "mm": "objectivec",
        "java": "java",
        "kt": "kotlin", "kts": "kotlin",
        "cs": "csharp", "fsx": "fsharp",
        "rb": "ruby", "rake": "ruby", "gemspec": "ruby",
        "php": "php",
        "sh": "bash", "bash": "bash", "zsh": "zsh", "fish": "fish", "csh": "csh", "ksh": "ksh",
        "sql": "sql", "cql": "sql",
        "lua": "lua",
        "pl": "perl", "pm": "perl",
        "r": "r",
        "dart": "dart",
        "ex": "elixir", "exs": "elixir",
        "erl": "erlang", "hrl": "erlang",
        "hs": "haskell", "lhs": "haskell",
        "ml": "ocaml", "mli": "ocaml",
        "scala": "scala",
        "clj": "clojure", "el": "lisp", "lisp": "lisp",
        "tex": "latex", "latex": "latex", "bib": "bibtex",
        "proto": "protobuf",
        "graphql": "graphql", "graphqls": "graphql",
        "applescript": "applescript",
        "cmake": "cmake", "mk": "makefile", "mak": "makefile",
        "diff": "diff", "patch": "diff",
        "ini": "ini", "conf": "ini", "cfg": "ini",
        "strings": "ini", "pbxproj": "text",
        "txt": "plaintext", "log": "plaintext", "csv": "csv", "tsv": "tsv", "env": "dotenv",
        "gitignore": "plaintext", "editorconfig": "ini", "dockerfile": "dockerfile"
    ]

    /// Synchronously builds `PreviewContent` for any filesystem path (safe to call off main thread).
    public static func buildPreview(
        forPath path: String,
        maxTextBytes: Int = 65_536,
        maxFolderDepth: Int = 3,
        maxFolderNodes: Int = 250,
        excludedFolderNames: Set<String> = ["node_modules", ".git", ".build"]
    ) -> PreviewContent {
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            return .none
        }

        if isDir.boolValue {
            let ext = url.pathExtension.lowercased()
            if ext == "app" || ext == "prefpane" {
                return buildBundleMetadataPreview(at: url)
            }
            let nodes = buildFolderTree(
                at: url,
                maxDepth: maxFolderDepth,
                maxNodes: maxFolderNodes,
                excludedFolderNames: excludedFolderNames
            )
            return .folderTree(path: path, nodes: nodes)
        }

        let ext = url.pathExtension.lowercased()
        let fileName = url.lastPathComponent

        if ext == "pdf" {
            return .pdf(path: path)
        }

        if imageExtensions.contains(ext) {
            return .image(path: path, dimensions: readImageDimensions(at: url))
        }

        if audioExtensions.contains(ext) {
            return .audio(path: path, duration: readMediaDurationSync(at: url))
        }

        if videoExtensions.contains(ext) {
            return .video(path: path, duration: readMediaDurationSync(at: url))
        }

        if archiveExtensions.contains(ext) {
            let nodes = buildArchiveTree(at: url)
            if !nodes.isEmpty {
                return .archiveTree(path: path, nodes: nodes)
            }
        }

        if markdownExtensions.contains(ext) {
            if let text = readTextFile(at: url, maxBytes: maxTextBytes) {
                return .markdown(title: fileName, markdown: text)
            }
        }

        if ext == "json" {
            if let text = readTextFile(at: url, maxBytes: maxTextBytes) {
                if let formatted = formatJSONIfValid(text) {
                    return .json(raw: text, formatted: formatted)
                }
                return .text(title: fileName, body: text, language: "json")
            }
        }

        if let lang = detectedLanguage(forURL: url) {
            if let text = readTextFile(at: url, maxBytes: maxTextBytes) {
                return .text(title: fileName, body: text, language: lang)
            }
        }

        return buildFileMetadataPreview(at: url)
    }

    /// Async variant supporting non-blocking `AVURLAsset` duration lookup for audio/video.
    public static func buildPreviewAsync(forPath path: String) async -> PreviewContent {
        let syncResult = buildPreview(forPath: path)
        switch syncResult {
        case .audio(let p, nil):
            let dur = await readMediaDurationAsync(at: URL(fileURLWithPath: p))
            return .audio(path: p, duration: dur)
        case .video(let p, nil):
            let dur = await readMediaDurationAsync(at: URL(fileURLWithPath: p))
            return .video(path: p, duration: dur)
        default:
            return syncResult
        }
    }

    public static func detectedLanguage(forURL url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if let lang = sourceCodeLanguages[ext] {
            return lang
        }
        let lowerName = url.lastPathComponent.lowercased()
        if lowerName == "makefile" || lowerName == "gnumakefile" { return "makefile" }
        if lowerName == "dockerfile" { return "dockerfile" }
        if lowerName == "readme" || lowerName == "license" || lowerName == "changelog" { return "plaintext" }
        if let utType = UTType(filenameExtension: ext),
           utType.conforms(to: .sourceCode) || utType.conforms(to: .plainText) {
            return ext.isEmpty ? "plaintext" : ext
        }
        return nil
    }

    public static func readImageDimensions(at url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return "\(width) × \(height)"
    }

    public static func readMediaDurationSync(at url: URL) -> TimeInterval? {
        final class DurationBox: @unchecked Sendable { var value: TimeInterval? }
        let box = DurationBox()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = await readMediaDurationAsync(at: url)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 0.35)
        return box.value
    }

    public static func readMediaDurationAsync(at url: URL) async -> TimeInterval? {
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite && seconds > 0 {
                return seconds
            }
        }
        return nil
    }

    // MARK: - Folder Tree Builder

    public static func buildFolderTree(
        at url: URL,
        maxDepth: Int = 3,
        maxNodes: Int = 250,
        excludedFolderNames: Set<String> = ["node_modules", ".git", ".build"]
    ) -> [PreviewTreeNode] {
        var remainingBudget = maxNodes
        return buildFolderChildren(
            at: url,
            depth: 0,
            maxDepth: maxDepth,
            remainingBudget: &remainingBudget,
            excludedFolderNames: excludedFolderNames
        )
    }

    private static func buildFolderChildren(
        at url: URL,
        depth: Int,
        maxDepth: Int,
        remainingBudget: inout Int,
        excludedFolderNames: Set<String>
    ) -> [PreviewTreeNode] {
        guard depth < maxDepth, remainingBudget > 0 else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let sorted = contents.sorted { lhs, rhs in
            let lDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let rDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if lDir != rDir { return lDir && !rDir }
            return lhs.lastPathComponent.localizedCaseInsensitiveCompare(rhs.lastPathComponent) == .orderedAscending
        }

        var nodes: [PreviewTreeNode] = []
        for childURL in sorted {
            guard remainingBudget > 0 else { break }
            let vals = try? childURL.resourceValues(forKeys: Set(keys))
            let isDirectory = (vals?.isDirectory ?? false) && !(vals?.isPackage ?? false)
            let name = childURL.lastPathComponent
            if isDirectory && excludedFolderNames.contains(name) {
                continue
            }
            remainingBudget -= 1
            let children: [PreviewTreeNode] = isDirectory
                ? buildFolderChildren(
                    at: childURL,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    remainingBudget: &remainingBudget,
                    excludedFolderNames: excludedFolderNames
                )
                : []
            nodes.append(PreviewTreeNode(
                id: childURL.path,
                name: name,
                isDirectory: isDirectory,
                sizeBytes: isDirectory ? nil : vals?.fileSize.map { Int64($0) },
                modifiedAt: vals?.contentModificationDate,
                children: children
            ))
        }
        return nodes
    }

    // MARK: - Archive Tree Builder (Pure-Swift ZIP Central Directory + tar/unzip fallback)

    public struct ArchiveEntry: Sendable, Hashable {
        public let path: String
        public let isDirectory: Bool
        public let sizeBytes: Int64?
        public let modifiedAt: Date?
    }

    public static func buildArchiveTree(at url: URL) -> [PreviewTreeNode] {
        let ext = url.pathExtension.lowercased()
        let entries: [ArchiveEntry]
        if ext == "zip" || ext == "cbz" || ext == "jar" || ext == "ipa" {
            let parsed = parseZipEntries(at: url)
            if !parsed.isEmpty {
                entries = parsed
            } else {
                entries = listZipViaTool(at: url)
            }
        } else if ext == "tar" || ext == "tgz" || ext == "gz" {
            entries = listTarViaTool(at: url)
        } else {
            entries = []
        }
        return buildTree(from: entries, rootPrefix: url.path)
    }

    /// Parses a `.zip` file's Central Directory directly from disk without spawning subprocesses.
    public static func parseZipEntries(at url: URL) -> [ArchiveEntry] {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              data.count >= 22 else {
            return []
        }

        // Locate End of Central Directory signature (0x06054b50 -> bytes 50 4B 05 06)
        let minSearchStart = max(0, data.count - 65_557)
        var eocdOffset: Int?
        var cursor = data.count - 22
        while cursor >= minSearchStart {
            if data[cursor] == 0x50,
               data[cursor + 1] == 0x4B,
               data[cursor + 2] == 0x05,
               data[cursor + 3] == 0x06 {
                eocdOffset = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd = eocdOffset else { return [] }

        let totalEntries = Int(readUInt16LE(data, at: eocd + 10))
        let centralDirSize = Int(readUInt32LE(data, at: eocd + 12))
        let centralDirOffset = Int(readUInt32LE(data, at: eocd + 16))
        guard centralDirOffset >= 0,
              centralDirOffset + centralDirSize <= data.count else {
            return []
        }

        var entries: [ArchiveEntry] = []
        entries.reserveCapacity(min(totalEntries, 4096))

        var pos = centralDirOffset
        let end = centralDirOffset + centralDirSize
        while pos + 46 <= end && entries.count < 10_000 {
            // Central Directory File Header signature: 0x02014b50 -> 50 4B 01 02
            guard data[pos] == 0x50,
                  data[pos + 1] == 0x4B,
                  data[pos + 2] == 0x01,
                  data[pos + 3] == 0x02 else {
                break
            }

            let flags = readUInt16LE(data, at: pos + 8)
            let dosTime = readUInt16LE(data, at: pos + 12)
            let dosDate = readUInt16LE(data, at: pos + 14)
            let uncompressedSize = Int64(readUInt32LE(data, at: pos + 24))
            let nameLen = Int(readUInt16LE(data, at: pos + 28))
            let extraLen = Int(readUInt16LE(data, at: pos + 30))
            let commentLen = Int(readUInt16LE(data, at: pos + 32))
            let externalAttrs = readUInt32LE(data, at: pos + 38)

            let nameStart = pos + 46
            let nextPos = nameStart + nameLen + extraLen + commentLen
            guard nextPos <= data.count else { break }

            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let encoding: String.Encoding = (flags & (1 << 11)) != 0 ? .utf8 : .isoLatin1
            let rawName = String(data: nameData, encoding: encoding)
                ?? String(data: nameData, encoding: .utf8)
                ?? ""

            let isDir = rawName.hasSuffix("/") || ((externalAttrs & 0x10) != 0)
            let cleanedName = rawName.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !cleanedName.isEmpty && !cleanedName.hasPrefix("__MACOSX") {
                entries.append(ArchiveEntry(
                    path: cleanedName,
                    isDirectory: isDir,
                    sizeBytes: isDir ? nil : uncompressedSize,
                    modifiedAt: decodeDOSTimestamp(date: dosDate, time: dosTime)
                ))
            }

            pos = nextPos
        }

        return entries
    }

    public static func buildTree(from entries: [ArchiveEntry], rootPrefix: String = "") -> [PreviewTreeNode] {
        final class MutableNode {
            let name: String
            var fullPath: String
            var isDirectory: Bool
            var sizeBytes: Int64?
            var modifiedAt: Date?
            var children: [String: MutableNode] = [:]

            init(name: String, fullPath: String, isDirectory: Bool) {
                self.name = name
                self.fullPath = fullPath
                self.isDirectory = isDirectory
            }

            func freeze(prefix: String) -> PreviewTreeNode {
                let sortedChildren = children.values
                    .sorted { lhs, rhs in
                        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory && !rhs.isDirectory }
                        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                    }
                    .map { $0.freeze(prefix: prefix) }
                let idPath = prefix.isEmpty ? fullPath : "\(prefix)#\(fullPath)"
                return PreviewTreeNode(
                    id: idPath,
                    name: name,
                    isDirectory: isDirectory,
                    sizeBytes: sizeBytes,
                    modifiedAt: modifiedAt,
                    children: sortedChildren
                )
            }
        }

        let root = MutableNode(name: "", fullPath: "", isDirectory: true)
        for entry in entries {
            let parts = entry.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
            guard !parts.isEmpty else { continue }
            var cursor = root
            var builtPath = ""
            for (index, part) in parts.enumerated() {
                builtPath = builtPath.isEmpty ? part : "\(builtPath)/\(part)"
                let isLast = (index == parts.count - 1)
                let childIsDir = isLast ? entry.isDirectory : true
                if let existing = cursor.children[part] {
                    if childIsDir { existing.isDirectory = true }
                    if isLast {
                        existing.sizeBytes = entry.sizeBytes ?? existing.sizeBytes
                        existing.modifiedAt = entry.modifiedAt ?? existing.modifiedAt
                    }
                    cursor = existing
                } else {
                    let created = MutableNode(name: part, fullPath: builtPath, isDirectory: childIsDir)
                    if isLast {
                        created.sizeBytes = entry.sizeBytes
                        created.modifiedAt = entry.modifiedAt
                    }
                    cursor.children[part] = created
                    cursor = created
                }
            }
        }

        return root.children.values
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory && !rhs.isDirectory }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            .map { $0.freeze(prefix: rootPrefix) }
    }

    // MARK: - Metadata & Text Helpers

    public static func buildFileMetadataPreview(at url: URL) -> PreviewContent {
        let vals = try? url.resourceValues(forKeys: [
            .fileSizeKey, .creationDateKey, .contentModificationDateKey, .localizedTypeDescriptionKey
        ])
        var rows: [MetadataRow] = []
        if let kind = vals?.localizedTypeDescription {
            rows.append(MetadataRow(label: "Kind", value: kind))
        } else if !url.pathExtension.isEmpty {
            rows.append(MetadataRow(label: "Kind", value: url.pathExtension.uppercased() + " File"))
        }
        if let size = vals?.fileSize {
            rows.append(MetadataRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))
        }
        if let created = vals?.creationDate {
            rows.append(MetadataRow(label: "Created", value: formatDate(created)))
        }
        if let modified = vals?.contentModificationDate {
            rows.append(MetadataRow(label: "Modified", value: formatDate(modified)))
        }
        rows.append(MetadataRow(label: "Path", value: PathCopyFormat.tilde.format(path: url.path)))
        return .metadata(
            title: url.lastPathComponent,
            subtitle: PathCopyFormat.tilde.format(path: url.deletingLastPathComponent().path),
            iconPath: url.path,
            rows: rows
        )
    }

    public static func buildBundleMetadataPreview(at url: URL) -> PreviewContent {
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        let plist = (try? Data(contentsOf: infoURL)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        } ?? [:]
        let vals = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        let version = plist["CFBundleShortVersionString"] as? String ?? plist["CFBundleVersion"] as? String ?? "—"
        let bundleID = plist["CFBundleIdentifier"] as? String ?? "—"
        var rows: [MetadataRow] = [
            MetadataRow(label: "Path", value: PathCopyFormat.tilde.format(path: url.path)),
            MetadataRow(label: "Version", value: version),
            MetadataRow(label: "Bundle ID", value: bundleID)
        ]
        if let created = vals?.creationDate {
            rows.append(MetadataRow(label: "Created", value: formatDate(created)))
        }
        if let modified = vals?.contentModificationDate {
            rows.append(MetadataRow(label: "Modified", value: formatDate(modified)))
        }
        return .metadata(
            title: url.deletingPathExtension().lastPathComponent,
            subtitle: bundleID,
            iconPath: url.path,
            rows: rows
        )
    }

    private static func readTextFile(at url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return nil }
        if let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(data: data, encoding: .isoLatin1)
    }

    private static func formatJSONIfValid(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              JSONSerialization.isValidJSONObject(obj),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let formatted = String(data: pretty, encoding: .utf8) else {
            return nil
        }
        return formatted
    }

    private static func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: date)
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func decodeDOSTimestamp(date: UInt16, time: UInt16) -> Date? {
        var comps = DateComponents()
        comps.year = Int((date >> 9) & 0x7F) + 1980
        comps.month = Int((date >> 5) & 0x0F)
        comps.day = Int(date & 0x1F)
        comps.hour = Int((time >> 11) & 0x1F)
        comps.minute = Int((time >> 5) & 0x3F)
        comps.second = Int(time & 0x1F) * 2
        return Calendar(identifier: .gregorian).date(from: comps)
    }

    private static func listZipViaTool(at url: URL) -> [ArchiveEntry] {
        guard let output = runProcess(executable: "/usr/bin/unzip", arguments: ["-Z", "-1", url.path]) else {
            return []
        }
        return output
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty && !$0.hasPrefix("__MACOSX") }
            .map { line in
                let isDir = line.hasSuffix("/")
                let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return ArchiveEntry(path: cleaned, isDirectory: isDir, sizeBytes: nil, modifiedAt: nil)
            }
            .filter { !$0.path.isEmpty }
    }

    private static func listTarViaTool(at url: URL) -> [ArchiveEntry] {
        guard let output = runProcess(executable: "/usr/bin/tar", arguments: ["-tf", url.path]) else {
            return []
        }
        return output
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }
            .map { line in
                let isDir = line.hasSuffix("/")
                let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return ArchiveEntry(path: cleaned, isDirectory: isDir, sizeBytes: nil, modifiedAt: nil)
            }
            .filter { !$0.path.isEmpty }
    }

    private static func runProcess(executable: String, arguments: [String]) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
