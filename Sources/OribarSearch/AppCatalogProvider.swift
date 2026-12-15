import AppKit
import ApplicationServices
import Foundation
import OribarCore

/// Represents a discovered macOS application or `.prefPane` bundle.
public struct IndexedAppEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let chineseName: String?
    public let localizedNames: [String]
    public let bundleIdentifier: String?
    public let version: String?
    public let category: String?
    public let path: String
    public let isPreferencePane: Bool
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let pinyinFull: String
    public let pinyinInitials: String

    public init(
        id: String? = nil,
        name: String,
        chineseName: String? = nil,
        localizedNames: [String] = [],
        bundleIdentifier: String?,
        version: String? = nil,
        category: String? = nil,
        path: String,
        isPreferencePane: Bool = false,
        createdAt: Date? = nil,
        modifiedAt: Date? = nil
    ) {
        self.id = id ?? "app:\(bundleIdentifier ?? path)"
        self.name = name
        self.chineseName = chineseName
        self.localizedNames = localizedNames
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.category = category
        self.path = path
        self.isPreferencePane = isPreferencePane
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.pinyinFull = PinyinEngine.shared.fullPinyin(of: name)
        self.pinyinInitials = PinyinEngine.shared.initials(of: name)
    }
}

/// Curated macOS System Settings pane entry opened via `x-apple.systempreferences:...`.
public struct SystemSettingPaneEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let chineseTitle: String
    public let urlString: String
    public let keywords: [String]
    public let iconName: String

    public init(
        id: String,
        title: String,
        chineseTitle: String,
        urlString: String,
        keywords: [String],
        iconName: String = "gearshape"
    ) {
        self.id = id
        self.title = title
        self.chineseTitle = chineseTitle
        self.urlString = urlString
        self.keywords = keywords
        self.iconName = iconName
    }
}

/// Scans installed applications, Parallels Windows apps, and macOS System Settings panes.
public final class AppCatalogProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.apps"
    public let displayName = "Applications & System Settings"
    public let supportedCategories: [SearchCategory] = [.app, .systemSetting]

    public static let extendedDefaultAppPaths: [String] = {
        var paths = SettingsSnapshot.defaultAppSearchPaths
        let extras = [
            "/System/Applications/Utilities",
            "~/Applications (Parallels)"
        ]
        for extra in extras where !paths.contains(extra) {
            paths.append(extra)
        }
        return paths
    }()

    public static let systemSettingsCatalog: [SystemSettingPaneEntry] = [
        SystemSettingPaneEntry(id: "settings.wifi", title: "Wi-Fi Settings", chineseTitle: "无线局域网 Wi-Fi", urlString: "x-apple.systempreferences:com.apple.Wifi-Settings.extension", keywords: ["wifi", "wireless", "network", "无线", "网络"], iconName: "wifi"),
        SystemSettingPaneEntry(id: "settings.bluetooth", title: "Bluetooth Settings", chineseTitle: "蓝牙", urlString: "x-apple.systempreferences:com.apple.BluetoothSettings", keywords: ["bluetooth", "lanya", "蓝牙"], iconName: "wave.3.right.circle"),
        SystemSettingPaneEntry(id: "settings.network", title: "Network Settings", chineseTitle: "网络", urlString: "x-apple.systempreferences:com.apple.Network-Settings.extension", keywords: ["network", "vpn", "proxy", "wangluo", "网络", "代理"], iconName: "network"),
        SystemSettingPaneEntry(id: "settings.sound", title: "Sound Settings", chineseTitle: "声音", urlString: "x-apple.systempreferences:com.apple.Sound-Settings.extension", keywords: ["sound", "audio", "volume", "shengyin", "声音", "音量"], iconName: "speaker.wave.2"),
        SystemSettingPaneEntry(id: "settings.notifications", title: "Notifications Settings", chineseTitle: "通知", urlString: "x-apple.systempreferences:com.apple.Notifications-Settings.extension", keywords: ["notifications", "alerts", "tongzhi", "通知"], iconName: "bell.badge"),
        SystemSettingPaneEntry(id: "settings.general", title: "General Settings", chineseTitle: "通用", urlString: "x-apple.systempreferences:com.apple.General-Settings.extension", keywords: ["general", "about", "storage", "tongyong", "通用", "关于本机"], iconName: "gear"),
        SystemSettingPaneEntry(id: "settings.softwareupdate", title: "Software Update", chineseTitle: "软件更新", urlString: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension", keywords: ["update", "upgrade", "macos", "ruanjiangengxin", "软件更新"], iconName: "arrow.triangle.2.circlepath"),
        SystemSettingPaneEntry(id: "settings.appearance", title: "Appearance Settings", chineseTitle: "外观", urlString: "x-apple.systempreferences:com.apple.Appearance-Settings.extension", keywords: ["appearance", "dark mode", "accent", "waiguan", "外观", "深色模式"], iconName: "circle.lefthalf.filled"),
        SystemSettingPaneEntry(id: "settings.accessibility", title: "Accessibility Settings", chineseTitle: "辅助功能", urlString: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension", keywords: ["accessibility", "fuzhugongneng", "辅助功能", "voiceover"], iconName: "accessibility"),
        SystemSettingPaneEntry(id: "settings.privacy", title: "Privacy & Security", chineseTitle: "隐私与安全性", urlString: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension", keywords: ["privacy", "security", "permissions", "yinsi", "anquan", "隐私", "安全性", "辅助功能权限", "录屏权限"], iconName: "hand.raised"),
        SystemSettingPaneEntry(id: "settings.desktop", title: "Desktop & Dock", chineseTitle: "桌面与程序坞", urlString: "x-apple.systempreferences:com.apple.Desktop-Settings.extension", keywords: ["desktop", "dock", "mission control", "zhuomian", "chengxuwu", "桌面", "程序坞"], iconName: "dock.rectangle"),
        SystemSettingPaneEntry(id: "settings.displays", title: "Displays Settings", chineseTitle: "显示器", urlString: "x-apple.systempreferences:com.apple.Displays-Settings.extension", keywords: ["display", "monitor", "resolution", "xianshiqi", "显示器", "分辨率"], iconName: "display"),
        SystemSettingPaneEntry(id: "settings.wallpaper", title: "Wallpaper Settings", chineseTitle: "墙纸", urlString: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension", keywords: ["wallpaper", "background", "qiangzhi", "壁纸", "墙纸"], iconName: "photo"),
        SystemSettingPaneEntry(id: "settings.lockscreen", title: "Lock Screen Settings", chineseTitle: "锁定屏幕", urlString: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension", keywords: ["lock", "screensaver", "suoping", "锁定屏幕"], iconName: "lock"),
        SystemSettingPaneEntry(id: "settings.battery", title: "Battery Settings", chineseTitle: "电池", urlString: "x-apple.systempreferences:com.apple.Battery-Settings.extension", keywords: ["battery", "power", "energy", "dianchi", "电池"], iconName: "battery.100"),
        SystemSettingPaneEntry(id: "settings.keyboard", title: "Keyboard Settings", chineseTitle: "键盘", urlString: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension", keywords: ["keyboard", "shortcuts", "input source", "jianpan", "键盘", "输入法"], iconName: "keyboard"),
        SystemSettingPaneEntry(id: "settings.trackpad", title: "Trackpad Settings", chineseTitle: "触控板", urlString: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension", keywords: ["trackpad", "gestures", "scroll", "chukongban", "触控板"], iconName: "rectangle.and.hand.point.up.left"),
        SystemSettingPaneEntry(id: "settings.mouse", title: "Mouse Settings", chineseTitle: "鼠标", urlString: "x-apple.systempreferences:com.apple.Mouse-Settings.extension", keywords: ["mouse", "shubiao", "鼠标"], iconName: "computermouse"),
        SystemSettingPaneEntry(id: "settings.users", title: "Users & Groups", chineseTitle: "用户与群组", urlString: "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension", keywords: ["users", "groups", "account", "yonghu", "用户"], iconName: "person.2"),
        SystemSettingPaneEntry(id: "settings.spotlight", title: "Siri & Spotlight", chineseTitle: "Siri 与聚焦", urlString: "x-apple.systempreferences:com.apple.Siri-Settings.extension", keywords: ["spotlight", "siri", "search", "jujiao", "聚焦隐私", "聚焦"], iconName: "magnifyingglass"),
        SystemSettingPaneEntry(id: "settings.timemachine", title: "Time Machine", chineseTitle: "时间机器", urlString: "x-apple.systempreferences:com.apple.TimeMachine-Settings.extension", keywords: ["time machine", "backup", "shijianjiqi", "时间机器"], iconName: "clock.arrow.circlepath"),
        SystemSettingPaneEntry(id: "settings.loginitems", title: "Login Items & Extensions", chineseTitle: "登录项与扩展", urlString: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension", keywords: ["login items", "extensions", "startup", "denglixiang", "登录项"], iconName: "puzzlepiece.extension"),
        SystemSettingPaneEntry(id: "settings.touchid", title: "Touch ID & Password", chineseTitle: "触控 ID 与密码", urlString: "x-apple.systempreferences:com.apple.Touch-ID-Settings.extension", keywords: ["touch id", "password", "fingerprint", "mima", "触控 ID", "密码"], iconName: "touchid")
    ]

    private let lock = NSLock()
    private var cachedApps: [IndexedAppEntry] = []
    private var lastScanPaths: [String] = []
    private var lastScanTime: Date?
    private let cacheTTL: TimeInterval
    private let quickNewDocChecker: @Sendable (_ name: String, _ bundleID: String?) -> Bool
    private let quickNewDocRunner: @Sendable (_ item: SearchItem) -> Bool

    public init(
        cacheTTL: TimeInterval = 30.0,
        quickNewDocChecker: @escaping @Sendable (_ name: String, _ bundleID: String?) -> Bool = { name, bundleID in
            QuickNewDocumentService.supportsNewDocument(appName: name, bundleID: bundleID)
        },
        quickNewDocRunner: @escaping @Sendable (_ item: SearchItem) -> Bool = { item in
            QuickNewDocumentService.createNewDocument(forAppName: item.title, bundleID: item.bundleIdentifier, appPath: item.filePath)
        }
    ) {
        self.cacheTTL = cacheTTL
        self.quickNewDocChecker = quickNewDocChecker
        self.quickNewDocRunner = quickNewDocRunner
    }

    /// Scans `paths` synchronously (usually ~10-40ms on macOS) and updates the in-memory app catalog.
    @discardableResult
    public func refreshCatalog(paths: [String] = AppCatalogProvider.extendedDefaultAppPaths) -> [IndexedAppEntry] {
        var expandedRoots: [String] = []
        var seenRoots = Set<String>()
        for raw in paths {
            let expanded = (raw as NSString).expandingTildeInPath
            if !seenRoots.contains(expanded) {
                seenRoots.insert(expanded)
                expandedRoots.append(expanded)
            }
        }
        for extra in ["/System/Applications/Utilities", ("~/Applications (Parallels)" as NSString).expandingTildeInPath] {
            if !seenRoots.contains(extra) && FileManager.default.fileExists(atPath: extra) {
                seenRoots.insert(extra)
                expandedRoots.append(extra)
            }
        }

        var discoveredByPath: [String: IndexedAppEntry] = [:]
        let fm = FileManager.default

        for rootPath in expandedRoots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue else { continue }
            scanAppDirectory(URL(fileURLWithPath: rootPath), depth: 0, maxDepth: 3, into: &discoveredByPath)
        }

        // Ensure Finder is always indexed cleanly
        let finderPath = "/System/Library/CoreServices/Finder.app"
        if discoveredByPath[finderPath] == nil, fm.fileExists(atPath: finderPath),
           let finderEntry = parseBundle(at: URL(fileURLWithPath: finderPath), isPreferencePane: false) {
            discoveredByPath[finderPath] = finderEntry
        }

        let sorted = discoveredByPath.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        lock.lock()
        cachedApps = sorted
        lastScanPaths = paths
        lastScanTime = Date()
        lock.unlock()

        return sorted
    }

    public func currentCatalog(paths: [String] = AppCatalogProvider.extendedDefaultAppPaths) -> [IndexedAppEntry] {
        lock.lock()
        let apps = cachedApps
        let samePaths = (lastScanPaths == paths)
        let fresh = lastScanTime.map { Date().timeIntervalSince($0) < cacheTTL } ?? false
        lock.unlock()

        if !apps.isEmpty && samePaths && fresh {
            return apps
        }
        return refreshCatalog(paths: paths)
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        // Apps don't match path-navigation or folders-only or full-text queries
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }

        let spec = ParsedQuerySpec(query: query)
        let apps = currentCatalog(paths: context.appSearchPaths)
        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let runningByBundle = Dictionary(
            NSWorkspace.shared.runningApplications.compactMap { app -> (String, NSRunningApplication)? in
                guard let id = app.bundleIdentifier else { return nil }
                return (id, app)
            },
            uniquingKeysWith: { first, _ in first }
        )

        var results: [SearchItem] = []

        // 1. Installed Applications & Preference Panes
        for entry in apps {
            var candidates: [(String, SearchQueryMatcher.MatchEvaluation)] = []
            if let eval = SearchQueryMatcher.evaluate(
                spec: spec,
                title: entry.name,
                subtitle: entry.bundleIdentifier ?? "",
                keywords: entry.localizedNames,
                pinyinFull: entry.pinyinFull,
                pinyinInitials: entry.pinyinInitials,
                fuzzyEnabled: context.fuzzyAppSearch
            ) {
                candidates.append((entry.name, eval))
            }

            // Also score localized names directly so Pinyin matches Chinese app names cleanly
            for locName in entry.localizedNames where locName != entry.name {
                if let locEval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: locName,
                    subtitle: entry.name,
                    keywords: [entry.bundleIdentifier ?? ""],
                    fuzzyEnabled: context.fuzzyAppSearch
                ) {
                    candidates.append((locName, locEval))
                }
            }

            guard let best = candidates.max(by: { $0.1.score < $1.1.score }) else { continue }

            let isRunning = entry.bundleIdentifier.map { runningBundleIDs.contains($0) } ?? false
            let isSelf = entry.bundleIdentifier == "io.oribar.app"
            let supportsNewDoc = quickNewDocChecker(entry.name, entry.bundleIdentifier)
            let actions = DockActionFactory.appActions(
                isRunning: isRunning,
                supportsNewDocument: supportsNewDoc,
                isOribarSelf: isSelf
            )

            var rows: [MetadataRow] = [
                MetadataRow(label: "Path", value: PathCopyFormat.tilde.format(path: entry.path)),
                MetadataRow(label: "Version", value: entry.version ?? "—")
            ]
            if let cat = entry.category {
                rows.append(MetadataRow(label: "Category", value: cat))
            }
            if let bid = entry.bundleIdentifier {
                rows.append(MetadataRow(label: "Bundle ID", value: bid))
            }
            if isRunning, let runningApp = entry.bundleIdentifier.flatMap({ runningByBundle[$0] }) {
                rows.append(MetadataRow(label: "Status", value: "Running (PID \(runningApp.processIdentifier))"))
            }
            if let created = entry.createdAt {
                rows.append(MetadataRow(label: "Created", value: Self.shortDateFormatter.string(from: created)))
            }

            var meta: [String: String] = [
                "path": entry.path,
                "isRunning": isRunning ? "true" : "false"
            ]
            if let bid = entry.bundleIdentifier { meta["bundleIdentifier"] = bid }
            if let ver = entry.version { meta["version"] = ver }

            let prefersChineseTitle = context.preferredLanguage.lowercased().hasPrefix("zh")
            let displayTitle = prefersChineseTitle ? (entry.chineseName ?? entry.name) : entry.name
            let displayMatchRanges: [MatchRange] = {
                if best.0 == displayTitle {
                    return best.1.matchRanges
                }
                return candidates.first(where: { $0.0 == displayTitle })?.1.matchRanges ?? []
            }()

            let pathAdjust: Double = {
                if entry.bundleIdentifier == "com.apple.systempreferences" {
                    return 30.0
                }
                if entry.path.hasPrefix("/System/Library/CoreServices/") && entry.bundleIdentifier != "com.apple.finder" {
                    return -180.0
                }
                return 0.0
            }()

            let item = SearchItem(
                id: entry.id,
                title: displayTitle,
                subtitle: PathCopyFormat.tilde.format(path: entry.path),
                category: entry.isPreferencePane ? .systemSetting : .app,
                iconName: entry.isPreferencePane ? "gearshape" : "app.fill",
                iconPath: entry.path,
                filePath: entry.path,
                bundleIdentifier: entry.bundleIdentifier,
                keywords: entry.localizedNames,
                supportsSecondaryMode: isRunning,
                score: best.1.score + (isRunning ? 25.0 : 0.0) + pathAdjust,
                matchRanges: displayMatchRanges,
                actions: actions,
                preview: .metadata(
                    title: displayTitle,
                    subtitle: entry.category ?? entry.bundleIdentifier,
                    iconPath: entry.path,
                    rows: rows
                ),
                metadata: meta
            )
            results.append(item)
        }

        // 2. macOS System Settings Panes
        let prefersChinesePanes = context.preferredLanguage.lowercased().hasPrefix("zh")
        for pane in Self.systemSettingsCatalog {
            let enEval = SearchQueryMatcher.evaluate(
                spec: spec,
                title: pane.title,
                subtitle: pane.chineseTitle,
                keywords: pane.keywords + [pane.chineseTitle],
                fuzzyEnabled: context.fuzzyAppSearch
            )
            let zhEval = SearchQueryMatcher.evaluate(
                spec: spec,
                title: pane.chineseTitle,
                subtitle: pane.title,
                keywords: pane.keywords + [pane.title],
                fuzzyEnabled: context.fuzzyAppSearch
            )
            guard let bestEval = [enEval, zhEval].compactMap({ $0 }).max(by: { $0.score < $1.score }) else {
                continue
            }

            let paneDisplayTitle = prefersChinesePanes ? pane.chineseTitle : pane.title
            let paneDisplaySubtitle = prefersChinesePanes ? "\(pane.title) · 系统设置" : "\(pane.chineseTitle) · System Settings"
            let paneMatchRanges: [MatchRange] = prefersChinesePanes
                ? (zhEval?.matchRanges ?? [])
                : (enEval?.matchRanges ?? [])

            results.append(SearchItem(
                id: pane.id,
                title: paneDisplayTitle,
                subtitle: paneDisplaySubtitle,
                category: .systemSetting,
                iconName: pane.iconName,
                urlString: pane.urlString,
                keywords: pane.keywords + [pane.chineseTitle],
                supportsSecondaryMode: false,
                score: bestEval.score - 40.0,
                matchRanges: paneMatchRanges,
                actions: [
                    ActionItem(id: "openSetting", kind: .open, title: "Open Setting", iconName: "gearshape", commandBadge: "O", isPrimary: true),
                    ActionItem(id: "copySettingURL", kind: .copyLink, title: "Copy Setting URL", iconName: "link", commandBadge: "C")
                ],
                preview: .metadata(
                    title: paneDisplayTitle,
                    subtitle: prefersChinesePanes ? pane.title : pane.chineseTitle,
                    iconPath: "/System/Applications/System Settings.app",
                    rows: [
                        MetadataRow(label: "Pane", value: pane.title),
                        MetadataRow(label: "Chinese", value: pane.chineseTitle),
                        MetadataRow(label: "URL", value: pane.urlString)
                    ]
                ),
                metadata: ["url": pane.urlString]
            ))
        }

        return results.sorted { $0.score > $1.score }
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        switch action.kind {
        case .open:
            if item.category == .systemSetting, let urlStr = item.urlString {
                _ = FileActionExecutor.openURL(urlStr)
                return ActionExecutionResult(shouldDismissLauncher: true)
            }
            if let path = item.filePath {
                _ = FileActionExecutor.openFile(at: path)
            } else if let urlStr = item.urlString {
                _ = FileActionExecutor.openURL(urlStr)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .newDocument:
            let ok = quickNewDocRunner(item)
            return ActionExecutionResult(
                shouldDismissLauncher: ok,
                bannerMessage: ok ? "Created new document in \(item.title)" : "Could not create document in \(item.title)"
            )

        case .quitApp:
            let ok = FileActionExecutor.quitApp(bundleIdentifier: item.bundleIdentifier, force: false)
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                bannerMessage: ok ? "Quit \(item.title)" : "\(item.title) is not running"
            )

        case .restartApp:
            let ok = FileActionExecutor.restartApp(bundleIdentifier: item.bundleIdentifier, appPath: item.filePath)
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                bannerMessage: ok ? "Restarting \(item.title)" : nil
            )

        case .showInFinder:
            if let path = item.filePath {
                FileActionExecutor.revealInFinder(path: path)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .copyPath:
            if let path = item.filePath {
                FileActionExecutor.copyToPasteboard(path)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied path")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        case .copyMore:
            let value = item.bundleIdentifier ?? item.title
            FileActionExecutor.copyToPasteboard(value)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(value)")

        case .copyLink:
            if let url = item.urlString {
                FileActionExecutor.copyToPasteboard(url)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied link")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        case .getInfo:
            if let path = item.filePath {
                FileActionExecutor.showGetInfo(for: path)
            }
            return ActionExecutionResult(shouldDismissLauncher: true)

        default:
            return ActionExecutionResult(shouldDismissLauncher: false)
        }
    }

    // MARK: - Bundle Scanning Helpers

    private func scanAppDirectory(
        _ dirURL: URL,
        depth: Int,
        maxDepth: Int,
        into dict: inout [String: IndexedAppEntry]
    ) {
        guard depth <= maxDepth else { return }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for url in children {
            let ext = url.pathExtension.lowercased()
            if ext == "app" || ext == "prefpane" {
                let isPref = (ext == "prefpane")
                if let entry = parseBundle(at: url, isPreferencePane: isPref) {
                    dict[url.path] = entry
                }
                continue // Do not descend into .app / .prefPane internals
            }

            let vals = try? url.resourceValues(forKeys: Set(keys))
            if (vals?.isDirectory ?? false) && !(vals?.isSymbolicLink ?? false) && depth < maxDepth {
                scanAppDirectory(url, depth: depth + 1, maxDepth: maxDepth, into: &dict)
            }
        }
    }

    public func parseBundle(at url: URL, isPreferencePane: Bool) -> IndexedAppEntry? {
        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")
        var plist: [String: Any] = [:]
        if let data = try? Data(contentsOf: infoPlistURL),
           let parsed = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            plist = parsed
        }

        let fallbackName = url.deletingPathExtension().lastPathComponent
        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? fallbackName
        let bundleID = plist["CFBundleIdentifier"] as? String
        let version = (plist["CFBundleShortVersionString"] as? String) ?? (plist["CFBundleVersion"] as? String)
        let categoryRaw = plist["LSApplicationCategoryType"] as? String
        let category = categoryRaw.map { Self.readableCategory($0) }

        var localizedNames = Set<String>([fallbackName, displayName])
        var chineseName: String?
        let zhSimplifiedLproj: Set<String> = ["zh-Hans.lproj", "zh_CN.lproj"]
        for loc in ["zh-Hans.lproj", "zh_CN.lproj", "zh-Hant.lproj", "en.lproj", "Base.lproj"] {
            let stringsURL = url.appendingPathComponent("Contents/Resources/\(loc)/InfoPlist.strings")
            if let data = try? Data(contentsOf: stringsURL),
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                if let n = dict["CFBundleDisplayName"] as? String, !n.isEmpty {
                    localizedNames.insert(n)
                    if chineseName == nil && zhSimplifiedLproj.contains(loc) { chineseName = n }
                }
                if let n = dict["CFBundleName"] as? String, !n.isEmpty {
                    localizedNames.insert(n)
                    if chineseName == nil && zhSimplifiedLproj.contains(loc) { chineseName = n }
                }
            }
        }
        // macOS 13+ system apps store localized bundle names in InfoPlist.loctable
        let loctableURL = url.appendingPathComponent("Contents/Resources/InfoPlist.loctable")
        if let locData = try? Data(contentsOf: loctableURL),
           let loctable = try? PropertyListSerialization.propertyList(from: locData, format: nil) as? [String: Any] {
            let zhSimplifiedKeys: Set<String> = ["zh_CN", "zh-Hans", "zh_Hans", "zh_CN~mac", "zh-Hans~mac"]
            let localeKeys = [
                "zh_CN", "zh-Hans", "zh_Hans", "zh_HK", "zh_TW", "zh-Hant",
                "en", "en_US", "en_GB", "zh_CN~mac", "zh-Hans~mac"
            ]
            for localeKey in localeKeys {
                if let entryDict = loctable[localeKey] as? [String: Any] {
                    if let n = entryDict["CFBundleDisplayName"] as? String, !n.isEmpty {
                        localizedNames.insert(n)
                        if chineseName == nil && zhSimplifiedKeys.contains(localeKey) { chineseName = n }
                    }
                    if let n = entryDict["CFBundleName"] as? String, !n.isEmpty {
                        localizedNames.insert(n)
                        if chineseName == nil && zhSimplifiedKeys.contains(localeKey) { chineseName = n }
                    }
                }
            }
        }

        if bundleID == "com.apple.systempreferences" {
            for alias in ["设置", "系统设置", "shezhi", "sz", "xtsz", "settings", "prefs"] {
                localizedNames.insert(alias)
            }
            if chineseName == nil {
                chineseName = "系统设置"
            }
        }

        let vals = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return IndexedAppEntry(
            name: displayName,
            chineseName: chineseName,
            localizedNames: Array(localizedNames).sorted(),
            bundleIdentifier: bundleID,
            version: version,
            category: category,
            path: url.path,
            isPreferencePane: isPreferencePane,
            createdAt: vals?.creationDate,
            modifiedAt: vals?.contentModificationDate
        )
    }

    private static func readableCategory(_ uti: String) -> String {
        let tail = uti.split(separator: ".").last.map(String.init) ?? uti
        return tail
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
    }

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()
}

// MARK: - Frontmost App Menu Scanner (`Option+M` / `cd`)

public struct AppMenuItemEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let breadcrumb: String
    public let shortcut: String?
    public let isEnabled: Bool
    public let appName: String
    public let bundleIdentifier: String?
    public let pathIndices: [Int]

    public init(
        id: String? = nil,
        title: String,
        breadcrumb: String,
        shortcut: String? = nil,
        isEnabled: Bool = true,
        appName: String,
        bundleIdentifier: String?,
        pathIndices: [Int] = []
    ) {
        self.id = id ?? "menu:\(bundleIdentifier ?? appName):\(breadcrumb)"
        self.title = title
        self.breadcrumb = breadcrumb
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.pathIndices = pathIndices
    }
}

public protocol AppMenuFetching: Sendable {
    func isAccessibilityTrusted() -> Bool
    func fetchFrontmostMenuItems() -> (appName: String, bundleID: String?, items: [AppMenuItemEntry])
    func triggerMenuItem(_ entry: AppMenuItemEntry) -> Bool
}

public struct LiveAXAppMenuFetcher: AppMenuFetching {
    public init() {}

    public func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public func fetchFrontmostMenuItems() -> (appName: String, bundleID: String?, items: [AppMenuItemEntry]) {
        guard AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication else {
            return ("", nil, [])
        }
        let appName = front.localizedName ?? "App"
        let bundleID = front.bundleIdentifier
        let axApp = AXUIElementCreateApplication(front.processIdentifier)

        var menuBarObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBarObj) == .success,
              let menuBar = menuBarObj else {
            return (appName, bundleID, [])
        }

        var collected: [AppMenuItemEntry] = []
        traverseMenuElement(
            menuBar as! AXUIElement,
            trail: [],
            indices: [],
            depth: 0,
            maxDepth: 5,
            appName: appName,
            bundleID: bundleID,
            into: &collected
        )
        return (appName, bundleID, collected)
    }

    public func triggerMenuItem(_ entry: AppMenuItemEntry) -> Bool {
        guard AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication else {
            return false
        }
        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        var menuBarObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBarObj) == .success,
              let menuBar = menuBarObj else {
            return false
        }

        var current = menuBar as! AXUIElement
        for idx in entry.pathIndices {
            guard let children = copyChildren(of: current), idx < children.count else {
                return false
            }
            let child = children[idx]
            if let subMenu = copySubmenu(of: child) {
                current = subMenu
            } else {
                current = child
            }
        }
        return AXUIElementPerformAction(current, kAXPressAction as CFString) == .success
    }

    private func traverseMenuElement(
        _ element: AXUIElement,
        trail: [String],
        indices: [Int],
        depth: Int,
        maxDepth: Int,
        appName: String,
        bundleID: String?,
        into out: inout [AppMenuItemEntry]
    ) {
        guard depth <= maxDepth, out.count < 600,
              let children = copyChildren(of: element) else {
            return
        }

        for (index, child) in children.enumerated() {
            let title = copyStringAttribute(child, attribute: kAXTitleAttribute as CFString) ?? ""
            let nextIndices = indices + [index]

            if let subMenu = copySubmenu(of: child) {
                let nextTrail = title.isEmpty ? trail : (trail + [title])
                traverseMenuElement(
                    subMenu,
                    trail: nextTrail,
                    indices: nextIndices,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    appName: appName,
                    bundleID: bundleID,
                    into: &out
                )
                continue
            }

            guard !title.isEmpty else { continue }
            let enabled = copyBoolAttribute(child, attribute: kAXEnabledAttribute as CFString) ?? true
            let cmdChar = copyStringAttribute(child, attribute: kAXMenuItemCmdCharAttribute as CFString)
            let shortcut = cmdChar.map { "⌘\($0)" }
            let breadcrumb = (trail + [title]).joined(separator: " › ")
            out.append(AppMenuItemEntry(
                title: title,
                breadcrumb: breadcrumb,
                shortcut: shortcut,
                isEnabled: enabled,
                appName: appName,
                bundleIdentifier: bundleID,
                pathIndices: nextIndices
            ))
        }
    }

    private func copyChildren(of element: AXUIElement) -> [AXUIElement]? {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &obj) == .success,
              let arr = obj as? [AXUIElement] else {
            return nil
        }
        return arr
    }

    private func copySubmenu(of element: AXUIElement) -> AXUIElement? {
        guard let children = copyChildren(of: element) else { return nil }
        for child in children {
            if let role = copyStringAttribute(child, attribute: kAXRoleAttribute as CFString),
               role == (kAXMenuRole as String) {
                return child
            }
        }
        return nil
    }

    private func copyStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &obj) == .success else { return nil }
        return obj as? String
    }

    private func copyBoolAttribute(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &obj) == .success,
              let num = obj as? NSNumber else {
            return nil
        }
        return num.boolValue
    }
}

/// Search provider for frontmost application menus (`cd` keyword / `Option+M` / `APP_MENU`).
public final class AppMenuProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.appmenu"
    public let displayName = "App Menu Search"
    public let supportedCategories: [SearchCategory] = [.appMenu]
    public let supportsExtensionMode = true
    public let triggerKeywords = ["cd", "menu", "caidan"]

    private let fetcher: AppMenuFetching
    private let lock = NSLock()
    private var entryLookup: [String: AppMenuItemEntry] = [:]

    public init(fetcher: AppMenuFetching = LiveAXAppMenuFetcher()) {
        self.fetcher = fetcher
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        let lowerRaw = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Active APP_MENU mode (`Option+M` or `oribar://open?extensionID=APP_MENU`)
        if query.activeExtensionID == "APP_MENU" {
            return searchFrontmostMenus(subQuery: query.cleanText, fuzzyEnabled: context.fuzzyAppSearch)
        }

        // Keyword trigger `cd` or `cd <subquery>`
        if lowerRaw == "cd" || lowerRaw == "menu" || lowerRaw == "caidan" {
            return [
                SearchItem(
                    id: "ext:appmenu",
                    title: "Search App Menu",
                    subtitle: "Search menu bar items of the frontmost app (Tab to enter)",
                    category: .appMenu,
                    iconName: "menubar.rectangle",
                    keywords: ["cd", "menu", "caidan", "菜单"],
                    supportsSecondaryMode: true,
                    score: 960.0,
                    actions: [
                        ActionItem(id: "enterMenu", kind: .open, title: "Search Menu", iconName: "menubar.rectangle", commandBadge: "O", isPrimary: true)
                    ],
                    preview: .metadata(
                        title: "App Menu Search",
                        subtitle: fetcher.isAccessibilityTrusted() ? "Accessibility enabled" : "Accessibility permission required",
                        iconPath: nil,
                        rows: [
                            MetadataRow(label: "Keyword", value: "cd / ⌥M"),
                            MetadataRow(label: "Accessibility", value: fetcher.isAccessibilityTrusted() ? "Granted" : "Required")
                        ]
                    )
                )
            ]
        }

        if lowerRaw.hasPrefix("cd ") {
            let sub = String(query.cleanText.dropFirst(3))
            return searchFrontmostMenus(subQuery: sub, fuzzyEnabled: context.fuzzyAppSearch)
        }

        return []
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        searchFrontmostMenus(subQuery: subQuery, fuzzyEnabled: context.fuzzyAppSearch)
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if item.id == "ext:appmenu" {
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                enteredExtensionMode: .inAppSearch(extensionID: "APP_MENU", title: "Search Menu")
            )
        }
        if item.id == "appmenu:permission_required" {
            _ = FileActionExecutor.openURL("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                bannerMessage: "Accessibility permission is required to inspect app menus."
            )
        }

        let entry = lookupMenuEntry(id: item.id)

        if let entry {
            let ok = fetcher.triggerMenuItem(entry)
            return ActionExecutionResult(
                shouldDismissLauncher: ok,
                bannerMessage: ok ? "Triggered \(entry.breadcrumb)" : "Could not trigger menu item"
            )
        }
        return ActionExecutionResult(shouldDismissLauncher: false)
    }

    private func lookupMenuEntry(id: String) -> AppMenuItemEntry? {
        lock.lock()
        defer { lock.unlock() }
        return entryLookup[id]
    }

    public func searchFrontmostMenus(subQuery: String, fuzzyEnabled: Bool = true) -> [SearchItem] {
        guard fetcher.isAccessibilityTrusted() else {
            return [
                SearchItem(
                    id: "appmenu:permission_required",
                    title: "Accessibility Permission Required",
                    subtitle: "Grant Accessibility permission in System Settings to search app menus",
                    category: .appMenu,
                    iconName: "hand.raised",
                    score: 900.0,
                    actions: [
                        ActionItem(id: "openPrivacy", kind: .open, title: "Open Privacy Settings", iconName: "gearshape", commandBadge: "O", isPrimary: true)
                    ]
                )
            ]
        }

        let (appName, _, items) = fetcher.fetchFrontmostMenuItems()
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: subQuery))

        var matched: [SearchItem] = []
        lock.lock()
        for entry in items {
            entryLookup[entry.id] = entry
        }
        lock.unlock()

        for entry in items where entry.isEnabled {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 500.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: entry.title,
                    subtitle: entry.breadcrumb,
                    keywords: [entry.breadcrumb, entry.shortcut ?? ""],
                    fuzzyEnabled: fuzzyEnabled
                )
            }
            guard let eval else { continue }

            let shortcutBadge = entry.shortcut.map { " (\($0))" } ?? ""
            matched.append(SearchItem(
                id: entry.id,
                title: entry.title + shortcutBadge,
                subtitle: "\(appName) › \(entry.breadcrumb)",
                category: .appMenu,
                iconName: "menubar.rectangle",
                score: eval.score,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "triggerMenu", kind: .execute, title: "Run Menu Item", iconName: "play.fill", commandBadge: "O", isPrimary: true)
                ],
                preview: .metadata(
                    title: entry.title,
                    subtitle: appName,
                    iconPath: nil,
                    rows: [
                        MetadataRow(label: "App", value: appName),
                        MetadataRow(label: "Path", value: entry.breadcrumb),
                        MetadataRow(label: "Shortcut", value: entry.shortcut ?? "—")
                    ]
                )
            ))
        }

        return matched.sorted { $0.score > $1.score }
    }
}
