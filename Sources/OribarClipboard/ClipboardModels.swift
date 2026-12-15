import AppKit
import Foundation
import OribarCore

public enum ClipboardError: Error, LocalizedError, Equatable {
    case itemNotFound(String)
    case emptyPayload
    case invalidEditTarget(String)
    case emptyMergeSelection
    case exportFailed(String)
    case snippetNotFound(String)
    case snippetDisabled(String)
    case emptySnippet
    case invalidSnippetArchive(String)
    case scriptExecutionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .itemNotFound(let id): return "Clipboard item not found: \(id)"
        case .emptyPayload: return "Clipboard payload is empty"
        case .invalidEditTarget(let id): return "Clipboard item \(id) does not support inline text editing"
        case .emptyMergeSelection: return "No clipboard items selected for merging"
        case .exportFailed(let reason): return "Clipboard export failed: \(reason)"
        case .snippetNotFound(let id): return "Snippet not found: \(id)"
        case .snippetDisabled(let title): return "Snippet '\(title)' is disabled for safety; enable it in Snippets before running"
        case .emptySnippet: return "Snippet title and content cannot both be empty"
        case .invalidSnippetArchive(let reason): return "Invalid snippet archive: \(reason)"
        case .scriptExecutionFailed(let reason): return "Snippet script failed: \(reason)"
        }
    }
}

/// Content type classification for clipboard categories.
public enum ClipboardItemKind: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case image
    case file
    case link
    case color

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .image: return "Image"
        case .file: return "File"
        case .link: return "Link"
        case .color: return "Color"
        }
    }

    public var chineseDisplayName: String {
        switch self {
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        case .link: return "链接"
        case .color: return "颜色"
        }
    }

    public var systemImageName: String {
        switch self {
        case .text: return "doc.text"
        case .image: return "photo"
        case .file: return "doc"
        case .link: return "link"
        case .color: return "paintpalette"
        }
    }
}

/// Category filter tabs in Clipboard UI (`⌥1..⌥6` + `Pinned`).
public enum ClipboardFilterCategory: String, Codable, Hashable, Sendable, CaseIterable {
    case all
    case image
    case text
    case file
    case link
    case color
    case pinned

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .image: return "Image"
        case .text: return "Text"
        case .file: return "File"
        case .link: return "Link"
        case .color: return "Color"
        case .pinned: return "Pinned"
        }
    }

    public var chineseDisplayName: String {
        switch self {
        case .all: return "全部"
        case .image: return "图片"
        case .text: return "文本"
        case .file: return "文件"
        case .link: return "链接"
        case .color: return "颜色"
        case .pinned: return "置顶"
        }
    }

    /// Shortcut index (`⌥1` All, `⌥2` Image, `⌥3` Text, `⌥4` File, `⌥5` Link, `⌥6` Color).
    public var optionDigitShortcut: Int? {
        switch self {
        case .all: return 1
        case .image: return 2
        case .text: return 3
        case .file: return 4
        case .link: return 5
        case .color: return 6
        case .pinned: return nil
        }
    }

    public func matches(_ item: ClipboardItem) -> Bool {
        switch self {
        case .all: return true
        case .image: return item.kind == .image
        case .text: return item.kind == .text
        case .file: return item.kind == .file
        case .link: return item.kind == .link
        case .color: return item.kind == .color
        case .pinned: return item.isPinned
        }
    }
}

/// Multi-select merge separator modes.
public enum ClipboardMergeSeparator: Codable, Hashable, Sendable {
    case newline
    case continuous
    case space
    case custom(String)

    public var stringValue: String {
        switch self {
        case .newline: return "\n"
        case .continuous: return ""
        case .space: return " "
        case .custom(let s): return s
        }
    }
}

/// Multi-select merge ordering.
public enum ClipboardMergeOrder: String, Codable, Hashable, Sendable, CaseIterable {
    case ascending
    case descending
}

/// Paste behavior when executing a clipboard item.
public enum ClipboardPasteMode: String, Codable, Hashable, Sendable, CaseIterable {
    case automatic
    case plainText
    case formatted
}

/// Supported clipboard history retention capacity presets (`200`, `500`, `1000`, `2000`, `unlimited`).
public enum ClipboardCapacityPreset: Int, Codable, Hashable, Sendable, CaseIterable {
    case items200 = 200
    case items500 = 500
    case items1000 = 1000
    case items2000 = 2000
    case unlimited = 0

    public var maxUnpinnedItems: Int? {
        rawValue > 0 ? rawValue : nil
    }
}

/// Configuration controlling `ClipboardStore` retention, filtering, and monitoring behavior.
public struct ClipboardConfiguration: Codable, Hashable, Sendable {
    public var maxItems: Int // 0 = unlimited
    public var retentionDays: Int // 0 = unlimited
    public var defaultPlainText: Bool
    public var pureTextCopyMode: Bool
    public var recordHandoffClipboard: Bool
    public var ignoredBundleIDs: Set<String>
    public var firstRowHighlight: ClipboardFirstRowHighlight
    public var pollingInterval: TimeInterval
    public var autoOCRImages: Bool

    public static let extendedDefaultIgnoredBundleIDs: Set<String> = Set(
        SettingsSnapshot.defaultClipboardIgnoredBundleIDs + [
            "com.bitwarden.desktop",
            "com.1password.1password",
            "com.agilebits.onepassword-osx",
            "org.keepassxc.keepassxc",
            "com.lastpass.LastPass",
            "com.dashlane.Dashlane"
        ]
    )

    public init(
        maxItems: Int = 500,
        retentionDays: Int = 60,
        defaultPlainText: Bool = true,
        pureTextCopyMode: Bool = false,
        recordHandoffClipboard: Bool = true,
        ignoredBundleIDs: Set<String> = ClipboardConfiguration.extendedDefaultIgnoredBundleIDs,
        firstRowHighlight: ClipboardFirstRowHighlight = .firstRow,
        pollingInterval: TimeInterval = 0.25,
        autoOCRImages: Bool = false
    ) {
        self.maxItems = maxItems
        self.retentionDays = retentionDays
        self.defaultPlainText = defaultPlainText
        self.pureTextCopyMode = pureTextCopyMode
        self.recordHandoffClipboard = recordHandoffClipboard
        self.ignoredBundleIDs = ignoredBundleIDs
        self.firstRowHighlight = firstRowHighlight
        self.pollingInterval = pollingInterval
        self.autoOCRImages = autoOCRImages
    }

    public init(snapshot: SettingsSnapshot) {
        self.init(
            maxItems: snapshot.clipboardCapacity,
            retentionDays: snapshot.clipboardRetentionDays,
            defaultPlainText: snapshot.clipboardDefaultPlainText,
            pureTextCopyMode: snapshot.clipboardPureTextCopyMode,
            recordHandoffClipboard: true,
            ignoredBundleIDs: Set(snapshot.clipboardIgnoredBundleIDs),
            firstRowHighlight: snapshot.clipboardFirstRowHighlight,
            pollingInterval: 0.25,
            autoOCRImages: false
        )
    }
}

/// Persistent clipboard history entry supporting List View, Fixed-Row View, and Card View.
public struct ClipboardItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var kind: ClipboardItemKind
    public var plainText: String
    public var rtfData: Data?
    public var htmlString: String?
    public var imageRelativePath: String?
    public var thumbnailRelativePath: String?
    public var imageData: Data?
    public var thumbnailData: Data?
    public var imagePixelWidth: Int?
    public var imagePixelHeight: Int?
    public var ocrText: String?
    public var fileURLs: [String]
    public var fileUTIs: [String]
    public var webURL: String?
    public var colorHex: String?
    public var colorDisplayString: String?
    public var sourceBundleID: String?
    public var sourceAppName: String?
    public var isFromHandoff: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var lastUsedAt: Date
    public var isPinned: Bool
    public var groupID: String?
    public var characterCount: Int
    public var lineCount: Int
    public var byteSize: Int
    public var contentHash: String

    public init(
        id: String = UUID().uuidString,
        kind: ClipboardItemKind,
        plainText: String,
        rtfData: Data? = nil,
        htmlString: String? = nil,
        imageRelativePath: String? = nil,
        thumbnailRelativePath: String? = nil,
        imageData: Data? = nil,
        thumbnailData: Data? = nil,
        imagePixelWidth: Int? = nil,
        imagePixelHeight: Int? = nil,
        ocrText: String? = nil,
        fileURLs: [String] = [],
        fileUTIs: [String] = [],
        webURL: String? = nil,
        colorHex: String? = nil,
        colorDisplayString: String? = nil,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        isFromHandoff: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastUsedAt: Date = Date(),
        isPinned: Bool = false,
        groupID: String? = nil,
        characterCount: Int? = nil,
        lineCount: Int? = nil,
        byteSize: Int? = nil,
        contentHash: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.plainText = plainText
        self.rtfData = rtfData
        self.htmlString = htmlString
        self.imageRelativePath = imageRelativePath
        self.thumbnailRelativePath = thumbnailRelativePath
        self.imageData = imageData
        self.thumbnailData = thumbnailData
        self.imagePixelWidth = imagePixelWidth
        self.imagePixelHeight = imagePixelHeight
        self.ocrText = ocrText
        self.fileURLs = fileURLs
        self.fileUTIs = fileUTIs
        self.webURL = webURL
        self.colorHex = colorHex
        self.colorDisplayString = colorDisplayString
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.isFromHandoff = isFromHandoff
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastUsedAt = lastUsedAt
        self.isPinned = isPinned
        self.groupID = groupID
        self.characterCount = characterCount ?? plainText.count
        self.lineCount = lineCount ?? (plainText.isEmpty ? 0 : plainText.components(separatedBy: .newlines).count)
        self.byteSize = byteSize ?? plainText.utf8.count
        self.contentHash = contentHash
    }

    public var hasRichFormatting: Bool {
        rtfData != nil || htmlString != nil
    }

    public var searchableText: String {
        var parts: [String] = [plainText]
        if let ocrText, !ocrText.isEmpty { parts.append(ocrText) }
        if let webURL, !webURL.isEmpty, webURL != plainText { parts.append(webURL) }
        if let colorHex, !colorHex.isEmpty, colorHex != plainText { parts.append(colorHex) }
        if !fileURLs.isEmpty {
            let fileNames = fileURLs.map { URL(fileURLWithPath: $0).lastPathComponent }
            parts.append(contentsOf: fileNames)
        }
        if let sourceAppName, !sourceAppName.isEmpty { parts.append(sourceAppName) }
        return parts.joined(separator: " ")
    }

    public func previewLines(maxLines: Int = 5) -> [String] {
        guard maxLines > 0 else { return [] }
        let lines = plainText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.isEmpty {
            return plainText.isEmpty ? [] : [plainText]
        }
        return Array(lines.prefix(maxLines))
    }

    public var singleLineSummary: String {
        switch kind {
        case .image:
            if let w = imagePixelWidth, let h = imagePixelHeight {
                return ocrText?.isEmpty == false ? "\(w)×\(h) · \(ocrText!)" : "Image \(w)×\(h)"
            }
            return ocrText?.isEmpty == false ? ocrText! : "Image"
        case .file:
            let names = fileURLs.map { URL(fileURLWithPath: $0).lastPathComponent }
            if names.count > 1 {
                return "\(names[0]) (+\(names.count - 1) more)"
            }
            return names.first ?? plainText
        case .color:
            return colorHex ?? plainText
        case .link, .text:
            let collapsed = plainText
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return collapsed
        }
    }

    public var metricsSummary: String {
        switch kind {
        case .image:
            let dims = (imagePixelWidth != nil && imagePixelHeight != nil) ? "\(imagePixelWidth!)×\(imagePixelHeight!)" : "Image"
            return "\(dims) · \(ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file))"
        case .file:
            let countLabel = fileURLs.count == 1 ? "1 file" : "\(fileURLs.count) files"
            return "\(countLabel) · \(ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file))"
        case .text, .link, .color:
            let charLabel = characterCount == 1 ? "1 char" : "\(characterCount) chars"
            if lineCount > 1 {
                return "\(charLabel) · \(lineCount) lines"
            }
            return charLabel
        }
    }

    /// Presentation model tailored for Dynamic & Fixed-Row List View (`OribarUI`).
    public var listPresentation: ClipboardListRowPresentation {
        let preview = previewLines(maxLines: 5).joined(separator: "\n")
        return ClipboardListRowPresentation(
            id: id,
            kind: kind,
            singleLineTitle: singleLineSummary,
            multiLinePreview: preview.isEmpty ? singleLineSummary : preview,
            subtitle: metricsSummary,
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            colorHex: colorHex,
            imageWidth: imagePixelWidth,
            imageHeight: imagePixelHeight,
            isPinned: isPinned,
            isFromHandoff: isFromHandoff,
            hasRichFormatting: hasRichFormatting,
            timestamp: lastUsedAt
        )
    }

    /// Presentation model tailored for Horizontal Card View (`156 × 150 pt` cards).
    public var cardPresentation: ClipboardCardPresentation {
        let body = previewLines(maxLines: 7).joined(separator: "\n")
        return ClipboardCardPresentation(
            id: id,
            kind: kind,
            headline: singleLineSummary,
            bodyText: body.isEmpty ? singleLineSummary : body,
            footerMetrics: metricsSummary,
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            colorHex: colorHex,
            imageWidth: imagePixelWidth,
            imageHeight: imagePixelHeight,
            fileCount: fileURLs.count,
            isPinned: isPinned,
            isFromHandoff: isFromHandoff,
            timestamp: lastUsedAt
        )
    }
}

public struct ClipboardListRowPresentation: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: ClipboardItemKind
    public let singleLineTitle: String
    public let multiLinePreview: String
    public let subtitle: String
    public let sourceBundleID: String?
    public let sourceAppName: String?
    public let colorHex: String?
    public let imageWidth: Int?
    public let imageHeight: Int?
    public let isPinned: Bool
    public let isFromHandoff: Bool
    public let hasRichFormatting: Bool
    public let timestamp: Date
}

public struct ClipboardCardPresentation: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: ClipboardItemKind
    public let headline: String
    public let bodyText: String
    public let footerMetrics: String
    public let sourceBundleID: String?
    public let sourceAppName: String?
    public let colorHex: String?
    public let imageWidth: Int?
    public let imageHeight: Int?
    public let fileCount: Int
    public let isPinned: Bool
    public let isFromHandoff: Bool
    public let timestamp: Date
}

public struct ClipboardSearchMatch: Identifiable, Hashable, Sendable {
    public var id: String { item.id }
    public let item: ClipboardItem
    public let score: Double
    public let matchRanges: [MatchRange]

    public init(item: ClipboardItem, score: Double, matchRanges: [MatchRange] = []) {
        self.item = item
        self.score = score
        self.matchRanges = matchRanges
    }
}

public struct ClipboardAppStorageStats: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let appName: String
    public let itemCount: Int
    public let totalBytes: Int64

    public init(bundleID: String, appName: String, itemCount: Int, totalBytes: Int64) {
        self.bundleID = bundleID
        self.appName = appName
        self.itemCount = itemCount
        self.totalBytes = totalBytes
    }
}

/// Drag-and-Drop export bundle generated by `ClipboardStore` for dragging out to Finder or external apps.
public struct ClipboardDragPayload: Sendable {
    public let itemIDs: [String]
    public let fileURLs: [URL]
    public let plainText: String?
    public let primaryImageData: Data?

    public init(itemIDs: [String], fileURLs: [URL], plainText: String?, primaryImageData: Data?) {
        self.itemIDs = itemIDs
        self.fileURLs = fileURLs
        self.plainText = plainText
        self.primaryImageData = primaryImageData
    }

    public func makePasteboardItems() -> [NSPasteboardItem] {
        if !fileURLs.isEmpty {
            return fileURLs.map { url in
                let pbItem = NSPasteboardItem()
                pbItem.setString(url.absoluteString, forType: .fileURL)
                pbItem.setString(url.path, forType: .string)
                return pbItem
            }
        }
        if let primaryImageData, !primaryImageData.isEmpty {
            let pbItem = NSPasteboardItem()
            pbItem.setData(primaryImageData, forType: .png)
            if let plainText, !plainText.isEmpty {
                pbItem.setString(plainText, forType: .string)
            }
            return [pbItem]
        }
        if let plainText {
            let pbItem = NSPasteboardItem()
            pbItem.setString(plainText, forType: .string)
            return [pbItem]
        }
        return []
    }
}
