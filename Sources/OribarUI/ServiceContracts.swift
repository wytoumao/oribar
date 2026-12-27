import AppKit
import Combine
import Foundation
import OribarCore
import UniformTypeIdentifiers

// MARK: - Localization Helper

/// Helper that resolves bilingual UI labels cleanly according to `SettingsSnapshot.preferredLanguage`.
public enum OribarL10n {
    public static func isChinese(_ language: String = SettingsStore.shared.snapshot.preferredLanguage) -> Bool {
        language.lowercased().hasPrefix("zh")
    }

    public static func pick(en: String, zh: String, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        isChinese(language) ? zh : en
    }

    public static func sectionTitle(for group: SearchSectionGroup, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        isChinese(language) ? group.chineseDisplayTitle : group.displayTitle
    }

    public static func localizedActionTitle(_ title: String, kind: ActionKind, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard isChinese(language) else { return title }
        switch title {
        case "Open": return "打开"
        case "New Document": return "新建文档"
        case "New File": return "新建文件"
        case "Quit App": return "退出应用"
        case "Restart App": return "重启应用"
        case "Open Settings": return "打开设置"
        case "Show in Finder": return "在访达中显示"
        case "Copy Path": return "拷贝路径"
        case "Copy Bundle ID": return "拷贝 Bundle ID"
        case "Copy Name": return "拷贝名称"
        case "Get Info": return "显示简介"
        case "Enter Folder": return "进入文件夹"
        case "Copy": return "拷贝"
        case "Move to...": return "移动到..."
        case "Copy to...": return "拷贝到..."
        case "cd to Here": return "在此打开终端"
        case "Open With...": return "打开方式..."
        case "Move to Trash": return "移到废纸篓"
        case "Annotate": return "图片标注"
        case "Open Link": return "打开链接"
        case "Copy Link": return "拷贝链接"
        case "Save to Direct Links": return "保存到网页直达"
        case "Copy Result": return "拷贝结果"
        case "Copy HEX": return "拷贝 HEX"
        case "Copy RGB": return "拷贝 RGB"
        case "Copy HSL": return "拷贝 HSL"
        case "Copy UUID": return "拷贝 UUID"
        case "Copy Lowercase": return "拷贝小写"
        case "Copy Uppercase": return "拷贝大写"
        case "Copy Pretty JSON": return "拷贝格式化 JSON"
        case "Copy Minified": return "拷贝压缩 JSON"
        case "Open JSON Editor": return "打开 JSON 编辑器"
        case "Copy Unix Seconds": return "拷贝秒级时间戳"
        case "Copy Unix Millis": return "拷贝毫秒级时间戳"
        case "Copy IP": return "拷贝 IP"
        case "Copy All Interfaces": return "拷贝全部网卡"
        case "Copy Public IP": return "拷贝公网 IP"
        case "Browse Processes": return "浏览进程"
        case "Kill Top Match": return "结束匹配进程"
        case "Kill (SIGTERM)": return "结束进程 (SIGTERM)"
        case "Force Kill (SIGKILL)": return "强制结束 (SIGKILL)"
        case "Open Note": return "打开笔记"
        case "Copy Markdown": return "拷贝 Markdown"
        case "New Note": return "新建笔记"
        case "New Quick Note": return "新建快速笔记"
        case "Open Oribar Notes": return "打开 Oribar 笔记"
        case "Delete Note": return "删除笔记"
        case "Open Translate": return "打开翻译"
        case "Open AI Chat": return "打开 AI 对话"
        case "Open Vault": return "打开保险库"
        case "Open in Vault": return "在保险库中打开"
        case "Unlock & Copy Secret": return "解锁并复制密文"
        case "Copy Account": return "复制账号 / 副字段"
        case "Quick Save": return "快速存入"
        case "Lock Now": return "立即锁定"
        case "Open Setting": return "打开设置面板"
        case "Copy Setting URL": return "拷贝设置链接"
        case "Execute": return "执行"
        default:
            if title.hasPrefix("Copy Chinese") { return "拷贝人民币大写" }
            if title.hasPrefix("Search ") { return "网页搜索" }
            return title
        }
    }

    public static func localizedMetadataLabel(_ label: String, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard isChinese(language) else { return label }
        switch label {
        case "Path": return "路径"
        case "Version": return "版本"
        case "Category": return "类别"
        case "Bundle ID": return "Bundle ID"
        case "Status": return "状态"
        case "Created": return "创建时间"
        case "Modified": return "修改时间"
        case "Size": return "大小"
        case "Kind": return "类型"
        case "Pane": return "面板"
        case "Chinese": return "中文名"
        case "URL": return "链接"
        case "Keyword": return "关键词"
        case "Target URL": return "目标网址"
        case "Fallback": return "备用网址"
        case "PID": return "进程 ID"
        case "Parent PID": return "父进程 ID"
        case "Memory": return "内存"
        case "Classification": return "地址类型"
        case "Location": return "位置"
        case "IP Address": return "IP 地址"
        case "Local Time": return "本地时间"
        case "ISO 8601 (UTC)": return "ISO 8601 (UTC)"
        case "Unix (Seconds)": return "时间戳（秒）"
        case "Unix (Millis)": return "时间戳（毫秒）"
        default: return label
        }
    }

    public static func localizedMetadataValue(_ value: String, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard isChinese(language) else { return value }
        if value.hasPrefix("Running (PID ") {
            return value.replacingOccurrences(of: "Running (PID ", with: "运行中 (PID ")
        }
        switch value {
        case "Not Running": return "未运行"
        case "Utilities": return "实用工具"
        case "Productivity": return "效率工具"
        case "Developer Tools": return "开发工具"
        case "Graphics & Design": return "图形与设计"
        default: return value
        }
    }

    public static func localizedTranslateError(_ error: String, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard isChinese(language) else { return error }
        if error.contains("Oribar Translation") {
            return "请在 Apple「快捷指令」中安装「Oribar Translation」以启用本地苹果翻译。"
        }
        return error
    }

    public static func localizedAIRoleName(_ name: String, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard isChinese(language) else { return name }
        switch name {
        case "General Assistant": return "通用助手"
        case "Swift Engineer": return "Swift 工程师"
        case "Polisher & Translator": return "润色与翻译"
        case "CN↔EN Translator": return "中英互译"
        case "Regex Generator": return "正则生成器"
        case "Explain Code": return "代码解释"
        case "Find Bugs": return "代码查错"
        case "Rewrite & Polish": return "润色改写"
        case "Translator": return "翻译助手"
        case "Writer": return "写作助手"
        case "New Role": return "新建角色"
        default: return name
        }
    }
}

// MARK: - Search & Launcher Contracts

public struct SearchHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let query: String
    public let timestamp: Date

    public init(id: String = UUID().uuidString, query: String, timestamp: Date = Date()) {
        self.id = id
        self.query = query
        self.timestamp = timestamp
    }
}

public protocol LauncherSearchServicing: AnyObject, Sendable {
    func search(query: SearchQuery, context: SearchContext) async -> [SearchItem]
    func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem]
    func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult
    func defaultSuggestions(mode: SearchMode) async -> [SearchItem]
}

public extension LauncherSearchServicing {
    func defaultSuggestions(mode: SearchMode) async -> [SearchItem] { [] }
}

/// Built-in fallback launcher search provider using `PinyinEngine` + local `/Applications` & filesystem navigation
/// so `OribarUI` behaves interactively even before `OribarSearch` is wired in `OribarApp`.
public final class DefaultLauncherSearchService: LauncherSearchServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var cachedApps: [SearchItem]?

    public init() {}

    public func defaultSuggestions(mode: SearchMode) async -> [SearchItem] {
        let apps = loadInstalledApps()
        if mode == .docsFirst {
            return Array(listDirectory(at: NSHomeDirectory(), includeHidden: false, foldersOnly: false).prefix(12))
        }
        return Array(apps.prefix(9))
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation {
            let expanded = (query.rawText as NSString).expandingTildeInPath
            let dirPath: String
            let filterPrefix: String
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                dirPath = expanded
                filterPrefix = ""
            } else {
                let url = URL(fileURLWithPath: expanded)
                dirPath = url.deletingLastPathComponent().path
                filterPrefix = url.lastPathComponent.lowercased()
            }
            var items = listDirectory(at: dirPath, includeHidden: query.prefix == .hiddenFiles, foldersOnly: false)
            if !filterPrefix.isEmpty {
                items = items.filter { $0.title.lowercased().contains(filterPrefix) }
            }
            return items
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return await defaultSuggestions(mode: query.mode)
        }

        let apps = loadInstalledApps()
        var matched: [SearchItem] = []

        if query.mode != .docsFirst && query.prefix != .foldersOnly {
            for var app in apps {
                if let res = PinyinEngine.shared.match(query: trimmed, in: app.title) {
                    app.score = res.score
                    app.matchRanges = res.matchRanges
                    matched.append(app)
                } else if app.subtitle.localizedCaseInsensitiveContains(trimmed) {
                    app.score = 450
                    matched.append(app)
                }
            }
        }

        if query.mode != .appsFirst {
            let homeItems = listDirectory(at: NSHomeDirectory() + "/Desktop", includeHidden: false, foldersOnly: query.prefix == .foldersOnly)
                + listDirectory(at: NSHomeDirectory() + "/Documents", includeHidden: false, foldersOnly: query.prefix == .foldersOnly)
                + listDirectory(at: NSHomeDirectory() + "/Downloads", includeHidden: false, foldersOnly: query.prefix == .foldersOnly)
            for var file in homeItems {
                if let res = PinyinEngine.shared.match(query: trimmed, in: file.title) {
                    file.score = res.score - 20
                    file.matchRanges = res.matchRanges
                    matched.append(file)
                }
            }
        }

        if query.mode == .hybrid {
            for dl in SettingsStore.shared.snapshot.directLinks where dl.isDefaultSearch && dl.isEnabled {
                let resolvedURL = dl.urls.first?.replacingOccurrences(
                    of: "{query}",
                    with: trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
                ) ?? dl.fallbackURL
                matched.append(SearchItem(
                    id: "default-web-\(dl.id)",
                    title: "Search \(dl.displayName) for \"\(trimmed)\"",
                    subtitle: resolvedURL ?? "",
                    category: .webSuggestion,
                    iconName: "magnifyingglass.circle.fill",
                    urlString: resolvedURL,
                    score: 100,
                    actions: [
                        ActionItem(id: "openLink", kind: .openLink, title: "Open Link", iconName: "safari", isPrimary: true),
                        ActionItem(id: "copyLink", kind: .copyLink, title: "Copy Link", iconName: "link")
                    ]
                ))
            }
        }

        return matched.sorted { $0.score > $1.score }
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        if let path = item.filePath, item.category == .folder {
            var children = listDirectory(at: path, includeHidden: false, foldersOnly: false)
            if !subQuery.isEmpty {
                children = children.compactMap { child in
                    guard let m = PinyinEngine.shared.match(query: subQuery, in: child.title) else { return nil }
                    var copy = child
                    copy.score = m.score
                    copy.matchRanges = m.matchRanges
                    return copy
                }
            }
            return children
        }
        return []
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        switch action.kind {
        case .open, .openLink:
            if let path = item.filePath {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            } else if let urlStr = item.urlString, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .showInFinder:
            if let path = item.filePath {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .copy, .copyPath:
            let text = item.filePath ?? item.urlString ?? item.title
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied")
        case .copyLink:
            if let urlStr = item.urlString {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(urlStr, forType: .string)
            }
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Link Copied")
        case .copyResult:
            if case .calculator(_, let result, _) = item.preview {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(result, forType: .string)
            }
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Result Copied")
        case .enterFolder:
            if let path = item.filePath {
                return ActionExecutionResult(
                    shouldDismissLauncher: false,
                    enteredExtensionMode: .fileNavigation(path: path),
                    updatedQuery: path.hasSuffix("/") ? path : path + "/"
                )
            }
            return ActionExecutionResult(shouldDismissLauncher: false)
        default:
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: action.title)
        }
    }

    public func listDirectory(at path: String, includeHidden: Bool, foldersOnly: Bool) -> [SearchItem] {
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: includeHidden ? [] : [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls.prefix(80).compactMap { childURL in
            let res = try? childURL.resourceValues(forKeys: Set(keys))
            let isDir = res?.isDirectory ?? false
            if foldersOnly && !isDir { return nil }
            let size = res?.fileSize.map { Int64($0) }
            let modDate = res?.contentModificationDate
            return SearchItem(
                id: "file-\(childURL.path)",
                title: childURL.lastPathComponent,
                subtitle: (childURL.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                category: isDir ? .folder : .file,
                iconPath: childURL.path,
                filePath: childURL.path,
                supportsSecondaryMode: isDir,
                actions: Self.defaultActions(isDirectory: isDir),
                preview: Self.previewForFile(at: childURL, isDirectory: isDir, sizeBytes: size, modifiedAt: modDate)
            )
        }
        .sorted { lhs, rhs in
            if lhs.category != rhs.category {
                return lhs.category == .folder
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    public static func defaultActions(isDirectory: Bool) -> [ActionItem] {
        var actions: [ActionItem] = [
            ActionItem(id: "open", kind: .open, title: "Open", iconName: "arrow.up.forward.app.fill", isPrimary: true),
            ActionItem(id: "copy", kind: .copy, title: "Copy", iconName: "doc.on.doc"),
            ActionItem(id: "showInFinder", kind: .showInFinder, title: "Show in Finder", iconName: "folder"),
            ActionItem(id: "copyPath", kind: .copyPath, title: "Copy Path", iconName: "link"),
            ActionItem(id: "moveTo", kind: .moveTo, title: "Move to...", iconName: "folder.badge.plus"),
            ActionItem(id: "copyTo", kind: .copyTo, title: "Copy to...", iconName: "doc.on.doc.fill"),
            ActionItem(id: "airDrop", kind: .airDrop, title: "AirDrop", iconName: "antenna.radiowaves.left.and.right"),
            ActionItem(id: "getInfo", kind: .getInfo, title: "Show Info", iconName: "info.circle"),
            ActionItem(id: "cdToHere", kind: .cdToHere, title: "cd to Here", iconName: "terminal"),
            ActionItem(id: "moveToTrash", kind: .moveToTrash, title: "Move to Trash", iconName: "trash", requiresConfirmation: true)
        ]
        if isDirectory {
            actions.insert(ActionItem(id: "enterFolder", kind: .enterFolder, title: "Enter Folder", iconName: "arrow.right.to.line"), at: 1)
        }
        return actions
    }

    public static func previewForFile(at url: URL, isDirectory: Bool, sizeBytes: Int64?, modifiedAt: Date?) -> PreviewContent {
        let ext = url.pathExtension.lowercased()
        if isDirectory {
            return .folderTree(path: url.path, nodes: [])
        }
        if ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "svg"].contains(ext) {
            return .image(path: url.path, dimensions: nil)
        }
        if ext == "pdf" {
            return .pdf(path: url.path)
        }
        if ["mp3", "m4a", "wav", "aac", "flac"].contains(ext) {
            return .audio(path: url.path, duration: nil)
        }
        if ["mp4", "mov", "m4v", "mkv"].contains(ext) {
            return .video(path: url.path, duration: nil)
        }
        if ["md", "markdown"].contains(ext), let text = try? String(contentsOf: url, encoding: .utf8) {
            return .markdown(title: url.lastPathComponent, markdown: String(text.prefix(12_000)))
        }
        if ext == "json", let raw = try? String(contentsOf: url, encoding: .utf8) {
            return .json(raw: raw, formatted: raw)
        }
        if ["swift", "py", "js", "ts", "tsx", "jsx", "rs", "go", "c", "cpp", "h", "sh", "zsh", "yaml", "yml", "toml", "xml", "html", "css", "txt", "log"].contains(ext),
           let body = try? String(contentsOf: url, encoding: .utf8) {
            return .text(title: url.lastPathComponent, body: String(body.prefix(12_000)), language: ext)
        }
        let formattedSize = sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        let modStr = modifiedAt.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? "—"
        return .metadata(
            title: url.lastPathComponent,
            subtitle: ext.isEmpty ? "Document" : ext.uppercased(),
            iconPath: url.path,
            rows: [
                MetadataRow(label: "Path", value: (url.path as NSString).abbreviatingWithTildeInPath),
                MetadataRow(label: "Kind", value: ext.isEmpty ? "File" : ext.uppercased()),
                MetadataRow(label: "Size", value: formattedSize),
                MetadataRow(label: "Modified", value: modStr)
            ]
        )
    }

    private func loadInstalledApps() -> [SearchItem] {
        lock.lock()
        if let cachedApps {
            lock.unlock()
            return cachedApps
        }
        lock.unlock()

        var items: [SearchItem] = []
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
        for dir in dirs {
            guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for entry in contents where entry.hasSuffix(".app") {
                let fullPath = (dir as NSString).appendingPathComponent(entry)
                let title = (entry as NSString).deletingPathExtension
                let bundle = Bundle(path: fullPath)
                let bundleID = bundle?.bundleIdentifier
                let version = bundle?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                items.append(SearchItem(
                    id: "app-\(bundleID ?? fullPath)",
                    title: title,
                    subtitle: fullPath,
                    category: .app,
                    iconPath: fullPath,
                    filePath: fullPath,
                    bundleIdentifier: bundleID,
                    supportsSecondaryMode: false,
                    actions: [
                        ActionItem(id: "open", kind: .open, title: "Open", iconName: "arrow.up.forward.app.fill", isPrimary: true),
                        ActionItem(id: "newDocument", kind: .newDocument, title: "New Document", iconName: "doc.badge.plus"),
                        ActionItem(id: "copy", kind: .copy, title: "Copy", iconName: "doc.on.doc"),
                        ActionItem(id: "showInFinder", kind: .showInFinder, title: "Show in Finder", iconName: "folder"),
                        ActionItem(id: "copyPath", kind: .copyPath, title: "Copy Path", iconName: "link"),
                        ActionItem(id: "quitApp", kind: .quitApp, title: "Quit App", iconName: "xmark.circle", requiresConfirmation: true),
                        ActionItem(id: "restartApp", kind: .restartApp, title: "Restart App", iconName: "arrow.clockwise.circle", requiresConfirmation: true),
                        ActionItem(id: "getInfo", kind: .getInfo, title: "Show Info", iconName: "info.circle")
                    ],
                    preview: .metadata(
                        title: title,
                        subtitle: "Application",
                        iconPath: fullPath,
                        rows: [
                            MetadataRow(label: "Path", value: fullPath),
                            MetadataRow(label: "Version", value: version),
                            MetadataRow(label: "Bundle ID", value: bundleID ?? "—")
                        ]
                    )
                ))
            }
        }

        lock.lock()
        cachedApps = items
        lock.unlock()
        return items
    }
}

// MARK: - Clipboard & Snippets Contracts

public enum ClipboardItemKind: String, Codable, Hashable, Sendable, CaseIterable {
    case all
    case image
    case text
    case file
    case link
    case color

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .image: return "Image"
        case .text: return "Text"
        case .file: return "File"
        case .link: return "Link"
        case .color: return "Color"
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
        }
    }

    public var optionNumber: Int {
        switch self {
        case .all: return 1
        case .image: return 2
        case .text: return 3
        case .file: return 4
        case .link: return 5
        case .color: return 6
        }
    }
}

public struct ClipboardGroupDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var colorHex: String

    public init(id: String = UUID().uuidString, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

public struct ClipboardEntryDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var kind: ClipboardItemKind
    public var text: String
    public var richSummary: String?
    public var sourceAppName: String
    public var sourceBundleID: String?
    public var sourceAppIconPath: String?
    public var imagePath: String?
    public var thumbnailImageData: Data?
    public var filePaths: [String]
    public var colorHex: String?
    public var isPinned: Bool
    public var groupID: String?
    public var createdAt: Date
    public var ocrText: String?

    public init(
        id: String = UUID().uuidString,
        kind: ClipboardItemKind,
        text: String,
        richSummary: String? = nil,
        sourceAppName: String = "System",
        sourceBundleID: String? = nil,
        sourceAppIconPath: String? = nil,
        imagePath: String? = nil,
        thumbnailImageData: Data? = nil,
        filePaths: [String] = [],
        colorHex: String? = nil,
        isPinned: Bool = false,
        groupID: String? = nil,
        createdAt: Date = Date(),
        ocrText: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.richSummary = richSummary
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.sourceAppIconPath = sourceAppIconPath
        self.imagePath = imagePath
        self.thumbnailImageData = thumbnailImageData
        self.filePaths = filePaths
        self.colorHex = colorHex
        self.isPinned = isPinned
        self.groupID = groupID
        self.createdAt = createdAt
        self.ocrText = ocrText
    }
}

public enum SequentialPasteOrder: String, Codable, Hashable, Sendable {
    case fifo
    case lifo
}

public enum SequentialPasteBehavior: String, Codable, Hashable, Sendable {
    case pasteAndRemove
    case pasteOnly
}

public protocol ClipboardServicing: AnyObject {
    @MainActor func syncPasteboardNow() async
    @MainActor func loadItems(query: String, kind: ClipboardItemKind, groupID: String?) async -> [ClipboardEntryDTO]
    @MainActor func loadGroups() async -> [ClipboardGroupDTO]
    @MainActor func createGroup(name: String, colorHex: String) async
    @MainActor func paste(item: ClipboardEntryDTO, plainText: Bool) async
    @MainActor func paste(item: ClipboardEntryDTO, plainText: Bool?, triggerSystemPaste: Bool) async
    @MainActor func copy(item: ClipboardEntryDTO) async
    @MainActor func dispatchSystemPaste() async
    @MainActor func pasteMerged(items: [ClipboardEntryDTO], separator: String, ascending: Bool) async
    @MainActor func togglePin(itemID: String) async
    @MainActor func updateText(itemID: String, newText: String) async
    @MainActor func delete(itemID: String) async
    @MainActor func delete(itemIDs: [String]) async
    @MainActor func clearUnpinned() async
    @MainActor func enqueueSequential(items: [ClipboardEntryDTO]) async
    @MainActor func splitLinesToSequential(item: ClipboardEntryDTO) async
}

public extension ClipboardServicing {
    @MainActor func syncPasteboardNow() async {}

    @MainActor func paste(item: ClipboardEntryDTO, plainText: Bool?, triggerSystemPaste: Bool) async {
        await paste(item: item, plainText: plainText ?? SettingsStore.shared.snapshot.clipboardDefaultPlainText)
    }

    @MainActor func copy(item: ClipboardEntryDTO) async {
        await paste(item: item, plainText: false)
    }

    @MainActor func dispatchSystemPaste() async {}

    /// Backwards-compatible batch deletion (adapters override with a single transactional delete).
    @MainActor func delete(itemIDs: [String]) async {
        for id in itemIDs {
            await delete(itemID: id)
        }
    }
}

public enum SnippetCategoryKind: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case code
    case script
    case aiPrompt

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .code: return "Code"
        case .script: return "Script"
        case .aiPrompt: return "AI Prompt"
        }
    }

    public func localizedTitle(language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard OribarL10n.isChinese(language) else { return displayName }
        switch self {
        case .text: return "文本"
        case .code: return "代码"
        case .script: return "脚本"
        case .aiPrompt: return "AI 提示词"
        }
    }
}

public enum SnippetOutputMode: String, Codable, Hashable, Sendable, CaseIterable {
    case paste
    case copy
    case silent
    case notification

    public func localizedTitle(language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        guard OribarL10n.isChinese(language) else { return rawValue.capitalized }
        switch self {
        case .paste: return "粘贴"
        case .copy: return "拷贝"
        case .silent: return "静默"
        case .notification: return "通知"
        }
    }
}

public enum SnippetScriptLanguage: String, Codable, Hashable, Sendable, CaseIterable {
    case appleScript = "AppleScript"
    case bash = "Bash"
    case python3 = "Python3"
    case ruby = "Ruby"
    case swift = "Swift"
}

public struct SnippetGroupDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var colorHex: String

    public init(id: String = UUID().uuidString, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

public struct SnippetEntryDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var content: String
    public var keyword: String
    public var groupID: String
    public var category: SnippetCategoryKind
    public var scriptLanguage: SnippetScriptLanguage
    public var outputMode: SnippetOutputMode
    public var updatedAt: Date
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        title: String,
        content: String,
        keyword: String = "",
        groupID: String = "default",
        category: SnippetCategoryKind = .text,
        scriptLanguage: SnippetScriptLanguage = .bash,
        outputMode: SnippetOutputMode = .paste,
        updatedAt: Date = Date(),
        isEnabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.keyword = keyword
        self.groupID = groupID
        self.category = category
        self.scriptLanguage = scriptLanguage
        self.outputMode = outputMode
        self.updatedAt = updatedAt
        self.isEnabled = isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.content = try container.decode(String.self, forKey: .content)
        self.keyword = try container.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        self.groupID = try container.decodeIfPresent(String.self, forKey: .groupID) ?? "default"
        self.category = try container.decode(SnippetCategoryKind.self, forKey: .category)
        self.scriptLanguage = try container.decodeIfPresent(SnippetScriptLanguage.self, forKey: .scriptLanguage) ?? .bash
        self.outputMode = try container.decode(SnippetOutputMode.self, forKey: .outputMode)
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

public protocol SnippetServicing: AnyObject {
    @MainActor func loadGroups() async -> [SnippetGroupDTO]
    @MainActor func loadSnippets(groupID: String?, query: String) async -> [SnippetEntryDTO]
    @MainActor func saveSnippet(_ snippet: SnippetEntryDTO) async
    @MainActor func deleteSnippet(id: String) async
    @MainActor func createGroup(id: String, name: String, colorHex: String) async
    @MainActor func deleteGroup(id: String) async
    @MainActor func runSnippet(_ snippet: SnippetEntryDTO, placeholderValues: [String: String]) async -> String
}

public struct OrisnpArchiveBundle: Codable, Hashable, Sendable {
    public var formatVersion: Int
    public var groups: [SnippetGroupDTO]
    public var snippets: [SnippetEntryDTO]

    public init(formatVersion: Int = 1, groups: [SnippetGroupDTO], snippets: [SnippetEntryDTO]) {
        self.formatVersion = formatVersion
        self.groups = groups
        self.snippets = snippets
    }
}

public extension SnippetServicing {
    @MainActor func createGroup(id: String, name: String, colorHex: String) async {}
    @MainActor func deleteGroup(id: String) async {}

    /// Default `.orisnp` JSON bundle importer; adopters may implement `onImportOrisnp` on `SnippetsViewModel` to override.
    @MainActor
    func importOrisnp(from url: URL) async throws -> [SnippetEntryDTO] {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let bundle = try? decoder.decode(OrisnpArchiveBundle.self, from: data) {
            for snippet in bundle.snippets {
                await saveSnippet(snippet)
            }
            return bundle.snippets
        }
        let plainList = try decoder.decode([SnippetEntryDTO].self, from: data)
        for snippet in plainList {
            await saveSnippet(snippet)
        }
        return plainList
    }

    /// Default `.orisnp` JSON bundle exporter; adopters may implement `onExportOrisnp` on `SnippetsViewModel` to override.
    @MainActor
    func exportOrisnp(to url: URL) async throws {
        let groups = await loadGroups()
        let snippets = await loadSnippets(groupID: nil, query: "")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(OrisnpArchiveBundle(groups: groups, snippets: snippets))
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Translate, AI Chat & Notes Contracts

public struct TranslateResultCardDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let serviceIdentifier: String
    public let engineName: String
    public let iconSymbol: String
    public let accentHex: String
    public var markdownOrText: String
    public var isLoading: Bool
    public var isCollapsed: Bool
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString,
        serviceIdentifier: String,
        engineName: String,
        iconSymbol: String = "globe",
        accentHex: String = "#0284C7",
        markdownOrText: String = "",
        isLoading: Bool = false,
        isCollapsed: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.serviceIdentifier = serviceIdentifier
        self.engineName = engineName
        self.iconSymbol = iconSymbol
        self.accentHex = accentHex
        self.markdownOrText = markdownOrText
        self.isLoading = isLoading
        self.isCollapsed = isCollapsed
        self.errorMessage = errorMessage
    }
}

public struct TranslateHistoryItemDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let sourceText: String
    public let sourceLang: String
    public let targetLang: String
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        sourceText: String,
        sourceLang: String,
        targetLang: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sourceText = sourceText
        self.sourceLang = sourceLang
        self.targetLang = targetLang
        self.timestamp = timestamp
    }
}

public protocol TranslateServicing: AnyObject {
    @MainActor func translate(text: String, from sourceLang: String, to targetLang: String) async -> [TranslateResultCardDTO]
    @MainActor func speak(text: String, language: String)
    @MainActor func loadHistory() async -> [TranslateHistoryItemDTO]
}

public struct AIRoleDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var iconName: String
    public var systemPrompt: String
    public var model: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        iconName: String = "sparkles",
        systemPrompt: String,
        model: String = "gpt-4o-mini"
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.systemPrompt = systemPrompt
        self.model = model
    }
}

public struct AIChatMessageDTO: Identifiable, Codable, Hashable, Sendable {
    public enum Role: String, Codable, Hashable, Sendable {
        case user
        case assistant
        case system
    }

    public let id: String
    public let role: Role
    public var content: String
    public var reasoningContent: String?
    public var isStreaming: Bool
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        role: Role,
        content: String,
        reasoningContent: String? = nil,
        isStreaming: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.isStreaming = isStreaming
        self.timestamp = timestamp
    }
}

public struct AIProviderConfigDTO: Codable, Hashable, Sendable {
    public var providerName: String
    public var baseURL: String
    public var apiKey: String
    public var availableModels: [String]
    public var selectedModel: String

    public init(
        providerName: String = "OpenAI",
        baseURL: String = "https://api.openai.com/v1",
        apiKey: String = "",
        availableModels: [String] = ["gpt-4o-mini", "gpt-4o", "deepseek-chat", "deepseek-reasoner", "claude-3-7-sonnet"],
        selectedModel: String = "gpt-4o-mini"
    ) {
        self.providerName = providerName
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.availableModels = availableModels
        self.selectedModel = selectedModel
    }
}

public protocol AIChatServicing: AnyObject {
    @MainActor func loadRoles() async -> [AIRoleDTO]
    @MainActor func providerConfig() -> AIProviderConfigDTO
    @MainActor func updateProviderConfig(_ config: AIProviderConfigDTO)
    @MainActor func send(
        messages: [AIChatMessageDTO],
        role: AIRoleDTO,
        model: String,
        onChunk: @escaping @MainActor (_ textDelta: String, _ reasoningDelta: String?) -> Void
    ) async throws
    @MainActor func cancelStreaming()
}

public struct NoteEntryDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var markdownBody: String
    public var tags: [String]
    public var isPinned: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        markdownBody: String,
        tags: [String] = [],
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.markdownBody = markdownBody
        self.tags = tags
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public protocol NotesServicing: AnyObject {
    @MainActor func loadNotes(query: String) async -> [NoteEntryDTO]
    @MainActor func saveNote(_ note: NoteEntryDTO) async
    @MainActor func deleteNote(id: String) async
    @MainActor func togglePin(id: String) async
}

public extension NotesServicing {
    @MainActor func togglePin(id: String) async {}
}

// MARK: - Capture, Annotation, OCR & Recording Contracts

public enum AnnotationToolKind: String, Codable, Hashable, Sendable, CaseIterable {
    case rectangle
    case ellipse
    case line
    case arrow
    case freehand
    case text
    case counter
    case callout
    case emoji
    case mosaic
    case watermark
    case spotlight
    case magnifier
    case eraser
    case highlighter
    case beauty
    case ocr
    case removeBackground

    public var symbolName: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .freehand: return "scribble"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .callout: return "text.bubble"
        case .emoji: return "face.smiling"
        case .mosaic: return "checkerboard.rectangle"
        case .watermark: return "text.below.photo"
        case .spotlight: return "scope"
        case .magnifier: return "magnifyingglass"
        case .eraser: return "eraser"
        case .highlighter: return "highlighter"
        case .beauty: return "wand.and.stars"
        case .ocr: return "text.viewfinder"
        case .removeBackground: return "person.crop.square.filled.and.at.rectangle"
        }
    }
}

public enum HighlighterVariant: String, Codable, Hashable, Sendable, CaseIterable {
    case line
    case textSnap
    case freehand
}

public enum MosaicVariant: String, Codable, Hashable, Sendable, CaseIterable {
    case pixelate
    case blur
    case dotPattern
    case heartPattern
    case flagPattern
}

public struct AnnotationShapeDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var tool: AnnotationToolKind
    public var rect: CGRect
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    public var points: [CGPoint]
    public var colorHex: String
    public var lineWidth: CGFloat
    public var text: String
    public var counterNumber: Int
    public var highlighterVariant: HighlighterVariant
    public var mosaicVariant: MosaicVariant
    public var isDashed: Bool

    public init(
        id: String = UUID().uuidString,
        tool: AnnotationToolKind,
        rect: CGRect = .zero,
        startPoint: CGPoint = .zero,
        endPoint: CGPoint = .zero,
        points: [CGPoint] = [],
        colorHex: String = "#FF3B30",
        lineWidth: CGFloat = 3,
        text: String = "",
        counterNumber: Int = 1,
        highlighterVariant: HighlighterVariant = .textSnap,
        mosaicVariant: MosaicVariant = .pixelate,
        isDashed: Bool = false
    ) {
        self.id = id
        self.tool = tool
        self.rect = rect
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.points = points
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.text = text
        self.counterNumber = counterNumber
        self.highlighterVariant = highlighterVariant
        self.mosaicVariant = mosaicVariant
        self.isDashed = isDashed
    }
}

public struct OCRBoundingTextBlock: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var normalizedRect: CGRect
    public var text: String
    public var translatedText: String?
    public var backdropColorHex: String?
    public var textColorHex: String?

    public init(
        id: String = UUID().uuidString,
        normalizedRect: CGRect,
        text: String,
        translatedText: String? = nil,
        backdropColorHex: String? = nil,
        textColorHex: String? = nil
    ) {
        self.id = id
        self.normalizedRect = normalizedRect
        self.text = text
        self.translatedText = translatedText
        self.backdropColorHex = backdropColorHex
        self.textColorHex = textColorHex
    }
}

public struct ShelfItemDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String
    public var filePath: String?
    public var thumbnailData: Data?
    public var isImage: Bool
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        filePath: String? = nil,
        thumbnailData: Data? = nil,
        isImage: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.filePath = filePath
        self.thumbnailData = thumbnailData
        self.isImage = isImage
        self.createdAt = createdAt
    }
}

public enum RecordingOutputFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case mp4 = "MP4"
    case gif = "GIF"
}

public enum ClickRingStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case darkRing
    case blueRing
    case burstRays
}

public protocol CaptureServicing: AnyObject {
    @MainActor func beginRegionCapture()
    @MainActor func beginOCRCapture()
    @MainActor func beginScreenshotTranslateCapture()
    @MainActor func dismissCapturePanels()
    @MainActor func confirmCapture(rect: CGRect, annotations: [AnnotationShapeDTO], action: String)
    @MainActor func runRemoveBackground(on image: NSImage?) async -> NSImage?
    @MainActor func runOCR(on image: NSImage?) async -> [OCRBoundingTextBlock]
    @MainActor func startRecording(region: CGRect, displayID: CGDirectDisplayID, format: RecordingOutputFormat, includeAudio: Bool, showKeystrokes: Bool, clickStyle: ClickRingStyle)
    @MainActor func stopRecording()
}

public extension CaptureServicing {
    @MainActor func dismissCapturePanels() {}
}

// MARK: - Window Management & DevTools Contracts

public protocol WindowManagementServicing: AnyObject {
    @MainActor func isAccessibilityTrusted() -> Bool
    @MainActor func applyPreset(_ preset: WindowLayoutPreset)
    @MainActor func applyCustomLayout(_ layout: CustomWindowLayout)
    /// Validates (non-empty name, ≥1 step, resolvable frame, unique name) and persists a custom layout.
    @MainActor func saveCustomLayout(_ layout: CustomWindowLayout) throws
    @MainActor func deleteCustomLayout(id: String)
}

public enum CustomWindowLayoutValidationError: Error, LocalizedError, Equatable, Sendable {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(message): return message
        }
    }
}

public extension WindowManagementServicing {
    /// Conservative default for services that cannot persist layouts: reject instead of silently appending.
    @MainActor func saveCustomLayout(_ layout: CustomWindowLayout) throws {
        throw CustomWindowLayoutValidationError.invalid("Saving custom layouts is not supported by this service.")
    }

    @MainActor func deleteCustomLayout(id: String) {}
}

public struct ProcessEntryDTO: Identifiable, Codable, Hashable, Sendable {
    public let id: Int32
    public var pid: Int32 { id }
    public var name: String
    public var path: String
    public var port: String?
    public var cpuPercent: Double
    public var memoryMB: Double

    public init(id: Int32, name: String, path: String, port: String? = nil, cpuPercent: Double = 0, memoryMB: Double = 0) {
        self.id = id
        self.name = name
        self.path = path
        self.port = port
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
    }
}

public protocol SystemToolsServicing: AnyObject {
    @MainActor func runTerminalCommand(_ command: String) async -> String
    @MainActor func listProcesses(filter: String) async -> [ProcessEntryDTO]
    @MainActor func killProcess(pid: Int32, force: Bool) async -> Bool
}

// MARK: - Observable ViewModels

@MainActor
public final class LauncherViewModel: ObservableObject {
    @Published public var queryText: String = ""
    @Published public var searchMode: SearchMode
    @Published public var activeExtensionID: String? {
        didSet {
            guard activeExtensionID != oldValue else { return }
            openedRow = activeExtensionID.flatMap { id in
                items.first { $0.id == id } ?? items.first { $0.bundleIdentifier == id }
            }
        }
    }
    @Published public var activeExtensionTitle: String?
    @Published public var isSearching: Bool = false
    @Published public var isPinned: Bool = false
    @Published public var isDockExpanded: Bool = false
    @Published public var isMetadataMode: Bool = false
    @Published public var items: [SearchItem] = []
    @Published public var selectedItemIndex: Int = 0
    @Published public var selectedDockActionIndex: Int = 0
    @Published public var searchHistory: [SearchHistoryEntry] = []
    @Published public var historyCursor: Int = -1
    @Published public var inlineFilePath: String?
    @Published public var terminalCommand: String = ""
    @Published public var terminalOutput: String = ""
    @Published public var terminalHistory: [String] = []
    @Published public var activeDevToolTab: String?
    @Published public var processRows: [ProcessEntryDTO] = []
    @Published public var bannerToast: String?
    @Published public var pendingConfirmationItem: SearchItem? {
        didSet {
            if pendingConfirmationItem == nil {
                pendingConfirmationPresentedAt = nil
            }
        }
    }
    @Published public var pendingConfirmationActionIndex: Int?
    /// When the current confirmation prompt was presented; confirmations arriving sooner than
    /// `minimumConfirmationInterval` (held-Return auto-repeat, double invocation) are ignored.
    public private(set) var pendingConfirmationPresentedAt: Date?
    public static let minimumConfirmationInterval: TimeInterval = 0.4
    @Published public var usageMilestone: Int = 0
    /// Search-filter popover (a self-drawn `.overlay`): owned here, not in view `@State`, so the panel controller can
    /// close it on Esc before closing the Launcher and reset it on hide (BUG-O34).
    @Published public var isFilterPopoverVisible: Bool = false

    public var searchService: LauncherSearchServicing
    public var windowManagementService: WindowManagementServicing?
    public var systemToolsService: SystemToolsServicing?
    private let settingsStore: SettingsStore
    public var onOpenSettings: (() -> Void)?
    public var onDismiss: (() -> Void)?
    public var onOpenSecondaryWindow: ((ExtensionMode) -> Void)?

    private var searchTask: Task<Void, Never>?
    private var searchGeneration: UInt64 = 0
    private var lastCompletedQuery: String = ""
    /// The row whose mode is open (Tab), kept from the moment it opens: its list then takes the place of `items`, so
    /// looking for the row there again lost the mode at the first keystroke (BUG-O46).
    private var openedRow: SearchItem?
    /// When the list that an action opened has been on screen long enough to be read (`distantFuture`: it is still
    /// loading). A press before that is the second half of a double press, and in the process list it would end the first
    /// process (BUG-O47).
    private var listReadyAt = Date.distantPast
    private var isListSettling: Bool { openedRow != nil && Date() < listReadyAt }
    private var queryCancellable: AnyCancellable?
    private var lastRowClickIndex: Int?
    private var lastRowClickAt: TimeInterval = 0

    public init(
        searchService: LauncherSearchServicing = DefaultLauncherSearchService(),
        settingsStore: SettingsStore = .shared
    ) {
        self.searchService = searchService
        self.settingsStore = settingsStore
        self.searchMode = settingsStore.snapshot.searchMode
        self.queryCancellable = $queryText
            .dropFirst()
            .sink { [weak self] newValue in
                self?.refreshSearchInternal(debounced: true, queryOverride: newValue)
            }
    }

    public var selectedItem: SearchItem? {
        guard items.indices.contains(selectedItemIndex) else { return nil }
        return items[selectedItemIndex]
    }

    public var activeDockActions: [ActionItem] {
        if let selected = selectedItem, !selected.actions.isEmpty {
            return selected.actions
        }
        return []
    }

    public var groupedSections: [(group: SearchSectionGroup, items: [(globalIndex: Int, item: SearchItem)])] {
        var buckets: [SearchSectionGroup: [(Int, SearchItem)]] = [:]
        for (idx, item) in items.enumerated() {
            buckets[item.category.sectionGroup, default: []].append((idx, item))
        }
        let defaultOrder: [SearchSectionGroup] = [.appsAndExtensions, .documents, .defaultWebSearch]
        return defaultOrder.compactMap { grp in
            guard let list = buckets[grp], !list.isEmpty else { return nil }
            return (group: grp, items: list)
        }
        .sorted { lhs, rhs in
            (lhs.items.first?.0 ?? Int.max) < (rhs.items.first?.0 ?? Int.max)
        }
    }

    public func refreshSearch(debounced: Bool = false) {
        refreshSearchInternal(debounced: debounced, queryOverride: nil)
    }

    private func refreshSearchInternal(debounced: Bool, queryOverride: String?) {
        searchTask?.cancel()
        searchGeneration &+= 1
        let gen = searchGeneration
        let raw = queryOverride ?? queryText
        let parsed = SearchQuery(rawText: raw, mode: searchMode, activeExtensionID: activeExtensionID)
        let search = makeSearch(for: parsed)

        if raw.hasPrefix(">") {
            terminalCommand = String(raw.dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        if parsed.isPathNavigation {
            inlineFilePath = (raw as NSString).expandingTildeInPath
        } else if activeExtensionID == nil {
            inlineFilePath = nil
        }

        isSearching = true
        searchTask = Task { [weak self] in
            if debounced && !raw.isEmpty && !parsed.isPathNavigation {
                try? await Task.sleep(nanoseconds: 35_000_000)
            }
            guard !Task.isCancelled else { return }

            let worker = Task.detached(priority: .userInitiated, operation: search)
            let results = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard let self, !Task.isCancelled, self.searchGeneration == gen else { return }
            if self.queryText != raw {
                self.refreshSearchInternal(debounced: false, queryOverride: nil)
                return
            }
            self.items = results
            if self.listReadyAt == .distantFuture {
                self.listReadyAt = Date().addingTimeInterval(Self.minimumConfirmationInterval)
            }
            self.lastCompletedQuery = raw
            self.selectedItemIndex = 0
            self.selectedDockActionIndex = 0
            self.isSearching = false
        }
    }

    /// The work behind one state of the search field: the opened row's own list, or a normal search.
    private func makeSearch(for query: SearchQuery) -> @Sendable () async -> [SearchItem] {
        let snap = settingsStore.snapshot
        let service = searchService
        let context = SearchContext(
            maxResults: snap.maxSearchResults,
            fuzzyAppSearch: snap.fuzzyAppSearch,
            appSearchPaths: snap.appSearchPaths,
            fileSearchPaths: snap.fileSearchPaths,
            exclusionPaths: snap.exclusionPaths,
            excludedFolderNames: Set(snap.excludedFolderNames),
            excludedSuffixes: snap.excludedSuffixes,
            preferredLanguage: snap.preferredLanguage
        )
        // `>`, `/` and `~` start a command or file navigation in every mode.
        guard let openedRow, !query.isPathNavigation, !query.rawText.hasPrefix(">") else {
            return { await service.search(query: query, context: context) }
        }
        return {
            let rows = await service.enterExtension(item: openedRow, subQuery: query.cleanText, context: context)
            guard rows.isEmpty, !query.cleanText.isEmpty else { return rows }
            // Nothing matches, or the row has no list of its own (`json`, a running app): then typing searches as usual.
            let wholeList = await service.enterExtension(item: openedRow, subQuery: "", context: context)
            return wholeList.isEmpty ? await service.search(query: query, context: context) : []
        }
    }

    public func moveSelection(delta: Int) {
        guard !items.isEmpty else { return }
        selectedItemIndex = max(0, min(items.count - 1, selectedItemIndex + delta))
        selectedDockActionIndex = 0
        pendingConfirmationItem = nil
        pendingConfirmationActionIndex = nil
    }

    public func moveDockSelection(delta: Int) {
        let count = activeDockActions.count
        guard count > 0 else { return }
        selectedDockActionIndex = (selectedDockActionIndex + delta + count) % count
    }

    public func cycleSearchMode() {
        switch searchMode {
        case .hybrid: searchMode = .appsFirst
        case .appsFirst: searchMode = .docsFirst
        case .docsFirst: searchMode = .hybrid
        }
        refreshSearch()
    }

    public func applyFilterPrefix(_ prefix: SearchFilterPrefix) {
        let current = queryText.trimmingCharacters(in: .whitespaces)
        let stripped: String
        if let first = current.first, ["'", ",", "~", "/"].contains(String(first)) {
            stripped = String(current.dropFirst())
        } else {
            stripped = current
        }
        queryText = prefix.rawValue + stripped
        refreshSearch()
    }

    public func enterSecondaryModeForSelection() {
        guard let item = selectedItem else { return }
        if item.category == .folder, let path = item.filePath {
            inlineFilePath = path
            queryText = path.hasSuffix("/") ? path : path + "/"
            refreshSearch()
            return
        }
        if item.supportsSecondaryMode {
            openList(of: item)
        } else {
            isMetadataMode.toggle()
        }
    }

    /// Shows the row's own list in place of the results: Tab, and Return on a row whose action is to open it (BUG-O47).
    private func openList(of row: SearchItem) {
        activeExtensionID = row.id
        activeExtensionTitle = row.alias ?? row.title
        openedRow = row
        // The keyword that found the row is no filter for its list. What follows it is: `kill chrome`.
        queryText = row.metadata["filter"] ?? ""
        refreshSearch()
    }

    public func exitSecondaryModeOrNavigateUp() {
        if let path = inlineFilePath, path != "/" {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            inlineFilePath = parent
            queryText = parent == "/" ? "/" : parent + "/"
            refreshSearch()
            return
        }
        if activeExtensionID != nil {
            activeExtensionID = nil
            activeExtensionTitle = nil
            queryText = ""
            refreshSearch()
        }
    }

    public func recallHistory(older: Bool) {
        guard queryText.isEmpty, !searchHistory.isEmpty else { return }
        if older {
            historyCursor = min(searchHistory.count - 1, historyCursor + 1)
        } else {
            historyCursor = max(-1, historyCursor - 1)
        }
        if historyCursor >= 0, searchHistory.indices.contains(historyCursor) {
            queryText = searchHistory[historyCursor].query
            refreshSearch()
        }
    }

    public func recordQueryToHistory() {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchHistory.removeAll { $0.query == trimmed }
        searchHistory.insert(SearchHistoryEntry(query: trimmed), at: 0)
        if searchHistory.count > 100 {
            searchHistory.removeLast(searchHistory.count - 100)
        }
        historyCursor = -1
    }

    /// Pointer click on a result row: selects it at once; a second click on the same row within the system
    /// double-click interval runs its primary action exactly once (BUG-O36). A stacked
    /// `.onTapGesture(count: 2)` + `.onTapGesture` held every single click back until the double-click timeout.
    public func handleRowClick(at index: Int, timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard items.indices.contains(index) else { return }
        let isDoubleClick = lastRowClickIndex == index && (timestamp - lastRowClickAt) <= NSEvent.doubleClickInterval
        selectedItemIndex = index
        if isDoubleClick {
            lastRowClickIndex = nil
            lastRowClickAt = 0
            executeSelectedAction()
        } else {
            lastRowClickIndex = index
            lastRowClickAt = timestamp
        }
    }

    public func executeSelectedAction(at dockIndex: Int? = nil) {
        guard !isListSettling else { return }
        if isSearching && lastCompletedQuery != queryText {
            let targetQuery = queryText
            let search = makeSearch(for: SearchQuery(rawText: targetQuery, mode: searchMode, activeExtensionID: activeExtensionID))
            searchTask?.cancel()
            searchGeneration &+= 1
            let gen = searchGeneration
            searchTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let results = await search()
                guard !Task.isCancelled, self.searchGeneration == gen else { return }
                self.items = results
                self.lastCompletedQuery = targetQuery
                self.selectedItemIndex = 0
                self.selectedDockActionIndex = 0
                self.isSearching = false
                // Return came before this list was on screen. Never end a process the user has not seen: the next Return
                // does that.
                if let action = self.activeDockActions.dropFirst(dockIndex ?? 0).first,
                   action.kind == .killProcess, !action.requiresConfirmation { return }
                self.performActionExecution(dockIndex: dockIndex)
            }
            return
        }
        performActionExecution(dockIndex: dockIndex)
    }

    private func performActionExecution(dockIndex: Int?, explicitItem: SearchItem? = nil) {
        guard let item = explicitItem ?? selectedItem else { return }
        let actions = item.actions
        let idx = dockIndex ?? pendingConfirmationActionIndex ?? selectedDockActionIndex
        guard actions.indices.contains(idx) else { return }
        let action = actions[idx]

        let isConfirmingPending = (pendingConfirmationItem?.id == item.id && pendingConfirmationActionIndex == idx && (dockIndex == nil || dockIndex == idx))
        if action.requiresConfirmation && !isConfirmingPending {
            pendingConfirmationItem = item
            pendingConfirmationActionIndex = idx
            pendingConfirmationPresentedAt = Date()
            return
        }
        if action.requiresConfirmation,
           let presentedAt = pendingConfirmationPresentedAt,
           Date().timeIntervalSince(presentedAt) < Self.minimumConfirmationInterval {
            // Too fast to be a deliberate second confirmation (auto-repeat / double invocation).
            return
        }
        pendingConfirmationItem = nil
        pendingConfirmationActionIndex = nil
        recordQueryToHistory()

        Task { [weak self] in
            guard let self else { return }
            let result = try? await searchService.execute(action: action, on: item)
            if case .inAppSearch = result?.enteredExtensionMode {
                self.openList(of: item)
                self.listReadyAt = .distantFuture
            } else if let mode = result?.enteredExtensionMode {
                self.onOpenSecondaryWindow?(mode)
            }
            if let updated = result?.updatedQuery {
                self.queryText = updated
                self.refreshSearch()
            }
            if let msg = result?.bannerMessage {
                self.bannerToast = msg
            }
            if (result?.shouldDismissLauncher ?? true) && !self.isPinned {
                self.onDismiss?()
            }
        }
    }

    /// Saves through `WindowManagementServicing.saveCustomLayout` (validation + duplicate guard) and applies it.
    /// Returns a user-facing error message instead of persisting an invalid/duplicate layout.
    @discardableResult
    public func saveAndApplyCustomLayout(_ layout: CustomWindowLayout) -> String? {
        guard let service = windowManagementService else {
            let message = "Window management is unavailable."
            bannerToast = message
            return message
        }
        do {
            try service.saveCustomLayout(layout)
        } catch {
            let message = error.localizedDescription
            bannerToast = message
            return message
        }
        service.applyCustomLayout(layout)
        return nil
    }

    public func deleteCustomLayout(id: String) {
        windowManagementService?.deleteCustomLayout(id: id)
    }

    public func executeRow(at visibleNumber: Int) {
        let idx = visibleNumber - 1
        guard items.indices.contains(idx), !isListSettling else { return }
        // Execute exactly the row the user sees now, even if a newer search is still in flight;
        // re-querying first could shift indices and run a different (fresh first) result.
        let visibleItem = items[idx]
        selectedItemIndex = idx
        selectedDockActionIndex = 0
        performActionExecution(dockIndex: 0, explicitItem: visibleItem)
    }
}

@MainActor
public final class ClipboardViewModel: ObservableObject {
    @Published public var query: String = ""
    @Published public var selectedKind: ClipboardItemKind = .all
    @Published public var selectedGroupID: String?
    @Published public var showGroupBar: Bool = true
    @Published public var isPinned: Bool = false
    @Published public var isPaused: Bool = false
    @Published public var viewMode: ClipboardViewMode
    @Published public var items: [ClipboardEntryDTO] = []
    @Published public var groups: [ClipboardGroupDTO] = []
    @Published public var selectedItemIDs: Set<String> = []
    @Published public var focusedItemID: String?
    @Published public var isPreviewPopoverVisible: Bool = false
    @Published public var editingItem: ClipboardEntryDTO?
    @Published public var isSequentialModeActive: Bool = false
    @Published public var sequentialQueue: [ClipboardEntryDTO] = []
    @Published public var sequentialOrder: SequentialPasteOrder = .fifo
    @Published public var sequentialBehavior: SequentialPasteBehavior = .pasteAndRemove
    @Published public var autoCloseWhenQueueEmpty: Bool = true
    @Published public var showShortcutsPopover: Bool = false
    @Published public var hasExplicitSelectionInSession: Bool = false
    /// Non-nil while a "Clear Unpinned" confirmation is pending (number of rows that would be deleted).
    @Published public var pendingClearUnpinnedCount: Int?
    /// Card-view type filter menu (a self-drawn `.overlay`): owned here so the window controller can close it on Esc
    /// before closing the clipboard and reset it on hide (BUG-O34).
    @Published public var isCardFilterMenuVisible: Bool = false

    public var service: ClipboardServicing?
    public var onDismiss: (() -> Void)?
    public var onBeforeSystemPaste: ((@escaping @MainActor () -> Void) -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onAnnotateImage: ((String) -> Void)?
    public var onPinToDesktop: ((ClipboardEntryDTO) -> Void)?
    public var onCreateSnippet: ((ClipboardEntryDTO) -> Void)?
    public var onSaveToVault: ((ClipboardEntryDTO) -> Void)?

    private var reloadGeneration: UInt64 = 0
    private var reloadTask: Task<Void, Never>?
    private var pendingSelectFirstOnReload: Bool = false
    private var lastRowClickID: String?
    private var lastRowClickAt: TimeInterval = 0

    public init(settingsStore: SettingsStore = .shared, service: ClipboardServicing? = nil) {
        self.viewMode = settingsStore.snapshot.clipboardViewMode
        self.service = service
    }

    public var focusedItem: ClipboardEntryDTO? {
        if let focusedItemID, let match = items.first(where: { $0.id == focusedItemID }) {
            return match
        }
        return items.first
    }

    public func reload(selectFirst: Bool = false) {
        guard let service else { return }
        if selectFirst {
            pendingSelectFirstOnReload = true
        }
        reloadTask?.cancel()
        reloadGeneration &+= 1
        let expectedGen = reloadGeneration
        let currentQuery = query
        let currentKind = selectedKind
        let currentGroupID = selectedGroupID
        let shouldSyncPasteboard = selectFirst
        let highlightPref = SettingsStore.shared.snapshot.clipboardFirstRowHighlight

        reloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if shouldSyncPasteboard {
                await service.syncPasteboardNow()
                guard !Task.isCancelled, self.reloadGeneration == expectedGen else { return }
            }
            async let loadedGroups = service.loadGroups()
            async let loadedItems = service.loadItems(query: currentQuery, kind: currentKind, groupID: currentGroupID)
            let (groups, items) = await (loadedGroups, loadedItems)
            guard !Task.isCancelled, self.reloadGeneration == expectedGen else { return }

            self.groups = groups
            self.items = items

            let shouldPickFirst = self.pendingSelectFirstOnReload
                || self.focusedItemID == nil
                || !items.contains(where: { $0.id == self.focusedItemID })
            self.pendingSelectFirstOnReload = false

            if shouldPickFirst {
                let targetItem: ClipboardEntryDTO? = {
                    if highlightPref == .firstUnpinnedRow,
                       let unpinned = items.first(where: { !$0.isPinned }) {
                        return unpinned
                    }
                    return items.first
                }()
                if let targetItem {
                    self.focusedItemID = targetItem.id
                    self.selectedItemIDs = [targetItem.id]
                } else {
                    self.focusedItemID = nil
                    self.selectedItemIDs = []
                }
            }
        }
    }

    public func moveSelection(delta: Int) {
        guard !items.isEmpty else { return }
        let idx = items.firstIndex(where: { $0.id == focusedItemID }) ?? 0
        let next = max(0, min(items.count - 1, idx + delta))
        focusedItemID = items[next].id
        selectedItemIDs = [items[next].id]
        hasExplicitSelectionInSession = true
    }

    public func handleRowClick(
        _ item: ClipboardEntryDTO,
        clickCount: Int? = nil,
        timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime,
        singleClickPaste: Bool? = nil
    ) {
        let resolvedClicks = clickCount ?? (NSApp.currentEvent?.clickCount ?? 1)
        let resolvedSingleClick = singleClickPaste ?? SettingsStore.shared.snapshot.clipboardSingleClickPaste
        let isDoubleClick = (resolvedClicks >= 2)
            || (lastRowClickID == item.id && (timestamp - lastRowClickAt) <= NSEvent.doubleClickInterval)
        lastRowClickID = item.id
        lastRowClickAt = timestamp

        focusedItemID = item.id
        selectedItemIDs = [item.id]
        hasExplicitSelectionInSession = true

        if resolvedSingleClick || isDoubleClick {
            pasteFocused(plainText: nil)
        }
    }

    public func pasteFocused(plainText: Bool? = nil) {
        guard let item = focusedItem else { return }
        let shouldDismiss = !isPinned
        let svc = service
        let beforePaste = onBeforeSystemPaste
        let dismiss = onDismiss

        Task { @MainActor in
            if let svc {
                await svc.paste(item: item, plainText: plainText, triggerSystemPaste: false)
            } else {
                writeFallbackToPasteboard(item)
            }
            if shouldDismiss {
                dismiss?()
            }
            if let svc {
                if let beforePaste {
                    beforePaste {
                        Task { @MainActor in
                            await svc.dispatchSystemPaste()
                        }
                    }
                } else {
                    await svc.dispatchSystemPaste()
                }
            }
        }
    }

    public func copyFocused() {
        guard let item = focusedItem else { return }
        let shouldDismiss = !isPinned
        let svc = service
        let dismiss = onDismiss

        Task { @MainActor in
            if let svc {
                await svc.copy(item: item)
            } else {
                writeFallbackToPasteboard(item)
            }
            if shouldDismiss {
                dismiss?()
            }
        }
    }

    private func writeFallbackToPasteboard(_ item: ClipboardEntryDTO) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if item.kind == .image {
            let pbItem = NSPasteboardItem()
            if let path = item.imagePath,
               let img = NSImage(contentsOfFile: path) ?? item.thumbnailImageData.flatMap(NSImage.init(data:)) {
                if let pngData = try? Data(contentsOf: URL(fileURLWithPath: path)), !pngData.isEmpty {
                    pbItem.setData(pngData, forType: .png)
                }
                if let tiff = img.tiffRepresentation {
                    pbItem.setData(tiff, forType: .tiff)
                }
                pb.writeObjects([pbItem])
                return
            } else if let thumbData = item.thumbnailImageData, let img = NSImage(data: thumbData) {
                pbItem.setData(thumbData, forType: .png)
                if let tiff = img.tiffRepresentation {
                    pbItem.setData(tiff, forType: .tiff)
                }
                pb.writeObjects([pbItem])
                return
            }
        }
        if item.kind == .file && !item.filePaths.isEmpty {
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            pb.writeObjects(urls)
            return
        }
        pb.setString(item.text, forType: .string)
    }

    public func togglePinFocused() {
        guard let item = focusedItem else { return }
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].isPinned.toggle()
        }
        if let service {
            Task { await service.togglePin(itemID: item.id) }
        }
    }

    public func deleteFocused() {
        guard let item = focusedItem else { return }
        let removedIdx = items.firstIndex(where: { $0.id == item.id }) ?? 0
        items.removeAll { $0.id == item.id }
        selectedItemIDs.remove(item.id)
        if !items.isEmpty {
            let nextIdx = min(removedIdx, items.count - 1)
            focusedItemID = items[nextIdx].id
        } else {
            focusedItemID = nil
            isPreviewPopoverVisible = false
        }
        if let service {
            Task { await service.delete(itemID: item.id) }
        }
    }

    /// `true` when a search query, kind filter, or group filter narrows the visible list.
    public var hasActiveListFilter: Bool {
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasGroup = !(selectedGroupID == nil || selectedGroupID == "" || selectedGroupID == "all")
        return hasQuery || selectedKind != .all || hasGroup
    }

    /// Clears unpinned history. With an active query/kind/group filter only the currently visible
    /// unpinned rows are deleted; rows outside the filter are never touched.
    public func clearUnpinned() {
        pendingClearUnpinnedCount = nil
        let scopedToFilter = hasActiveListFilter
        let visibleUnpinnedIDs = items.filter { !$0.isPinned }.map(\.id)
        items.removeAll { !$0.isPinned }
        selectedItemIDs.subtract(visibleUnpinnedIDs)
        if let focused = focusedItemID, !items.contains(where: { $0.id == focused }) {
            focusedItemID = items.first?.id
        }
        if items.isEmpty { isPreviewPopoverVisible = false }
        if let service {
            if scopedToFilter {
                guard !visibleUnpinnedIDs.isEmpty else { return }
                Task { await service.delete(itemIDs: visibleUnpinnedIDs) }
            } else {
                Task { await service.clearUnpinned() }
            }
        }
    }

    /// First step of the two-step "Clear Unpinned" flow (`⇧⌘⌫` / context menu). Never deletes.
    public func requestClearUnpinned() {
        let count = items.filter { !$0.isPinned }.count
        pendingClearUnpinnedCount = count > 0 ? count : nil
    }

    public func confirmClearUnpinned() {
        guard pendingClearUnpinnedCount != nil else { return }
        clearUnpinned()
    }

    public func cancelClearUnpinned() {
        pendingClearUnpinnedCount = nil
    }

    /// Image rows cannot be edited as text (the store rejects them as `invalidEditTarget`).
    public func canInlineEdit(_ item: ClipboardEntryDTO?) -> Bool {
        guard let item else { return false }
        return item.kind != .image && item.kind != .file
    }

    public func beginInlineEditFocused() {
        guard canInlineEdit(focusedItem) else { return }
        editingItem = focusedItem
    }

    /// Persists an inline text edit first and only then refreshes rows from the store
    /// (no optimistic mutation that could diverge from SQLite on failure).
    public func commitInlineEdit(itemID: String, newText: String) {
        editingItem = nil
        guard let service else {
            if let idx = items.firstIndex(where: { $0.id == itemID }) {
                items[idx].text = newText
            }
            return
        }
        Task { @MainActor [weak self] in
            await service.updateText(itemID: itemID, newText: newText)
            self?.reload()
        }
    }

    public func selectAndPaste(oneBasedIndex: Int, plainText: Bool? = nil) {
        let idx = oneBasedIndex - 1
        guard items.indices.contains(idx) else { return }
        focusedItemID = items[idx].id
        selectedItemIDs = [items[idx].id]
        hasExplicitSelectionInSession = true
        pasteFocused(plainText: plainText)
    }

    public func selectKindFilter(oneBasedIndex: Int) {
        let kinds = ClipboardItemKind.allCases
        let idx = oneBasedIndex - 1
        guard kinds.indices.contains(idx) else { return }
        selectedKind = kinds[idx]
        reload(selectFirst: true)
    }
}

public struct SnippetInteractiveField: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case input(defaultValue: String)
        case multiline(defaultValue: String)
        case dropdown(options: [String])
        case checkbox(checkedValue: String)
    }

    public let id: String
    public let key: String
    public let label: String
    public let rawPlaceholder: String
    public let kind: Kind

    public init(id: String, key: String, label: String, rawPlaceholder: String, kind: Kind) {
        self.id = id
        self.key = key
        self.label = label
        self.rawPlaceholder = rawPlaceholder
        self.kind = kind
    }
}

@MainActor
public final class SnippetsViewModel: ObservableObject {
    @Published public var groups: [SnippetGroupDTO] = []
    @Published public var snippets: [SnippetEntryDTO] = []
    @Published public var selectedGroupID: String?
    @Published public var selectedSnippetID: String?
    @Published public var pendingDeleteSnippetID: String?
    @Published public var searchQuery: String = ""
    @Published public var activePlaceholderPromptSnippet: SnippetEntryDTO?
    @Published public var placeholderDraftValues: [String: String] = [:]
    @Published public var lastStatusMessage: String?
    @Published public var lastRunOutput: String?
    @Published public var validationErrorMessage: String?
    @Published public var isPinned: Bool = false
    @Published public var isPresentingFilePanel: Bool = false
    /// Dynamic-placeholder menu (a self-drawn `.overlay`): owned here so the window controller can close it on Esc
    /// before closing the Snippets Manager and reset it on hide (BUG-O34).
    @Published public var isPlaceholderMenuVisible: Bool = false

    public var service: SnippetServicing?
    public var onInspectOrisnp: ((URL) throws -> (groups: Int, snippets: Int, scriptCount: Int))?
    public var onImportOrisnp: ((URL) async throws -> [SnippetEntryDTO])?
    public var onExportOrisnp: ((URL, [SnippetGroupDTO], [SnippetEntryDTO]) async throws -> Void)?
    private var pendingPersistenceTask: Task<Void, Never>?

    public init(service: SnippetServicing? = nil) {
        self.service = service
    }

    public var selectedSnippet: SnippetEntryDTO? {
        snippets.first(where: { $0.id == selectedSnippetID }) ?? snippets.first
    }

    public static func isEmptySnippet(_ snippet: SnippetEntryDTO) -> Bool {
        snippet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            snippet.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func enqueuePersistence(_ operation: @escaping @MainActor () async -> Void) {
        let previous = pendingPersistenceTask
        pendingPersistenceTask = Task { @MainActor in
            _ = await previous?.value
            await operation()
        }
    }

    public func reload() {
        Task { [weak self] in
            guard let self else { return }
            await self.reloadAsync()
        }
    }

    @discardableResult
    public func createNewGroup(name: String? = nil, colorHex: String = "#0088FE") -> SnippetGroupDTO {
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = (base?.isEmpty == false ? base! : nil) ?? OribarL10n.pick(en: "Custom", zh: "自定义分组")
        var candidate = baseName
        var suffix = 2
        while groups.contains(where: { $0.name == candidate }) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
        }
        let group = SnippetGroupDTO(id: UUID().uuidString, name: candidate, colorHex: colorHex)
        groups.append(group)
        if let service {
            enqueuePersistence {
                await service.createGroup(id: group.id, name: group.name, colorHex: group.colorHex)
            }
        }
        return group
    }

    public func deleteGroup(id: String) {
        guard id != "all" else { return }
        groups.removeAll { $0.id == id }
        for i in snippets.indices where snippets[i].groupID == id {
            snippets[i].groupID = "all"
        }
        if selectedGroupID == id {
            selectedGroupID = "all"
        }
        if let service {
            enqueuePersistence {
                await service.deleteGroup(id: id)
            }
        }
    }

    public func assignSnippet(id: String, toGroupID groupID: String) {
        guard let idx = snippets.firstIndex(where: { $0.id == id }) else { return }
        snippets[idx].groupID = groupID
        persistSnippet(id: id)
        if let sel = selectedGroupID, sel != "all", sel != groupID, service != nil {
            reload()
        }
    }

    @discardableResult
    public func createNewSnippet(title: String = "New Snippet", content: String = "Hello {clipboard}!") -> SnippetEntryDTO? {
        let targetGroupID = (selectedGroupID != nil && selectedGroupID != "all") ? selectedGroupID! : "all"
        let s = SnippetEntryDTO(title: title, content: content, groupID: targetGroupID)
        guard !Self.isEmptySnippet(s) else {
            let msg = OribarL10n.pick(
                en: "Snippet title and content cannot both be empty.",
                zh: "片段标题和内容不能同时为空。"
            )
            validationErrorMessage = msg
            lastStatusMessage = msg
            return nil
        }
        validationErrorMessage = nil
        snippets.insert(s, at: 0)
        selectedSnippetID = s.id
        if let service {
            enqueuePersistence {
                await service.saveSnippet(s)
            }
        }
        return s
    }

    @discardableResult
    public func saveSnippet(_ snippet: SnippetEntryDTO) async -> Bool {
        guard !Self.isEmptySnippet(snippet) else {
            let msg = OribarL10n.pick(
                en: "Snippet title and content cannot both be empty.",
                zh: "片段标题和内容不能同时为空。"
            )
            validationErrorMessage = msg
            lastStatusMessage = msg
            return false
        }
        validationErrorMessage = nil
        if let idx = snippets.firstIndex(where: { $0.id == snippet.id }) {
            snippets[idx] = snippet
        } else {
            snippets.insert(snippet, at: 0)
        }
        if let service {
            enqueuePersistence {
                await service.saveSnippet(snippet)
            }
            await pendingPersistenceTask?.value
        }
        return true
    }

    public func persistSnippet(id: String) {
        guard let idx = snippets.firstIndex(where: { $0.id == id }) else { return }
        snippets[idx].updatedAt = Date()
        let updated = snippets[idx]
        guard !Self.isEmptySnippet(updated) else {
            let msg = OribarL10n.pick(
                en: "Snippet title and content cannot both be empty.",
                zh: "片段标题和内容不能同时为空。"
            )
            validationErrorMessage = msg
            lastStatusMessage = msg
            return
        }
        validationErrorMessage = nil
        if let service {
            enqueuePersistence {
                await service.saveSnippet(updated)
            }
        }
    }

    /// Two-step UI delete: request (shows confirmation) -> confirm. `deleteSnippet(id:)` stays immediate for programmatic use.
    public func requestDeleteSnippet(id: String) {
        guard snippets.contains(where: { $0.id == id }) else { return }
        pendingDeleteSnippetID = id
    }

    public func confirmDeleteSnippet() {
        guard let id = pendingDeleteSnippetID else { return }
        pendingDeleteSnippetID = nil
        deleteSnippet(id: id)
    }

    public func cancelDeleteSnippet() {
        pendingDeleteSnippetID = nil
    }

    public func deleteSnippet(id: String) {
        if pendingDeleteSnippetID == id { pendingDeleteSnippetID = nil }
        snippets.removeAll { $0.id == id }
        if selectedSnippetID == id {
            selectedSnippetID = snippets.first?.id
        }
        validationErrorMessage = nil
        if let service {
            enqueuePersistence {
                await service.deleteSnippet(id: id)
            }
        }
    }

    public func insertDynamicToken(_ token: String) {
        guard let idx = snippets.firstIndex(where: { $0.id == selectedSnippetID }) else { return }
        snippets[idx].content.append(token)
        persistSnippet(id: snippets[idx].id)
    }

    public static func parseInteractivePlaceholders(in template: String) -> [SnippetInteractiveField] {
        var fields: [SnippetInteractiveField] = []
        var seenKeys = Set<String>()
        var cursor = template.startIndex
        while cursor < template.endIndex {
            if template[cursor] == "{",
               let close = template[template.index(after: cursor)...].firstIndex(of: "}") {
                let inner = String(template[template.index(after: cursor)..<close]).trimmingCharacters(in: .whitespaces)
                if let parsed = parseInteractiveField(inner: inner) {
                    if !seenKeys.contains(parsed.key) {
                        seenKeys.insert(parsed.key)
                        fields.append(parsed)
                    }
                }
                cursor = template.index(after: close)
            } else {
                cursor = template.index(after: cursor)
            }
        }
        return fields
    }

    private static func parseInteractiveField(inner: String) -> SnippetInteractiveField? {
        guard !inner.isEmpty else { return nil }
        let keyPart: String
        let argPart: String?
        if let colon = inner.firstIndex(of: ":") {
            keyPart = String(inner[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let rest = String(inner[inner.index(after: colon)...])
            argPart = rest.isEmpty ? nil : rest
        } else {
            keyPart = inner.lowercased()
            argPart = nil
        }

        switch keyPart {
        case "input":
            let nameAndDefault = parseNameAndDefault(argPart ?? "Input")
            return SnippetInteractiveField(
                id: inner,
                key: nameAndDefault.name,
                label: nameAndDefault.name,
                rawPlaceholder: inner,
                kind: .input(defaultValue: nameAndDefault.defaultValue)
            )
        case "multiline":
            let nameAndDefault = parseNameAndDefault(argPart ?? "Text")
            return SnippetInteractiveField(
                id: inner,
                key: nameAndDefault.name,
                label: nameAndDefault.name,
                rawPlaceholder: inner,
                kind: .multiline(defaultValue: nameAndDefault.defaultValue)
            )
        case "dropdown":
            let rawArg = argPart ?? ""
            let label: String
            let optionsRaw: String
            if let colon = rawArg.firstIndex(of: ":") {
                let parsedLabel = String(rawArg[..<colon]).trimmingCharacters(in: .whitespaces)
                label = parsedLabel.isEmpty ? "Selection" : parsedLabel
                optionsRaw = String(rawArg[rawArg.index(after: colon)...])
            } else {
                label = "Selection"
                optionsRaw = rawArg
            }
            let delimiter: Character = optionsRaw.contains("|") ? "|" : ","
            let options = optionsRaw
                .split(separator: delimiter, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return SnippetInteractiveField(
                id: inner,
                key: label,
                label: label,
                rawPlaceholder: inner,
                kind: .dropdown(options: options)
            )
        case "checkbox":
            let rawArg = argPart ?? "Option"
            let label: String
            let checkedValue: String
            if let eq = rawArg.firstIndex(of: "=") {
                label = String(rawArg[..<eq]).trimmingCharacters(in: .whitespaces)
                checkedValue = String(rawArg[rawArg.index(after: eq)...])
            } else {
                label = rawArg.trimmingCharacters(in: .whitespaces)
                checkedValue = label
            }
            return SnippetInteractiveField(
                id: inner,
                key: label,
                label: label,
                rawPlaceholder: inner,
                kind: .checkbox(checkedValue: checkedValue)
            )
        default:
            return nil
        }
    }

    private static func parseNameAndDefault(_ arg: String) -> (name: String, defaultValue: String) {
        if let eq = arg.firstIndex(of: "=") {
            return (
                String(arg[..<eq]).trimmingCharacters(in: .whitespaces),
                String(arg[arg.index(after: eq)...])
            )
        }
        if let colon = arg.firstIndex(of: ":") {
            return (
                String(arg[..<colon]).trimmingCharacters(in: .whitespaces),
                String(arg[arg.index(after: colon)...])
            )
        }
        return (arg.trimmingCharacters(in: .whitespaces), "")
    }

    public func requestRunSnippet(_ snippet: SnippetEntryDTO) {
        guard snippet.isEnabled else {
            lastRunOutput = OribarL10n.pick(
                en: "Snippet is disabled — review and enable it first.",
                zh: "该脚本片段已禁用，请先审查并启用后再执行。"
            )
            return
        }
        let fields = Self.parseInteractivePlaceholders(in: snippet.content)
        if fields.isEmpty {
            activePlaceholderPromptSnippet = nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.executeSnippet(snippet, placeholderValues: [:])
            }
            return
        }
        var seeded: [String: String] = [:]
        for field in fields {
            switch field.kind {
            case .input(let defVal), .multiline(let defVal):
                seeded[field.key] = defVal
            case .dropdown(let opts):
                seeded[field.key] = opts.first ?? ""
            case .checkbox:
                seeded[field.key] = "false"
            }
        }
        placeholderDraftValues = seeded
        activePlaceholderPromptSnippet = snippet
    }

    public func cancelPlaceholderPrompt() {
        activePlaceholderPromptSnippet = nil
    }

    @discardableResult
    public func confirmPlaceholderPrompt() async -> String? {
        guard let snippet = activePlaceholderPromptSnippet else { return nil }
        let values = placeholderDraftValues
        activePlaceholderPromptSnippet = nil
        return await executeSnippet(snippet, placeholderValues: values)
    }

    @discardableResult
    public func executeSnippet(_ snippet: SnippetEntryDTO, placeholderValues: [String: String]) async -> String {
        guard await saveSnippet(snippet) else {
            return validationErrorMessage ?? ""
        }
        let output: String
        if let service {
            output = await service.runSnippet(snippet, placeholderValues: placeholderValues)
        } else {
            output = expandDynamicPlaceholders(snippet.content, formValues: placeholderValues)
        }
        lastRunOutput = output
        return output
    }

    /// Evaluates dynamic tokens (`{date}`, `{date:fmt}`, `{time}`, `{time:fmt}`, `{datetime}`, `{uuid}`, `{clipboard}`, `{cursor}`)
    /// locally when no external `SnippetServicing` backend is bound yet.
    public func expandDynamicPlaceholders(
        _ template: String,
        formValues: [String: String] = [:],
        now: Date = Date()
    ) -> String {
        var result = template
        for field in Self.parseInteractivePlaceholders(in: template) {
            let token = "{\(field.rawPlaceholder)}"
            let val = formValues[field.key] ?? formValues[field.rawPlaceholder]
            let replacement: String
            switch field.kind {
            case .input(let defVal), .multiline(let defVal):
                replacement = val ?? defVal
            case .dropdown(let options):
                replacement = val ?? options.first ?? ""
            case .checkbox(let checkedVal):
                let lower = (val ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if lower == "true" || lower == "1" || lower == "yes" {
                    replacement = checkedVal.isEmpty ? field.label : checkedVal
                } else if lower == "false" || lower == "0" || lower == "no" || lower.isEmpty {
                    replacement = ""
                } else {
                    replacement = val ?? ""
                }
            }
            result = result.replacingOccurrences(of: token, with: replacement)
        }

        let datePattern = #"\{date(?::([^}]+))?\}"#
        if let regex = try? NSRegularExpression(pattern: datePattern) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for m in matches {
                guard let fullRange = Range(m.range, in: result) else { continue }
                let fmt: String
                if m.numberOfRanges > 1, let fmtRange = Range(m.range(at: 1), in: result) {
                    fmt = String(result[fmtRange])
                } else {
                    fmt = "yyyy-MM-dd"
                }
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.dateFormat = fmt
                result.replaceSubrange(fullRange, with: df.string(from: now))
            }
        }

        let timePattern = #"\{time(?::([^}]+))?\}"#
        if let regex = try? NSRegularExpression(pattern: timePattern) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for m in matches {
                guard let fullRange = Range(m.range, in: result) else { continue }
                let fmt: String
                if m.numberOfRanges > 1, let fmtRange = Range(m.range(at: 1), in: result) {
                    fmt = String(result[fmtRange])
                } else {
                    fmt = "HH:mm"
                }
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.dateFormat = fmt
                result.replaceSubrange(fullRange, with: df.string(from: now))
            }
        }

        let dtFormatter = DateFormatter()
        dtFormatter.locale = Locale(identifier: "en_US_POSIX")
        dtFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        result = result.replacingOccurrences(of: "{datetime}", with: dtFormatter.string(from: now))
        result = result.replacingOccurrences(of: "{uuid}", with: UUID().uuidString)

        let pasteboardText = NSPasteboard.general.string(forType: .string) ?? ""
        result = result.replacingOccurrences(of: "{clipboard}", with: pasteboardText)
        result = result.replacingOccurrences(of: "{cursor}", with: "")
        return result
    }

    public func presentImportOrisnpPanel() {
        isPresentingFilePanel = true
        defer { isPresentingFilePanel = false }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.json]
        if let orisnpType = UTType(filenameExtension: "orisnp") {
            types.insert(orisnpType, at: 0)
        }
        panel.allowedContentTypes = types
        panel.title = "Import .orisnp Snippets"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let summary = try inspectOrisnpArchive(at: url)
            let alert = NSAlert()
            alert.messageText = "Import \(summary.snippets) Snippet(s)?"
            var info = "Archive '\(url.lastPathComponent)' contains \(summary.groups) group(s) and \(summary.snippets) snippet(s). Conflicting IDs will be duplicated safely instead of overwriting."
            if summary.scriptCount > 0 {
                info += "\n\nSecurity Notice: \(summary.scriptCount) executable script snippet(s) will be imported DISABLED until you review and enable them."
                alert.alertStyle = .warning
            } else {
                alert.alertStyle = .informational
            }
            alert.informativeText = info
            alert.addButton(withTitle: "Import")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        } catch {
            let errAlert = NSAlert()
            errAlert.alertStyle = .critical
            errAlert.messageText = "Cannot Read .orisnp Archive"
            errAlert.informativeText = error.localizedDescription
            errAlert.runModal()
            lastStatusMessage = "Import failed: \(error.localizedDescription)"
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.importOrisnp(from: url)
            } catch {
                self.lastStatusMessage = "Import failed: \(error.localizedDescription)"
                let errAlert = NSAlert()
                errAlert.alertStyle = .critical
                errAlert.messageText = "Snippet Import Failed"
                errAlert.informativeText = error.localizedDescription
                errAlert.runModal()
            }
        }
    }

    public func inspectOrisnpArchive(at url: URL) throws -> (groups: Int, snippets: Int, scriptCount: Int) {
        if let onInspectOrisnp {
            return try onInspectOrisnp(url)
        }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let bundle = try? decoder.decode(OrisnpArchiveBundle.self, from: data) {
            let scripts = bundle.snippets.filter { $0.category == .script }.count
            return (bundle.groups.count, bundle.snippets.count, scripts)
        }
        let plain = try decoder.decode([SnippetEntryDTO].self, from: data)
        let scripts = plain.filter { $0.category == .script }.count
        return (0, plain.count, scripts)
    }

    public func presentExportOrisnpPanel() {
        isPresentingFilePanel = true
        defer { isPresentingFilePanel = false }
        let panel = NSSavePanel()
        var types: [UTType] = []
        if let orisnpType = UTType(filenameExtension: "orisnp") {
            types.append(orisnpType)
        }
        types.append(.json)
        panel.allowedContentTypes = types
        panel.nameFieldStringValue = "OribarSnippets.orisnp"
        panel.title = "Export .orisnp Snippets"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor [weak self] in
            do {
                try await self?.exportOrisnp(to: url)
            } catch {
                self?.lastStatusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    public func importOrisnp(from url: URL) async throws -> [SnippetEntryDTO] {
        let imported: [SnippetEntryDTO]
        if let onImportOrisnp {
            imported = try await onImportOrisnp(url)
            if service != nil {
                await reloadAsync()
            } else {
                for s in imported {
                    if let idx = snippets.firstIndex(where: { $0.id == s.id }) {
                        snippets[idx] = s
                    } else {
                        snippets.append(s)
                    }
                }
            }
        } else if let service {
            imported = try await service.importOrisnp(from: url)
            await reloadAsync()
        } else {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let bundle = try? decoder.decode(OrisnpArchiveBundle.self, from: data) {
                for g in bundle.groups where !groups.contains(where: { $0.id == g.id }) {
                    groups.append(g)
                }
                imported = bundle.snippets
            } else {
                imported = try decoder.decode([SnippetEntryDTO].self, from: data)
            }
            for s in imported {
                if let idx = snippets.firstIndex(where: { $0.id == s.id }) {
                    snippets[idx] = s
                } else {
                    snippets.append(s)
                }
            }
        }
        if let first = imported.first {
            selectedSnippetID = first.id
        }
        lastStatusMessage = OribarL10n.pick(
            en: "Imported \(imported.count) snippet(s)",
            zh: "已导入 \(imported.count) 条片段"
        )
        return imported
    }

    public func exportOrisnp(to url: URL) async throws {
        if let onExportOrisnp {
            try await onExportOrisnp(url, groups, snippets)
        } else if let service {
            try await service.exportOrisnp(to: url)
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let bundle = OrisnpArchiveBundle(groups: groups, snippets: snippets)
            let data = try encoder.encode(bundle)
            try data.write(to: url, options: .atomic)
        }
        lastStatusMessage = OribarL10n.pick(
            en: "Exported \(snippets.count) snippet(s)",
            zh: "已导出 \(snippets.count) 条片段"
        )
    }

    private func reloadAsync() async {
        _ = await pendingPersistenceTask?.value
        guard let service else { return }
        groups = await service.loadGroups()
        snippets = await service.loadSnippets(groupID: selectedGroupID, query: searchQuery)
        if selectedSnippetID == nil || !snippets.contains(where: { $0.id == selectedSnippetID }) {
            selectedSnippetID = snippets.first?.id
        }
    }
}

@MainActor
public final class TranslateViewModel: ObservableObject {
    @Published public var sourceText: String = ""
    @Published public var sourceLanguage: String = "Auto Detect"
    @Published public var targetLanguage: String = "Simplified Chinese"
    @Published public var isPinned: Bool = false
    @Published public var isTranslating: Bool = false
    @Published public var results: [TranslateResultCardDTO] = []
    @Published public var history: [TranslateHistoryItemDTO] = []
    @Published public var historyIndex: Int = -1
    @Published public var showHistoryPopover: Bool = false
    @Published public var maxCharacterLimit: Int = 5000

    public var service: TranslateServicing?
    public var onOpenSettings: (() -> Void)?

    public init(service: TranslateServicing? = nil) {
        self.service = service
    }

    public func performTranslate() {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            return
        }
        isTranslating = true
        Task { [weak self] in
            guard let self else { return }
            if let service {
                let cards = await service.translate(text: trimmed, from: sourceLanguage, to: targetLanguage)
                self.results = cards
                self.history = await service.loadHistory()
            }
            self.isTranslating = false
        }
    }

    public func swapLanguages() {
        guard sourceLanguage != "Auto Detect" else {
            sourceLanguage = targetLanguage
            targetLanguage = "English"
            return
        }
        let tmp = sourceLanguage
        sourceLanguage = targetLanguage
        targetLanguage = tmp
        performTranslate()
    }

    public static func formatIdentifier(_ text: String, style: IdentifierCaseStyle) -> String {
        let words = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return text }
        switch style {
        case .camelCase:
            return words.enumerated().map { idx, w in
                idx == 0 ? w.lowercased() : w.prefix(1).uppercased() + w.dropFirst().lowercased()
            }.joined()
        case .pascalCase:
            return words.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined()
        case .snakeCase:
            return words.map { $0.lowercased() }.joined(separator: "_")
        case .screamingSnake:
            return words.map { $0.uppercased() }.joined(separator: "_")
        case .kebabCase:
            return words.map { $0.lowercased() }.joined(separator: "-")
        }
    }

    public enum IdentifierCaseStyle: String, CaseIterable {
        case camelCase = "varName"
        case pascalCase = "VarName"
        case snakeCase = "var_name"
        case screamingSnake = "VAR_NAME"
        case kebabCase = "var-name"
    }
}

@MainActor
public final class AIChatViewModel: ObservableObject {
    @Published public var roles: [AIRoleDTO] = [
        AIRoleDTO(id: "assistant", name: "General Assistant", iconName: "sparkles", systemPrompt: "You are a concise, helpful macOS productivity assistant.", model: "gpt-4o-mini"),
        AIRoleDTO(id: "coder", name: "Swift Engineer", iconName: "chevron.left.forwardslash.chevron.right", systemPrompt: "You write clean, idiomatic Swift code.", model: "deepseek-reasoner"),
        AIRoleDTO(id: "translator", name: "Polisher & Translator", iconName: "character.book.closed", systemPrompt: "Translate and polish prose cleanly.", model: "gpt-4o")
    ] {
        didSet { syncSelectedRoleWithRoles() }
    }
    @Published public var selectedRoleID: String = "assistant"
    @Published public var messages: [AIChatMessageDTO] = []
    @Published public var draftPrompt: String = ""
    @Published public var isStreaming: Bool = false
    @Published public var isPinned: Bool = false
    @Published public var providerConfig: AIProviderConfigDTO = AIProviderConfigDTO()
    @Published public var expandedReasoningIDs: Set<String> = []
    @Published public var showAPIKeySetupSheet: Bool = false

    public var service: AIChatServicing?

    public init(service: AIChatServicing? = nil) {
        self.service = service
        if let service {
            self.providerConfig = service.providerConfig()
        }
    }

    public var selectedRole: AIRoleDTO {
        roles.first(where: { $0.id == selectedRoleID }) ?? roles[0]
    }

    /// Keeps the highlighted role valid when `roles` is replaced (e.g. runtime roles loaded from the service).
    private func syncSelectedRoleWithRoles() {
        guard !roles.contains(where: { $0.id == selectedRoleID }), let first = roles.first else { return }
        selectedRoleID = first.id
    }

    public func selectRole(id: String) {
        guard roles.contains(where: { $0.id == id }) else { return }
        selectedRoleID = id
    }

    /// `⌘1…⌘9` role switching (1-based, matching the sidebar hints).
    @discardableResult
    public func selectRole(oneBasedIndex: Int) -> Bool {
        let idx = oneBasedIndex - 1
        guard (0..<9).contains(idx), roles.indices.contains(idx) else { return false }
        selectedRoleID = roles[idx].id
        return true
    }

    /// Commits an edited provider draft (the setup sheet's **Save**); the only path that mutates the live config.
    public func commitProviderConfig(_ draft: AIProviderConfigDTO) {
        providerConfig = draft
        service?.updateProviderConfig(draft)
        showAPIKeySetupSheet = false
    }

    public var needsAPIKeySetup: Bool {
        providerConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func inferredProviderName(for model: String) -> String {
        let lower = model.lowercased()
        if lower.contains("deepseek") { return "DeepSeek" }
        if lower.contains("claude") { return "Anthropic" }
        if lower.contains("gemini") { return "Google Gemini" }
        if lower.contains("qwen") { return "Alibaba Bailian" }
        return "OpenAI"
    }

    public func selectModel(_ model: String) {
        providerConfig.selectedModel = model
        providerConfig.providerName = Self.inferredProviderName(for: model)
    }

    public func sendOrStopOrPaste() {
        if isStreaming {
            service?.cancelStreaming()
            isStreaming = false
            return
        }
        let trimmed = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if let lastReply = messages.last(where: { $0.role == .assistant }) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(lastReply.content, forType: .string)
            }
            return
        }
        if needsAPIKeySetup {
            showAPIKeySetupSheet = true
            return
        }

        let userMsg = AIChatMessageDTO(role: .user, content: trimmed)
        messages.append(userMsg)
        draftPrompt = ""
        let assistantID = UUID().uuidString
        messages.append(AIChatMessageDTO(id: assistantID, role: .assistant, content: "", isStreaming: true))
        isStreaming = true

        let role = selectedRole
        let model = providerConfig.selectedModel
        let history = messages.dropLast().map { $0 }

        Task { [weak self] in
            guard let self, let service else { return }
            do {
                try await service.send(messages: history, role: role, model: model) { [weak self] delta, reasoningDelta in
                    guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                    self.messages[idx].content += delta
                    if let reasoningDelta {
                        self.messages[idx].reasoningContent = (self.messages[idx].reasoningContent ?? "") + reasoningDelta
                    }
                }
            } catch {
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].content += "\n\n> Error: \(error.localizedDescription)"
                }
            }
            if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                self.messages[idx].isStreaming = false
            }
            self.isStreaming = false
        }
    }
}

@MainActor
public final class NotesViewModel: ObservableObject {
    @Published public var notes: [NoteEntryDTO] = []
    @Published public var selectedNoteID: String?
    @Published public var searchQuery: String = ""
    @Published public var isPinned: Bool = false
    @Published public var showSidebar: Bool = true
    @Published public var showMarkdownPreview: Bool = false
    @Published public var pendingDeleteNoteID: String?

    public var service: NotesServicing?
    private var reloadGeneration: Int = 0
    private var lastMutationDate: Date = .distantPast
    private var pendingPersistenceTask: Task<Void, Never>?

    public init(service: NotesServicing? = nil) {
        self.service = service
    }

    public var selectedNote: NoteEntryDTO? {
        notes.first(where: { $0.id == selectedNoteID }) ?? notes.first
    }

    private func enqueuePersistence(_ operation: @escaping @MainActor (NotesServicing) async -> Void) {
        let previous = pendingPersistenceTask
        pendingPersistenceTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, let service = self.service else { return }
            await operation(service)
        }
    }

    public func reload() {
        reloadGeneration += 1
        let expectedGen = reloadGeneration
        let startedAt = Date()
        Task { [weak self] in
            guard let self, let service else { return }
            await self.pendingPersistenceTask?.value
            let loaded = await service.loadNotes(query: searchQuery)
            guard self.reloadGeneration == expectedGen && self.lastMutationDate <= startedAt else { return }
            self.notes = loaded
            if self.selectedNoteID == nil || !loaded.contains(where: { $0.id == self.selectedNoteID }) {
                self.selectedNoteID = loaded.first?.id
            }
        }
    }

    /// `true` for a newly created note that has not been given real title or body content yet.
    public static func isUntouchedEmptyNote(_ note: NoteEntryDTO) -> Bool {
        let trimmedTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = note.markdownBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleBlank = trimmedTitle.isEmpty || trimmedTitle == "Untitled Note"
        let bodyBlank = trimmedBody.isEmpty || trimmedBody == "# Quick Note"
        return titleBlank && bodyBlank
    }

    public func createNewNote() {
        // Reuse an existing untouched blank note instead of spawning duplicates on repeated clicks.
        if let existingBlank = notes.first(where: { Self.isUntouchedEmptyNote($0) }) {
            selectedNoteID = existingBlank.id
            pendingDeleteNoteID = nil
            showMarkdownPreview = false
            return
        }
        lastMutationDate = Date()
        let newNote = NoteEntryDTO(
            title: "Untitled Note",
            markdownBody: "# Quick Note\n\n"
        )
        notes.insert(newNote, at: 0)
        selectedNoteID = newNote.id
        pendingDeleteNoteID = nil
        showMarkdownPreview = false
        enqueuePersistence { service in
            await service.saveNote(newNote)
        }
    }

    public func updateBody(_ text: String) {
        guard let idx = notes.firstIndex(where: { $0.id == selectedNoteID }) else { return }
        lastMutationDate = Date()
        notes[idx].markdownBody = text
        let firstLine = text.split(separator: "\n", maxSplits: 1).first.map {
            String($0).trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
        }
        if let firstLine, !firstLine.isEmpty {
            notes[idx].title = String(firstLine.prefix(40))
        }
        notes[idx].updatedAt = Date()
        let updated = notes[idx]
        enqueuePersistence { service in
            await service.saveNote(updated)
        }
    }

    public func togglePinNote(id: String) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        lastMutationDate = Date()
        notes[idx].isPinned.toggle()
        notes[idx].updatedAt = Date()
        notes.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        enqueuePersistence { service in
            await service.togglePin(id: id)
        }
    }

    /// Two-step UI delete: request (shows confirmation) -> confirm. `deleteNote(id:)` stays immediate for programmatic use.
    public func requestDeleteNote(id: String) {
        guard notes.contains(where: { $0.id == id }) else { return }
        pendingDeleteNoteID = id
    }

    public func confirmDeleteNote() {
        guard let id = pendingDeleteNoteID else { return }
        pendingDeleteNoteID = nil
        deleteNote(id: id)
    }

    public func cancelDeleteNote() {
        pendingDeleteNoteID = nil
    }

    public func deleteNote(id: String) {
        if pendingDeleteNoteID == id { pendingDeleteNoteID = nil }
        lastMutationDate = Date()
        notes.removeAll { $0.id == id }
        if selectedNoteID == id {
            selectedNoteID = notes.first?.id
        }
        enqueuePersistence { service in
            await service.deleteNote(id: id)
        }
    }
}

public enum CaptureOverlayPhase: String, Codable, Hashable, Sendable {
    case selecting
    case ready
    case annotating
}

public enum CaptureOverlayMode: String, Codable, Hashable, Sendable, CaseIterable {
    case screenshot
    case recording
}

public struct RecordingCompletionDTO: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileURL: URL
    public let format: RecordingOutputFormat
    public let durationSeconds: TimeInterval
    public let pixelSize: CGSize
    public let fileSizeBytes: Int64

    public init(
        id: String = UUID().uuidString,
        fileURL: URL,
        format: RecordingOutputFormat,
        durationSeconds: TimeInterval,
        pixelSize: CGSize,
        fileSizeBytes: Int64
    ) {
        self.id = id
        self.fileURL = fileURL
        self.format = format
        self.durationSeconds = durationSeconds
        self.pixelSize = pixelSize
        self.fileSizeBytes = fileSizeBytes
    }
}

@MainActor
public final class CaptureSessionViewModel: ObservableObject {
    @Published public var capturePhase: CaptureOverlayPhase = .annotating
    @Published public var overlayMode: CaptureOverlayMode = .screenshot
    @Published public var pendingOverlayAction: String? = nil
    @Published public var topSafeInset: CGFloat = 14
    @Published public var activeAnnotationTool: AnnotationToolKind? = .highlighter
    @Published public var detectedWindowRects: [CGRect] = []
    @Published public var hoveredWindowRect: CGRect? = nil
    @Published public var lastCommittedSelectionRect: CGRect? = nil
    @Published public var nextCounterNumber: Int = 1
    @Published public var pendingTextLocation: CGPoint? = nil
    @Published public var pendingTextTool: AnnotationToolKind = .text
    @Published public var pendingTextDraft: String = ""

    @Published public var selectionRect: CGRect = CGRect(x: 180, y: 120, width: 520, height: 320)
    @Published public var cursorPoint: CGPoint = CGPoint(x: 420, y: 260)
    @Published public var colorFormatIndex: Int = 0
    @Published public var activeTool: AnnotationToolKind = .highlighter
    @Published public var activeColorHex: String = "#FF3B30"
    @Published public var strokeWidth: CGFloat = 4
    @Published public var opacity: CGFloat = 0.85
    @Published public var highlighterVariant: HighlighterVariant = .textSnap
    @Published public var mosaicVariant: MosaicVariant = .pixelate
    @Published public var watermarkText: String = "Oribar"
    @Published public var showWatermark: Bool = false
    @Published public var annotations: [AnnotationShapeDTO] = []
    @Published public var undoStack: [[AnnotationShapeDTO]] = []
    @Published public var beautifyEnabled: Bool = false
    @Published public var beautyPadding: CGFloat = 32
    @Published public var beautyCornerRadius: CGFloat = 14
    @Published public var beautyGradientIndex: Int = 0

    // Background removal
    @Published public var originalImage: NSImage? {
        didSet {
            cachedBitmapRep = nil
            if let cg = originalImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                cachedCGImage = cg
            } else {
                cachedCGImage = nil
            }
        }
    }
    public private(set) var cachedCGImage: CGImage?
    public private(set) var cachedBitmapRep: NSBitmapImageRep?

    public func ensureBitmapRep() -> NSBitmapImageRep? {
        if let cachedBitmapRep {
            return cachedBitmapRep
        }
        guard let cachedCGImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cachedCGImage)
        cachedBitmapRep = rep
        return rep
    }
    @Published public var cutoutImage: NSImage?
    @Published public var removeBgSplitRatio: CGFloat = 0.52

    // OCR & Screenshot Translate
    @Published public var ocrBlocks: [OCRBoundingTextBlock] = []
    @Published public var ocrRecognizedText: String = ""
    @Published public var isOCRLoading: Bool = false
    @Published public var screenshotTranslateOverlayMode: Bool = true
    @Published public var translatedCompositedImage: NSImage? = nil

    // Drag Shelf & Clothesline
    @Published public var shelfItems: [ShelfItemDTO] = []
    @Published public var clotheslineVisible: Bool = true

    // Screen / GIF Recorder
    @Published public var recordingRect: CGRect = CGRect(x: 160, y: 120, width: 1280, height: 900)
    @Published public var selectionDisplayID: CGDirectDisplayID = CGMainDisplayID()
    @Published public var recordingSize: CGSize = CGSize(width: 1280, height: 900)
    @Published public var recordingFormat: RecordingOutputFormat = .mp4
    @Published public var selectedCamera: String = "No Camera"
    @Published public var selectedMic: String = "No Microphone"
    @Published public var recordSystemAudio: Bool = true
    @Published public var recordMicrophone: Bool = false
    @Published public var showKeystrokeHUD: Bool = false
    @Published public var clickRingStyle: ClickRingStyle = .blueRing
    @Published public var isRecording: Bool = false
    @Published public var isRecordingPaused: Bool = false
    @Published public var recordingElapsedSeconds: Int = 0
    @Published public var lastRecordingCompletion: RecordingCompletionDTO? = nil

    public var service: CaptureServicing?
    public var onTranslateText: ((String) -> Void)?
    public var onPinText: ((String, NSImage?) -> Void)?
    public var onCopyColor: ((String) -> Void)?
    public var onDoubleClickSelection: (() -> Void)?
    public var onStartRecordingSelection: ((CGRect) -> Void)?
    public var onPauseResumeRecording: (() -> Void)?
    public var onStopRecording: (() -> Void)?
    public var onClearShelf: (() -> Void)?
    public var onRemoveShelfItem: ((String) -> Void)?
    public var onCopyShelfItem: ((ShelfItemDTO) -> Void)?
    public var onDropShelfURLs: (([URL]) -> Void)?
    public var onCloseShelf: (() -> Void)?
    public var onRevealRecordingInFinder: ((URL) -> Void)?
    public var onCopyRecordingFile: ((URL) -> Void)?
    public var onSaveRecordingAs: ((URL) -> Void)?
    public var onOpenRecordingFile: ((URL) -> Void)?
    public var onDismissRecordingCompletion: (() -> Void)?

    public init(service: CaptureServicing? = nil) {
        self.service = service
    }

    public func pushAnnotation(_ shape: AnnotationShapeDTO) {
        undoStack.append(annotations)
        annotations.append(shape)
    }

    public func undo() {
        guard let prev = undoStack.popLast() else { return }
        annotations = prev
    }

    @discardableResult
    public func restoreLastSelection() -> Bool {
        guard let prev = lastCommittedSelectionRect, prev.width >= 4, prev.height >= 4 else {
            return false
        }
        selectionRect = prev
        capturePhase = .ready
        return true
    }

    @discardableResult
    public func eraseAnnotations(near localPoint: CGPoint, radius: CGFloat = 14) -> Bool {
        let hitIDs = Set(annotations.compactMap { shape -> String? in
            Self.annotation(shape, hits: localPoint, radius: radius) ? shape.id : nil
        })
        guard !hitIDs.isEmpty else { return false }
        undoStack.append(annotations)
        annotations.removeAll { hitIDs.contains($0.id) }
        return true
    }

    public func samplePixelRGB(at canvasPoint: CGPoint, canvasSize: CGSize) -> (r: Int, g: Int, b: Int)? {
        guard let cg = cachedCGImage,
              cg.width > 0, cg.height > 0,
              canvasSize.width > 0, canvasSize.height > 0 else {
            return nil
        }
        let imgW = CGFloat(cg.width)
        let imgH = CGFloat(cg.height)
        let displayScale = max(canvasSize.width / imgW, canvasSize.height / imgH)
        let offsetX = (imgW * displayScale - canvasSize.width) / 2.0
        let offsetY = (imgH * displayScale - canvasSize.height) / 2.0

        let px = max(0, min(cg.width - 1, Int(((canvasPoint.x + offsetX) / displayScale).rounded(.down))))
        let py = max(0, min(cg.height - 1, Int(((canvasPoint.y + offsetY) / displayScale).rounded(.down))))
        guard let pixelImage = cg.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)) else {
            return nil
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.draw(pixelImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        let a = pixel[3]
        if a == 0 {
            return (0, 0, 0)
        }
        if a < 255 {
            let af = Double(a) / 255.0
            let r = min(255, max(0, Int((Double(pixel[0]) / af).rounded())))
            let g = min(255, max(0, Int((Double(pixel[1]) / af).rounded())))
            let b = min(255, max(0, Int((Double(pixel[2]) / af).rounded())))
            return (r, g, b)
        }
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    public func formattedColorReadout(at canvasPoint: CGPoint, canvasSize: CGSize) -> (label: String, copyValue: String, hex: String) {
        let rgb = samplePixelRGB(at: canvasPoint, canvasSize: canvasSize) ?? (r: 6, g: 182, b: 212)
        let hex = String(format: "#%02X%02X%02X", rgb.r, rgb.g, rgb.b)
        switch colorFormatIndex % 3 {
        case 1:
            return ("RGB: \(rgb.r), \(rgb.g), \(rgb.b)", "rgb(\(rgb.r), \(rgb.g), \(rgb.b))", hex)
        case 2:
            let hsl = Self.hslComponents(r: rgb.r, g: rgb.g, b: rgb.b)
            return ("HSL: \(hsl.h)° \(hsl.s)% \(hsl.l)%", "hsl(\(hsl.h), \(hsl.s)%, \(hsl.l)%)", hex)
        default:
            return ("HEX: \(hex)", hex, hex)
        }
    }

    private static func hslComponents(r: Int, g: Int, b: Int) -> (h: Int, s: Int, l: Int) {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxC = max(rf, gf, bf)
        let minC = min(rf, gf, bf)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        var h = 0.0
        var s = 0.0
        if delta > 0.00001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == rf {
                h = 60.0 * (((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == gf {
                h = 60.0 * (((bf - rf) / delta) + 2.0)
            } else {
                h = 60.0 * (((rf - gf) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        return (Int(h.rounded()) % 360, Int((s * 100.0).rounded()), Int((l * 100.0).rounded()))
    }

    private static func annotation(_ shape: AnnotationShapeDTO, hits point: CGPoint, radius: CGFloat) -> Bool {
        let tolerance = radius + shape.lineWidth / 2.0
        switch shape.tool {
        case .line, .arrow:
            return distance(from: point, toSegmentFrom: shape.startPoint, to: shape.endPoint) <= tolerance
        case .freehand:
            if shape.points.count >= 2 {
                for i in 0..<(shape.points.count - 1) {
                    if distance(from: point, toSegmentFrom: shape.points[i], to: shape.points[i + 1]) <= tolerance {
                        return true
                    }
                }
                return false
            } else if let first = shape.points.first {
                return hypot(point.x - first.x, point.y - first.y) <= tolerance
            }
            return shape.rect.standardized.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .counter:
            return hypot(point.x - shape.startPoint.x, point.y - shape.startPoint.y) <= (14 + radius)
        case .text, .callout:
            let origin = (shape.rect.origin == .zero && shape.startPoint != .zero) ? shape.startPoint : shape.rect.origin
            let w = max(90, shape.rect.width, CGFloat(max(4, shape.text.count)) * 10)
            let h = max(28, shape.rect.height)
            return CGRect(origin: origin, size: CGSize(width: w, height: h)).insetBy(dx: -radius, dy: -radius).contains(point)
        default:
            return shape.rect.standardized.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    private static func distance(from p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 0.0001 else {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
}
