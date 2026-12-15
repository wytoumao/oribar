import AppKit
import Foundation
import OribarCore

/// Template types for Quick New Document creation in Finder / File Navigation.
public enum BlankDocumentKind: String, Codable, Hashable, Sendable, CaseIterable {
    case plainText = "txt"
    case markdown = "md"
    case wordDocx = "docx"
    case excelXlsx = "xlsx"
    case powerPointPptx = "pptx"
    case pages = "pages"

    public var displayName: String {
        switch self {
        case .plainText: return "New Text File (.txt)"
        case .markdown: return "New Markdown File (.md)"
        case .wordDocx: return "New Word Document (.docx)"
        case .excelXlsx: return "New Excel Spreadsheet (.xlsx)"
        case .powerPointPptx: return "New PowerPoint (.pptx)"
        case .pages: return "New Pages Document (.pages)"
        }
    }
}

/// Supported Quick-New-Document descriptor for the supported Oribar integrations.
public struct QuickNewDocAppSpec: Hashable, Sendable {
    public let displayName: String
    public let aliases: [String]
    public let bundleIdentifiers: [String]
    public let urlSchemeCreate: String?
    public let fileExtensionHint: String?

    public init(
        displayName: String,
        aliases: [String] = [],
        bundleIdentifiers: [String],
        urlSchemeCreate: String? = nil,
        fileExtensionHint: String? = nil
    ) {
        self.displayName = displayName
        self.aliases = aliases
        self.bundleIdentifiers = bundleIdentifiers
        self.urlSchemeCreate = urlSchemeCreate
        self.fileExtensionHint = fileExtensionHint
    }
}

/// Manages one-click Quick-New-Document actions for 31+ apps + blank files in directories.
public enum QuickNewDocumentService {
    public static let supportedApps: [QuickNewDocAppSpec] = [
        QuickNewDocAppSpec(displayName: "Microsoft Word", aliases: ["Word"], bundleIdentifiers: ["com.microsoft.Word"], fileExtensionHint: "docx"),
        QuickNewDocAppSpec(displayName: "Microsoft PowerPoint", aliases: ["PowerPoint"], bundleIdentifiers: ["com.microsoft.Powerpoint"], fileExtensionHint: "pptx"),
        QuickNewDocAppSpec(displayName: "Microsoft Excel", aliases: ["Excel"], bundleIdentifiers: ["com.microsoft.Excel"], fileExtensionHint: "xlsx"),
        QuickNewDocAppSpec(displayName: "Pages", aliases: ["Pages文稿"], bundleIdentifiers: ["com.apple.iWork.Pages"], fileExtensionHint: "pages"),
        QuickNewDocAppSpec(displayName: "Keynote", aliases: ["Keynote讲演"], bundleIdentifiers: ["com.apple.iWork.Keynote"], fileExtensionHint: "key"),
        QuickNewDocAppSpec(displayName: "Numbers", aliases: ["Numbers表格"], bundleIdentifiers: ["com.apple.iWork.Numbers"], fileExtensionHint: "numbers"),
        QuickNewDocAppSpec(displayName: "TextEdit", aliases: ["文本编辑"], bundleIdentifiers: ["com.apple.TextEdit"], fileExtensionHint: "rtf"),
        QuickNewDocAppSpec(displayName: "Obsidian", aliases: [], bundleIdentifiers: ["md.obsidian"], urlSchemeCreate: "obsidian://new"),
        QuickNewDocAppSpec(displayName: "Notion", aliases: [], bundleIdentifiers: ["notion.id"], urlSchemeCreate: "notion://new"),
        QuickNewDocAppSpec(displayName: "Craft", aliases: [], bundleIdentifiers: ["com.lukilabs.lukiapp", "com.lukilabs.lukiapp-setapp"], urlSchemeCreate: "craftdocs://createdocument?spaceId=&title=&content="),
        QuickNewDocAppSpec(displayName: "Bear", aliases: ["熊掌记"], bundleIdentifiers: ["net.shinyfrog.bear"], urlSchemeCreate: "bear://x-callback-url/create"),
        QuickNewDocAppSpec(displayName: "MindNode", aliases: ["Mindnode"], bundleIdentifiers: ["com.ideasoncanvas.mindnode.macos", "com.mindnode.MindNode"]),
        QuickNewDocAppSpec(displayName: "XMind", aliases: ["Xmind"], bundleIdentifiers: ["net.xmind.vana.app", "org.xmind.cathy.app"]),
        QuickNewDocAppSpec(displayName: "SimpleMind", aliases: [], bundleIdentifiers: ["com.modelmakertools.simplemind.mac"]),
        QuickNewDocAppSpec(displayName: "iThoughtsX", aliases: [], bundleIdentifiers: ["com.toketaware.ithoughtsx"]),
        QuickNewDocAppSpec(displayName: "Ulysses", aliases: [], bundleIdentifiers: ["com.ulyssesapp.mac"], urlSchemeCreate: "ulysses://x-callback-url/new-sheet"),
        QuickNewDocAppSpec(displayName: "MWeb", aliases: ["MWeb Pro"], bundleIdentifiers: ["com.coderforart.MWeb", "com.coderforart.MWeb3"]),
        QuickNewDocAppSpec(displayName: "Evernote", aliases: [], bundleIdentifiers: ["com.evernote.Evernote"]),
        QuickNewDocAppSpec(displayName: "Yinxiang", aliases: ["印象笔记"], bundleIdentifiers: ["com.yinxiang.Mac"]),
        QuickNewDocAppSpec(displayName: "Voice Memos", aliases: ["语音备忘录"], bundleIdentifiers: ["com.apple.VoiceMemos"]),
        QuickNewDocAppSpec(displayName: "Diarly", aliases: [], bundleIdentifiers: ["com.pureformstudio.diary"]),
        QuickNewDocAppSpec(displayName: "Day One", aliases: ["Day one"], bundleIdentifiers: ["com.bloombuilt.dayone-mac"], urlSchemeCreate: "dayone://post"),
        QuickNewDocAppSpec(displayName: "TaskPaper", aliases: ["Taskpaper"], bundleIdentifiers: ["com.hogbaysoftware.TaskPaper3"]),
        QuickNewDocAppSpec(displayName: "Noted", aliases: [], bundleIdentifiers: ["com.digitalworkroom.Noted"]),
        QuickNewDocAppSpec(displayName: "Simplenote", aliases: ["SimpleNote"], bundleIdentifiers: ["com.automattic.SimplenoteMac"]),
        QuickNewDocAppSpec(displayName: "FSNotes", aliases: ["FSNote"], bundleIdentifiers: ["co.fluder.FSNotes"]),
        QuickNewDocAppSpec(displayName: "Mubu", aliases: ["幕布"], bundleIdentifiers: ["com.mubu.desktop"]),
        QuickNewDocAppSpec(displayName: "OneNote", aliases: ["Microsoft OneNote"], bundleIdentifiers: ["com.microsoft.onenote.mac"]),
        QuickNewDocAppSpec(displayName: "Effie", aliases: [], bundleIdentifiers: ["co.effie.mac"]),
        QuickNewDocAppSpec(displayName: "Paw", aliases: ["RapidAPI"], bundleIdentifiers: ["com.luckymarmot.Paw"]),
        QuickNewDocAppSpec(displayName: "Script Editor", aliases: ["脚本编辑器"], bundleIdentifiers: ["com.apple.ScriptEditor2"]),
        QuickNewDocAppSpec(displayName: "Sketch", aliases: [], bundleIdentifiers: ["com.bohemiancoding.sketch3"]),
        QuickNewDocAppSpec(displayName: "Typora", aliases: [], bundleIdentifiers: ["abnerworks.Typora"], fileExtensionHint: "md")
    ]

    public static func matchingSpec(appName: String, bundleID: String?) -> QuickNewDocAppSpec? {
        let lowerName = appName.lowercased()
        let lowerBID = bundleID?.lowercased()
        return supportedApps.first { spec in
            if let lowerBID, spec.bundleIdentifiers.contains(where: { $0.lowercased() == lowerBID }) {
                return true
            }
            if spec.displayName.lowercased() == lowerName {
                return true
            }
            return spec.aliases.contains(where: { $0.lowercased() == lowerName })
        }
    }

    public static func supportsNewDocument(appName: String, bundleID: String?) -> Bool {
        matchingSpec(appName: appName, bundleID: bundleID) != nil
    }

    /// Triggers Quick New Document for a supported app, falling back to URL scheme or AppleScript `Cmd+N`.
    @discardableResult
    public static func createNewDocument(
        forAppName appName: String,
        bundleID: String?,
        appPath: String? = nil
    ) -> Bool {
        guard let spec = matchingSpec(appName: appName, bundleID: bundleID) else {
            return false
        }
        if let schemeStr = spec.urlSchemeCreate, let url = URL(string: schemeStr) {
            if NSWorkspace.shared.open(url) {
                return true
            }
        }
        if let appPath {
            _ = FileActionExecutor.openFile(at: appPath)
        } else if let bid = spec.bundleIdentifiers.first,
                  let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        }
        let targetName = Self.escapeAppleScriptString(appName)
        let activateScript = """
        tell application "\(targetName)"
            activate
        end tell
        """
        if let activateAS = NSAppleScript(source: activateScript) {
            var err: NSDictionary?
            activateAS.executeAndReturnError(&err)
            if err != nil {
                return false
            }
        }

        // Wait up to 1.0s for the target app to become active before sending Cmd+N.
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            if let front = NSWorkspace.shared.frontmostApplication {
                if let bid = spec.bundleIdentifiers.first, front.bundleIdentifier == bid {
                    break
                }
                if front.localizedName == appName {
                    break
                }
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        let keystrokeScript = """
        tell application "System Events"
            keystroke "n" using command down
        end tell
        """
        guard let appleScript = NSAppleScript(source: keystrokeScript) else {
            return false
        }
        var err: NSDictionary?
        appleScript.executeAndReturnError(&err)
        return err == nil
    }

    public static func escapeAppleScriptString(_ input: String) -> String {
        FileNavigationProvider.escapeAppleScriptString(input)
    }

    /// Creates an untitled blank file inside `directoryPath`, handling unique filename suffixes.
    @discardableResult
    public static func createBlankDocument(
        inDirectory directoryPath: String,
        kind: BlankDocumentKind,
        baseName: String = "Untitled"
    ) -> URL? {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }

        let fileName = "\(baseName).\(kind.rawValue)"
        let targetURL = FinderCutMoveHelper.uniqueDestinationURL(forFileName: fileName, in: dirURL)
        let initialData: Data
        switch kind {
        case .plainText:
            initialData = Data()
        case .markdown:
            initialData = Data("# \(baseName)\n\n".utf8)
        case .wordDocx, .excelXlsx, .powerPointPptx, .pages:
            initialData = Data()
        }

        do {
            try initialData.write(to: targetURL, options: .atomic)
            return targetURL
        } catch {
            return nil
        }
    }
}

/// File Navigation Mode (`/` and `~` and pasted paths) with horizontal folder drill-down
/// (`enterFolder` via `⇥`/`→`, parent via `←`/`Shift+Tab`) and `.` hidden dotfile filtering.
public final class FileNavigationProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.filenav"
    public let displayName = "File Navigation"
    public let supportedCategories: [SearchCategory] = [.folder, .file]
    public let supportsExtensionMode = true

    public typealias DirectoryEnumerator = @Sendable (
        URL,
        [URLResourceKey],
        FileManager.DirectoryEnumerationOptions
    ) throws -> [URL]

    private let homeDirectory: String
    private let settingsStore: SettingsStore
    private let directoryListTimeoutSeconds: TimeInterval
    private let customDirectoryEnumerator: DirectoryEnumerator?
    private static let directoryListQueue = DispatchQueue(
        label: "io.oribar.filenav.listdir",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public struct NavigationResolution: Hashable, Sendable {
        public let directoryPath: String
        public let filterTerm: String
        public let includeHidden: Bool
        public let exactFileMatch: String?
    }

    private enum DirectoryListOutcome {
        case entries([URL])
        case timedOut
        case failed
    }

    private struct RankedCandidate {
        let name: String
        let ext: String
        let logicalChildPath: String
        let isDir: Bool
        let isImage: Bool
        let score: Double
        let matchRanges: [MatchRange]
    }

    public init(
        homeDirectory: String = NSHomeDirectory(),
        settingsStore: SettingsStore = .shared,
        directoryListTimeoutSeconds: TimeInterval = 1.5,
        directoryEnumerator: DirectoryEnumerator? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.settingsStore = settingsStore
        self.directoryListTimeoutSeconds = directoryListTimeoutSeconds
        self.customDirectoryEnumerator = directoryEnumerator
    }

    public func resolveNavigationTarget(for rawText: String) -> NavigationResolution? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let expandedInput: String
        if let fileURL = URL(string: trimmed), fileURL.isFileURL {
            expandedInput = fileURL.path
        } else if trimmed == "~" {
            expandedInput = homeDirectory
        } else if trimmed.hasPrefix("~/") {
            expandedInput = (homeDirectory as NSString).appendingPathComponent(String(trimmed.dropFirst(2)))
        } else if trimmed.hasPrefix("/") {
            expandedInput = trimmed
        } else {
            return nil
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false

        // Exact directory match (e.g. `/` or `~` or `~/Documents` or `/tmp/dir/`)
        if trimmed.hasSuffix("/") || trimmed == "~" {
            let dirPath = normalizeDirectoryPath(expandedInput)
            if fm.fileExists(atPath: dirPath, isDirectory: &isDir), isDir.boolValue {
                return NavigationResolution(
                    directoryPath: dirPath,
                    filterTerm: "",
                    includeHidden: false,
                    exactFileMatch: nil
                )
            }
        }

        if fm.fileExists(atPath: expandedInput, isDirectory: &isDir) {
            if isDir.boolValue {
                return NavigationResolution(
                    directoryPath: normalizeDirectoryPath(expandedInput),
                    filterTerm: "",
                    includeHidden: false,
                    exactFileMatch: nil
                )
            } else {
                // Pasted exact file path -> show file directly with parent context
                let url = URL(fileURLWithPath: expandedInput)
                return NavigationResolution(
                    directoryPath: url.deletingLastPathComponent().path,
                    filterTerm: url.lastPathComponent,
                    includeHidden: url.lastPathComponent.hasPrefix("."),
                    exactFileMatch: expandedInput
                )
            }
        }

        // Split `/parent/partialName` into directory + filter term
        let nsPath = expandedInput as NSString
        let parent = normalizeDirectoryPath(nsPath.deletingLastPathComponent)
        let trailing = nsPath.lastPathComponent
        if fm.fileExists(atPath: parent, isDirectory: &isDir), isDir.boolValue {
            return NavigationResolution(
                directoryPath: parent,
                filterTerm: trailing,
                includeHidden: trailing.hasPrefix("."),
                exactFileMatch: nil
            )
        }

        return nil
    }

    /// Computes the parent navigation query string when pressing `←` / `Shift+Tab` in File Navigation.
    public func parentNavigationQuery(for currentPath: String) -> String {
        let normalized = normalizeDirectoryPath(currentPath)
        if normalized == "/" { return "/" }
        let parent = (normalized as NSString).deletingLastPathComponent
        if parent == "/" || parent.isEmpty { return "/" }
        return parent.hasSuffix("/") ? parent : (parent + "/")
    }

    public func childNavigationQuery(for folderPath: String) -> String {
        let normalized = normalizeDirectoryPath(folderPath)
        return normalized == "/" ? "/" : (normalized + "/")
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        guard let resolution = resolveNavigationTarget(for: query.rawText) else {
            return []
        }
        return listDirectory(
            directoryPath: resolution.directoryPath,
            filterTerm: resolution.filterTerm,
            includeHidden: resolution.includeHidden,
            exactFileMatch: resolution.exactFileMatch,
            maxResults: context.maxResults
        )
    }

    public func listDirectory(
        directoryPath: String,
        filterTerm: String = "",
        includeHidden: Bool = false,
        exactFileMatch: String? = nil,
        maxResults: Int = 120
    ) -> [SearchItem] {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isHiddenKey,
            .fileSizeKey, .contentModificationDateKey
        ]
        var options: FileManager.DirectoryEnumerationOptions = []
        if !includeHidden && !filterTerm.hasPrefix(".") {
            options.insert(.skipsHiddenFiles)
        }

        let children: [URL]
        switch listDirectoryContentsWithTimeout(
            at: dirURL,
            includingPropertiesForKeys: keys,
            options: options
        ) {
        case .entries(let urls):
            children = urls
        case .timedOut:
            return [
                SearchItem(
                    id: "nav:timeout:\(directoryPath)",
                    title: "Directory too large or still loading…",
                    subtitle: "Listing \(PathCopyFormat.tilde.format(path: directoryPath)) timed out — type a filter or open in Finder",
                    category: .folder,
                    iconName: "clock.arrow.circlepath",
                    iconPath: directoryPath,
                    filePath: directoryPath,
                    supportsSecondaryMode: false,
                    score: 100.0,
                    actions: DockActionFactory.fileActions(isDirectory: true, isImage: false, canNewDocumentInFolder: false),
                    preview: .folderTree(path: directoryPath, nodes: []),
                    metadata: [
                        "navigationDirectory": directoryPath,
                        "isDirectory": "true",
                        "navigationStatus": "timeout"
                    ]
                )
            ]
        case .failed:
            return []
        }

        let spec = ParsedQuerySpec(query: SearchQuery(rawText: filterTerm))
        var candidates: [RankedCandidate] = []
        candidates.reserveCapacity(min(children.count, maxResults * 2))

        for childURL in children {
            let vals = try? childURL.resourceValues(forKeys: Set(keys))
            let isPackage = vals?.isPackage ?? false
            let isDir = (vals?.isDirectory ?? false) && !isPackage
            let name = childURL.lastPathComponent
            let logicalChildPath = directoryPath == "/"
                ? "/\(name)"
                : (directoryPath as NSString).appendingPathComponent(name)

            if !includeHidden && !filterTerm.hasPrefix(".") && name.hasPrefix(".") {
                continue
            }

            let score: Double
            let matchRanges: [MatchRange]

            if let exact = exactFileMatch, (childURL.path == exact || logicalChildPath == exact) {
                score = 1500.0
                matchRanges = []
            } else if spec.isEmpty {
                score = isDir ? 700.0 : 500.0
                matchRanges = []
            } else if let eval = SearchQueryMatcher.evaluate(
                spec: spec,
                title: name,
                subtitle: directoryPath,
                fileExtension: isDir ? "" : childURL.pathExtension.lowercased(),
                fuzzyEnabled: true
            ) {
                score = eval.score + (isDir ? 30.0 : 0.0)
                matchRanges = eval.matchRanges
            } else {
                continue
            }

            let ext = childURL.pathExtension.lowercased()
            candidates.append(RankedCandidate(
                name: name,
                ext: ext,
                logicalChildPath: logicalChildPath,
                isDir: isDir,
                isImage: PreviewContentBuilder.imageExtensions.contains(ext),
                score: score,
                matchRanges: matchRanges
            ))
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        // Only construct expensive file/bundle previews for the visible top `maxResults` rows.
        return candidates.prefix(maxResults).map { entry in
            let preview: PreviewContent
            if entry.isDir {
                if entry.ext == "app" || entry.ext == "prefpane" {
                    preview = .metadata(
                        title: entry.name,
                        subtitle: entry.ext.uppercased(),
                        iconPath: entry.logicalChildPath,
                        rows: [
                            MetadataRow(label: "Path", value: PathCopyFormat.tilde.format(path: entry.logicalChildPath))
                        ]
                    )
                } else {
                    // Defer folder tree enumeration until selection so blocked/TCC subdirectories never stall directory listing.
                    preview = .folderTree(path: entry.logicalChildPath, nodes: [])
                }
            } else {
                preview = PreviewContentBuilder.buildPreview(forPath: entry.logicalChildPath, maxFolderDepth: 0, maxFolderNodes: 0)
            }
            let actions = DockActionFactory.fileActions(
                isDirectory: entry.isDir,
                isImage: entry.isImage,
                canNewDocumentInFolder: entry.isDir
            )
            return SearchItem(
                id: "nav:\(entry.logicalChildPath)",
                title: entry.name,
                subtitle: PathCopyFormat.tilde.format(path: directoryPath),
                category: entry.isDir ? .folder : .file,
                iconName: entry.isDir ? "folder.fill" : "doc.fill",
                iconPath: entry.logicalChildPath,
                filePath: entry.logicalChildPath,
                keywords: entry.ext.isEmpty ? [] : [entry.ext],
                supportsSecondaryMode: entry.isDir,
                score: entry.score,
                matchRanges: entry.matchRanges,
                actions: actions,
                preview: preview,
                metadata: [
                    "navigationDirectory": directoryPath,
                    "isDirectory": entry.isDir ? "true" : "false"
                ]
            )
        }
    }

    private func listDirectoryContentsWithTimeout(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey],
        options: FileManager.DirectoryEnumerationOptions,
        timeoutSeconds: TimeInterval? = nil
    ) -> DirectoryListOutcome {
        let resolvedTimeout = timeoutSeconds ?? directoryListTimeoutSeconds
        let sem = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var output: [URL]?
        let enumerator = customDirectoryEnumerator
        Self.directoryListQueue.async {
            let entries: [URL]?
            if let enumerator {
                entries = try? enumerator(url, keys, options)
            } else {
                entries = try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: keys,
                    options: options
                )
            }
            lock.lock()
            output = entries
            lock.unlock()
            sem.signal()
        }
        if sem.wait(timeout: .now() + resolvedTimeout) == .timedOut {
            return .timedOut
        }
        lock.lock()
        let result = output
        lock.unlock()
        return result.map(DirectoryListOutcome.entries) ?? .failed
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        guard item.category == .folder, let path = item.filePath else { return [] }
        return listDirectory(
            directoryPath: normalizeDirectoryPath(path),
            filterTerm: subQuery,
            includeHidden: subQuery.hasPrefix("."),
            maxResults: context.maxResults
        )
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        guard let path = item.filePath else {
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
        switch action.kind {
        case .enterFolder:
            let nextQuery = childNavigationQuery(for: path)
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                enteredExtensionMode: .fileNavigation(path: nextQuery),
                updatedQuery: nextQuery
            )
        case .open:
            if item.category == .folder {
                let nextQuery = childNavigationQuery(for: path)
                return ActionExecutionResult(
                    shouldDismissLauncher: false,
                    enteredExtensionMode: .fileNavigation(path: nextQuery),
                    updatedQuery: nextQuery
                )
            }
            _ = FileActionExecutor.openFile(at: path)
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .showInFinder:
            FileActionExecutor.revealInFinder(path: path)
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .copyPath:
            FileActionExecutor.copyToPasteboard(path)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied path")
        case .custom(let customID) where customID.hasPrefix("copyPath:"):
            let fmtRaw = String(customID.dropFirst("copyPath:".count))
            let fmt = PathCopyFormat(rawValue: fmtRaw) ?? .posix
            let formatted = fmt.format(path: path)
            FileActionExecutor.copyToPasteboard(formatted)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied path: \(formatted)")
        case .cdToHere:
            _ = FileActionExecutor.openInTerminal(directoryPath: path, terminal: settingsStore.snapshot.preferredTerminal)
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .moveToTrash:
            _ = try FileActionExecutor.trashItem(at: path)
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Moved to Trash")
        case .newDocument:
            let targetDir = item.category == .folder ? path : URL(fileURLWithPath: path).deletingLastPathComponent().path
            if let created = QuickNewDocumentService.createBlankDocument(inDirectory: targetDir, kind: .plainText) {
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "Created \(created.lastPathComponent)")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)
        case .copy:
            FileActionExecutor.copyFileToPasteboard(at: URL(fileURLWithPath: path))
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .getInfo:
            FileActionExecutor.showGetInfo(for: path)
            return ActionExecutionResult(shouldDismissLauncher: true)
        case .airDrop:
            let ok = FileActionExecutor.shareViaAirDrop(path: path)
            return ActionExecutionResult(shouldDismissLauncher: ok)
        case .openWith:
            _ = FileActionExecutor.openFile(at: path)
            return ActionExecutionResult(shouldDismissLauncher: true)
        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    public static func escapeAppleScriptString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func normalizeDirectoryPath(_ raw: String) -> String {
        if raw == "/" { return "/" }
        return raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }
}
