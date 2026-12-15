import Foundation

/// High-level category for a search result displayed in the launcher.
public enum SearchCategory: String, Codable, Hashable, Sendable, CaseIterable {
    case app
    case file
    case folder
    case extensionTool
    case systemCommand
    case directLink
    case bookmark
    case openTab
    case contact
    case note
    case vault
    case snippet
    case clipboard
    case calculator
    case currency
    case devTool
    case windowLayout
    case systemSetting
    case appMenu
    case shortcut
    case webSuggestion

    /// Section bucket used to group results in the launcher list.
    public var sectionGroup: SearchSectionGroup {
        switch self {
        case .app, .extensionTool, .systemCommand, .snippet, .clipboard,
             .calculator, .currency, .devTool, .windowLayout, .systemSetting,
             .appMenu, .shortcut, .note, .vault, .contact, .bookmark, .openTab:
            return .appsAndExtensions
        case .file, .folder:
            return .documents
        case .directLink, .webSuggestion:
            return .defaultWebSearch
        }
    }

    public var localizedSectionTitle: String {
        sectionGroup.displayTitle
    }
}

/// Top-level result grouping shown as sticky/inline headers in the left list.
public enum SearchSectionGroup: String, Codable, Hashable, Sendable {
    case appsAndExtensions
    case documents
    case defaultWebSearch

    public var displayTitle: String {
        switch self {
        case .appsAndExtensions: return "Apps & Extensions"
        case .documents: return "Documents"
        case .defaultWebSearch: return "Default Search"
        }
    }

    public var chineseDisplayTitle: String {
        switch self {
        case .appsAndExtensions: return "应用结果"
        case .documents: return "文档结果"
        case .defaultWebSearch: return "默认搜索"
        }
    }
}

/// UTF-16 character range for highlighting matched substrings in titles/subtitles.
public struct MatchRange: Codable, Hashable, Sendable {
    public let location: Int
    public let length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    public init?(range: Range<String.Index>, in string: String) {
        let utf16 = string.utf16
        guard let lower = range.lowerBound.samePosition(in: utf16),
              let upper = range.upperBound.samePosition(in: utf16) else {
            return nil
        }
        let loc = utf16.distance(from: utf16.startIndex, to: lower)
        let len = utf16.distance(from: lower, to: upper)
        guard len > 0 else { return nil }
        self.location = loc
        self.length = len
    }

    public func stringRange(in string: String) -> Range<String.Index>? {
        let utf16 = string.utf16
        guard location >= 0, length > 0, location + length <= utf16.count else {
            return nil
        }
        let startUTF16 = utf16.index(utf16.startIndex, offsetBy: location)
        let endUTF16 = utf16.index(startUTF16, offsetBy: length)
        guard let start = String.Index(startUTF16, within: string),
              let end = String.Index(endUTF16, within: string) else {
            return nil
        }
        return start..<end
    }
}

/// Action kinds available across apps, files, and extensions.
public enum ActionKind: Codable, Hashable, Sendable {
    case open
    case copy
    case showInFinder
    case copyPath
    case copyMore
    case moveTo
    case copyTo
    case openWith
    case airDrop
    case moveToTrash
    case cdToHere
    case getInfo
    case annotate
    case newDocument
    case quitApp
    case restartApp
    case execute
    case openLink
    case copyLink
    case saveDirectLink
    case enterFolder
    case killProcess
    case forceKillProcess
    case copyResult
    case copyExpression
    case deleteNote
    case runShortcut
    case custom(String)

    public var defaultCommandBadge: String? {
        switch self {
        case .open, .openLink: return "O"
        case .newDocument: return "N"
        case .copy, .copyResult, .copyLink: return "C"
        case .showInFinder: return "↩"
        case .getInfo: return "I"
        case .quitApp: return "Q"
        case .restartApp: return "R"
        case .annotate: return "E"
        case .deleteNote, .moveToTrash: return "D"
        default: return nil
        }
    }
}

/// An action shown in the Bottom Action Dock (or triggered via `Enter`, `⌘+Letter`, or `⌥+Digit`).
public struct ActionItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let kind: ActionKind
    public let title: String
    public let iconName: String
    public let commandBadge: String?
    public let isPrimary: Bool
    public let requiresConfirmation: Bool

    public init(
        id: String,
        kind: ActionKind,
        title: String,
        iconName: String,
        commandBadge: String? = nil,
        isPrimary: Bool = false,
        requiresConfirmation: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.iconName = iconName
        self.commandBadge = commandBadge ?? kind.defaultCommandBadge
        self.isPrimary = isPrimary
        self.requiresConfirmation = requiresConfirmation
    }
}

/// Key/value row rendered inside the right-hand Preview Info view (`⌘L`).
public struct MetadataRow: Codable, Hashable, Sendable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Expandable hierarchy node for folder and archive (`.zip`) previews.
public struct PreviewTreeNode: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isDirectory: Bool
    public let sizeBytes: Int64?
    public let modifiedAt: Date?
    public let children: [PreviewTreeNode]

    public init(
        id: String = UUID().uuidString,
        name: String,
        isDirectory: Bool,
        sizeBytes: Int64? = nil,
        modifiedAt: Date? = nil,
        children: [PreviewTreeNode] = []
    ) {
        self.id = id
        self.name = name
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.children = children
    }
}

/// Trending entry displayed in Direct Link hot-search previews (Baidu/Weibo/Zhihu/Bilibili/Sspai).
public struct HotListEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let rank: Int
    public let title: String
    public let tag: String?
    public let subtitle: String?
    public let urlString: String?

    public init(
        id: String = UUID().uuidString,
        rank: Int,
        title: String,
        tag: String? = nil,
        subtitle: String? = nil,
        urlString: String? = nil
    ) {
        self.id = id
        self.rank = rank
        self.title = title
        self.tag = tag
        self.subtitle = subtitle
        self.urlString = urlString
    }
}

/// Rich preview payload rendered in the right pane of the launcher (`319 pt` wide).
public enum PreviewContent: Codable, Hashable, Sendable {
    case none
    case metadata(title: String, subtitle: String?, iconPath: String?, rows: [MetadataRow])
    case text(title: String, body: String, language: String?)
    case markdown(title: String, markdown: String)
    case image(path: String, dimensions: String?)
    case pdf(path: String)
    case audio(path: String, duration: TimeInterval?)
    case video(path: String, duration: TimeInterval?)
    case archiveTree(path: String, nodes: [PreviewTreeNode])
    case folderTree(path: String, nodes: [PreviewTreeNode])
    case hotList(source: String, items: [HotListEntry], isLive: Bool)
    case systemCommand(keyword: String, needsConfirm: Bool, lastExecuted: Date?)
    case calculator(expression: String, result: String, uppercaseChinese: String?)
    case json(raw: String, formatted: String)
}

/// Unified search result item shared across all `SearchProvider` modules and `OribarUI`.
public struct SearchItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: SearchCategory
    public let iconName: String?
    public let iconPath: String?
    public let filePath: String?
    public let urlString: String?
    public let bundleIdentifier: String?
    public let keywords: [String]
    public let supportsSecondaryMode: Bool
    public let alias: String?
    public var score: Double
    public var matchRanges: [MatchRange]
    public var actions: [ActionItem]
    public var preview: PreviewContent
    public var metadata: [String: String]

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        category: SearchCategory,
        iconName: String? = nil,
        iconPath: String? = nil,
        filePath: String? = nil,
        urlString: String? = nil,
        bundleIdentifier: String? = nil,
        keywords: [String] = [],
        supportsSecondaryMode: Bool = false,
        alias: String? = nil,
        score: Double = 0,
        matchRanges: [MatchRange] = [],
        actions: [ActionItem] = [],
        preview: PreviewContent = .none,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.iconName = iconName
        self.iconPath = iconPath
        self.filePath = filePath
        self.urlString = urlString
        self.bundleIdentifier = bundleIdentifier
        self.keywords = keywords
        self.supportsSecondaryMode = supportsSecondaryMode
        self.alias = alias
        self.score = score
        self.matchRanges = matchRanges
        self.actions = actions
        self.preview = preview
        self.metadata = metadata
    }
}

/// Search modes selectable via Settings, segmented pill, or `⌘T`.
public enum SearchMode: String, Codable, Hashable, Sendable, CaseIterable {
    case hybrid
    case appsFirst
    case docsFirst
}

/// Filter prefixes accessible via typing or the `≡` filter menu.
public enum SearchFilterPrefix: String, Codable, Hashable, Sendable {
    case none = ""
    case fullText = "'"
    case foldersOnly = ","
    case homeDirectory = "~"
    case rootDirectory = "/"
    case hiddenFiles = "."
}

/// Parsed query handed to every `SearchProvider`.
public struct SearchQuery: Codable, Hashable, Sendable {
    public let rawText: String
    public let cleanText: String
    public let andTerms: [String]
    public let orBranches: [[String]]
    public let mode: SearchMode
    public let prefix: SearchFilterPrefix
    public let activeExtensionID: String?
    public let isPathNavigation: Bool

    public init(
        rawText: String,
        mode: SearchMode = .hybrid,
        activeExtensionID: String? = nil
    ) {
        self.rawText = rawText
        self.mode = mode
        self.activeExtensionID = activeExtensionID

        let trimmed = rawText.trimmingCharacters(in: .whitespaces)
        var detectedPrefix: SearchFilterPrefix = .none
        var body = trimmed

        if let first = trimmed.first {
            switch first {
            case "'":
                detectedPrefix = .fullText
                body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            case ",":
                detectedPrefix = .foldersOnly
                body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            case "~":
                detectedPrefix = .homeDirectory
            case "/":
                detectedPrefix = .rootDirectory
            case ".":
                detectedPrefix = .hiddenFiles
            default:
                break
            }
        }

        self.prefix = detectedPrefix
        self.isPathNavigation = (detectedPrefix == .homeDirectory || detectedPrefix == .rootDirectory)
        self.cleanText = body

        let branches = body
            .components(separatedBy: "|")
            .map { branch in
                branch
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(String.init)
                    .filter { !$0.isEmpty }
            }
            .filter { !$0.isEmpty }

        self.orBranches = branches
        self.andTerms = branches.first ?? []
    }
}

/// Active workspace mode across the Oribar application windows.
public enum ExtensionMode: Codable, Hashable, Sendable {
    case launcher
    case inAppSearch(extensionID: String, title: String)
    case fileNavigation(path: String)
    case clipboardList
    case clipboardCard
    case sequentialPasteboard
    case snippets
    case translate
    case screenshot
    case screenshotTranslate
    case ocr
    case gptAI
    case notes
    case vault(itemID: String? = nil, quickAdd: Bool = false)
    case windowManagement
    case settings(tab: String?)
}

/// Outcome returned when executing an `ActionItem` on a `SearchItem`.
public struct ActionExecutionResult: Codable, Hashable, Sendable {
    public let shouldDismissLauncher: Bool
    public let enteredExtensionMode: ExtensionMode?
    public let updatedQuery: String?
    public let bannerMessage: String?

    public init(
        shouldDismissLauncher: Bool = true,
        enteredExtensionMode: ExtensionMode? = nil,
        updatedQuery: String? = nil,
        bannerMessage: String? = nil
    ) {
        self.shouldDismissLauncher = shouldDismissLauncher
        self.enteredExtensionMode = enteredExtensionMode
        self.updatedQuery = updatedQuery
        self.bannerMessage = bannerMessage
    }
}

/// Shared execution context passed into `SearchProvider` searches.
public struct SearchContext: Sendable {
    public let maxResults: Int
    public let fuzzyAppSearch: Bool
    public let appSearchPaths: [String]
    public let fileSearchPaths: [String]
    public let exclusionPaths: [String]
    public let excludedFolderNames: Set<String>
    public let excludedSuffixes: [String]
    public let preferredLanguage: String

    public init(
        maxResults: Int = 100,
        fuzzyAppSearch: Bool = true,
        appSearchPaths: [String] = SettingsSnapshot.defaultAppSearchPaths,
        fileSearchPaths: [String] = SettingsSnapshot.defaultFileSearchPaths,
        exclusionPaths: [String] = [],
        excludedFolderNames: Set<String> = ["node_modules", ".git", ".build"],
        excludedSuffixes: [String] = [".noindex"],
        preferredLanguage: String = "en"
    ) {
        self.maxResults = maxResults
        self.fuzzyAppSearch = fuzzyAppSearch
        self.appSearchPaths = appSearchPaths
        self.fileSearchPaths = fileSearchPaths
        self.exclusionPaths = exclusionPaths
        self.excludedFolderNames = excludedFolderNames
        self.excludedSuffixes = excludedSuffixes
        self.preferredLanguage = preferredLanguage
    }
}

/// Protocol implemented by modular search providers (`OribarSearch`, `OribarClipboard`, `OribarExtensions`).
public protocol SearchProvider: Sendable {
    var providerID: String { get }
    var displayName: String { get }
    var supportedCategories: [SearchCategory] { get }
    var supportsExtensionMode: Bool { get }
    var triggerKeywords: [String] { get }

    func search(query: SearchQuery, context: SearchContext) async -> [SearchItem]
    func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem]
    func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult
}

public extension SearchProvider {
    var supportsExtensionMode: Bool { false }
    var triggerKeywords: [String] { [] }

    func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        []
    }
}
