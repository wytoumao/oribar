import Combine
import Foundation

public enum ClipboardViewMode: String, Codable, Hashable, Sendable, CaseIterable {
    case dynamicList
    case fixedList
    case card

    public func localizedTitle(language: String) -> String {
        let isZh = language.lowercased().hasPrefix("zh")
        switch self {
        case .dynamicList: return isZh ? "动态列表" : "Dynamic List"
        case .fixedList: return isZh ? "固定列表" : "Fixed List"
        case .card: return isZh ? "卡片视图" : "Card View"
        }
    }
}

public enum ClipboardFirstRowHighlight: String, Codable, Hashable, Sendable {
    case firstRow
    case firstUnpinnedRow
}

public enum DragShelfMode: String, Codable, Hashable, Sendable, CaseIterable {
    case regular
    case mini
    case hanging
    case off
}

public enum DragShelfRopeStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case classic
    case candyCane
    case christmasLights
    case snow
}

public enum ScreenshotSaveFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case auto
    case png
    case jpg
    case tiff
    case heic
    case webp
}

public enum ScreenshotDoubleClickAction: String, Codable, Hashable, Sendable, CaseIterable {
    case copy
    case save
    case pinToDesktop
}

public enum WindowPositionPreference: String, Codable, Hashable, Sendable, CaseIterable {
    case centered
    case topLeft
    case rememberLast
}

public enum PreferredTerminalApp: String, Codable, Hashable, Sendable, CaseIterable {
    case terminal = "Terminal"
    case iterm2 = "iTerm"
    case warp = "Warp"
    case alacritty = "Alacritty"
    case kitty = "Kitty"
    case ghostty = "Ghostty"
}

public struct DirectLinkConfig: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var displayName: String
    public var keyword: String
    public var urls: [String]
    public var fallbackURL: String?
    public var browserBundleID: String?
    public var isDefaultSearch: Bool
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        keyword: String,
        urls: [String],
        fallbackURL: String? = nil,
        browserBundleID: String? = nil,
        isDefaultSearch: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.keyword = keyword
        self.urls = urls
        self.fallbackURL = fallbackURL
        self.browserBundleID = browserBundleID
        self.isDefaultSearch = isDefaultSearch
        self.isEnabled = isEnabled
    }
}

public struct SystemCommandConfig: Identifiable, Codable, Hashable, Sendable {
    public var id: String { commandID }
    public var commandID: String
    public var displayName: String
    public var keyword: String
    public var needsConfirmation: Bool
    public var isEnabled: Bool

    public init(
        commandID: String,
        displayName: String,
        keyword: String,
        needsConfirmation: Bool,
        isEnabled: Bool = true
    ) {
        self.commandID = commandID
        self.displayName = displayName
        self.keyword = keyword
        self.needsConfirmation = needsConfirmation
        self.isEnabled = isEnabled
    }
}

public struct TranslateServiceConfig: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var serviceIdentifier: String
    public var displayName: String
    public var isEnabled: Bool
    public var isCollapsed: Bool
    public var model: String?
    public var endpointURL: String?
    public var apiKey: String?
    public var appID: String?
    public var secretKey: String?
    public var roleDescription: String?
    public var promptTemplate: String?

    public init(
        id: String = UUID().uuidString,
        serviceIdentifier: String,
        displayName: String,
        isEnabled: Bool,
        isCollapsed: Bool = false,
        model: String? = nil,
        endpointURL: String? = nil,
        apiKey: String? = nil,
        appID: String? = nil,
        secretKey: String? = nil,
        roleDescription: String? = nil,
        promptTemplate: String? = nil
    ) {
        self.id = id
        self.serviceIdentifier = serviceIdentifier
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.isCollapsed = isCollapsed
        self.model = model
        self.endpointURL = endpointURL
        self.apiKey = apiKey
        self.appID = appID
        self.secretKey = secretKey
        self.roleDescription = roleDescription
        self.promptTemplate = promptTemplate
    }
}

public struct CustomAliasConfig: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var targetItemID: String
    public var displayName: String
    public var alias: String
    public var openHotkey: HotkeyDescriptor?
    public var enterExtensionHotkey: HotkeyDescriptor?

    public init(
        id: String = UUID().uuidString,
        targetItemID: String,
        displayName: String,
        alias: String,
        openHotkey: HotkeyDescriptor? = nil,
        enterExtensionHotkey: HotkeyDescriptor? = nil
    ) {
        self.id = id
        self.targetItemID = targetItemID
        self.displayName = displayName
        self.alias = alias
        self.openHotkey = openHotkey
        self.enterExtensionHotkey = enterExtensionHotkey
    }
}

/// Complete serializable settings payload shared across `UserDefaults` and `config.json` (`.oriconfs` export).
public struct SettingsSnapshot: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 5

    public var schemaVersion: Int

    // General
    public var launchHotkey: HotkeyDescriptor
    public var clipboardHotkey: HotkeyDescriptor
    public var snippetHotkey: HotkeyDescriptor
    public var screenshotHotkey: HotkeyDescriptor
    public var quickNoteHotkey: HotkeyDescriptor
    public var translateHotkey: HotkeyDescriptor
    public var screenshotTranslateHotkey: HotkeyDescriptor
    public var ocrHotkey: HotkeyDescriptor
    public var gptAIHotkey: HotkeyDescriptor
    public var menuSearchHotkey: HotkeyDescriptor
    /// Starts / stops a screen recording (default `⇧⌥R`). Added in schema v4.
    public var screenRecordHotkey: HotkeyDescriptor
    /// Toggles the Drag Shelf (default `⇧⌘D`). Added in schema v4.
    public var dragShelfHotkey: HotkeyDescriptor
    /// Opens the Local Encrypted Vault (default `⌥K`). Added in schema v5.
    public var vaultHotkey: HotkeyDescriptor
    /// Idle auto-lock timeout in minutes for Local Vault (`0` = never). Added in schema v5.
    public var vaultAutoLockMinutes: Int
    /// Auto-clear interval in seconds after copying a secret from Local Vault. Added in schema v5.
    public var vaultClipboardClearSeconds: Int
    /// Enables Touch ID quick unlock alongside the mandatory manual Master Password cadence. Added in schema v5.
    public var vaultTouchIDEnabled: Bool
    /// Mandatory manual Master Password verification cadence in days (default `14`). Added in schema v5.
    public var vaultMandatoryPasswordDays: Int
    public var launchAtLogin: Bool
    public var forceEnglishInput: Bool
    public var hideMenubarIcon: Bool
    public var retainQuerySeconds: Int
    public var autoGrabClipboardSeconds: Int
    public var showDragGuides: Bool
    public var preferredLanguage: String

    // Search
    public var searchMode: SearchMode
    public var appSearchPaths: [String]
    public var fileSearchPaths: [String]
    public var exclusionPaths: [String]
    public var excludedFolderNames: [String]
    public var excludedSuffixes: [String]
    public var fuzzyAppSearch: Bool
    public var maxSearchResults: Int
    public var bookmarkDirectSearchEnabled: Bool
    public var openTabDirectSearchEnabled: Bool

    // Appearance
    public var themeStyle: ThemeStyle
    public var themeID: ThemeID
    public var appIconVariant: Int
    public var minimalMode: Bool
    public var hideUsageMedal: Bool
    public var windowPosition: WindowPositionPreference

    // Clipboard
    public var clipboardCapacity: Int
    public var clipboardRetentionDays: Int
    public var clipboardViewMode: ClipboardViewMode
    public var clipboardDefaultPlainText: Bool
    public var clipboardPreserveFilter: Bool
    public var clipboardFirstRowHighlight: ClipboardFirstRowHighlight
    public var clipboardIgnoredBundleIDs: [String]
    public var clipboardPureTextCopyMode: Bool
    public var clipboardSingleClickPaste: Bool

    // Extensions & Capture
    public var preferredTerminal: PreferredTerminalApp
    public var dragShelfMode: DragShelfMode
    public var dragShelfRopeStyle: DragShelfRopeStyle
    public var screenshotFormat: ScreenshotSaveFormat
    public var screenshotCompressionQuality: Double
    public var screenshotFilenameTemplate: String
    public var screenshotAddBorder: Bool
    public var screenshotDoubleClickAction: ScreenshotDoubleClickAction
    public var screenshotShutterSound: Bool
    public var ocrSilentMode: Bool
    public var ocrAutoOpenQRURL: Bool
    public var finderCommandXEnabled: Bool
    public var windowGapConfig: WindowGapConfiguration
    public var customWindowLayouts: [CustomWindowLayout]

    // Collections
    public var aliases: [CustomAliasConfig]
    public var directLinks: [DirectLinkConfig]
    public var systemCommands: [SystemCommandConfig]
    public var translateServices: [TranslateServiceConfig]
    public var enabledExtensions: Set<String>

    public static let defaultAppSearchPaths: [String] = [
        "/Applications",
        "~/Applications",
        "/System/Library/PreferencePanes",
        "/Library/PreferencePanes",
        "~/Library/PreferencePanes",
        "/System/Applications",
        "/System/Library/CoreServices",
        "/Applications/Xcode.app/Contents/Developer/Applications",
        "/System/Library/CoreServices/Finder.app/Contents/Applications",
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
        "~/opt",
        "~/Parallels"
    ]

    public static let defaultFileSearchPaths: [String] = [
        "~/",
        "~/Library/Mobile Documents",
        "~/Library/CloudStorage"
    ]

    public static let defaultClipboardIgnoredBundleIDs: [String] = [
        "com.apple.keychainaccess",
        "com.agilebits.onepassword7",
        "com.apple.Passwords",
        "com.1password.safari",
        "com.1password.1password",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.dashlane.Dashlane"
    ]

    public init(
        schemaVersion: Int = SettingsSnapshot.currentSchemaVersion,
        launchHotkey: HotkeyDescriptor,
        clipboardHotkey: HotkeyDescriptor,
        snippetHotkey: HotkeyDescriptor,
        screenshotHotkey: HotkeyDescriptor,
        quickNoteHotkey: HotkeyDescriptor,
        translateHotkey: HotkeyDescriptor,
        screenshotTranslateHotkey: HotkeyDescriptor,
        ocrHotkey: HotkeyDescriptor,
        gptAIHotkey: HotkeyDescriptor,
        menuSearchHotkey: HotkeyDescriptor,
        launchAtLogin: Bool,
        forceEnglishInput: Bool,
        hideMenubarIcon: Bool,
        retainQuerySeconds: Int,
        autoGrabClipboardSeconds: Int,
        showDragGuides: Bool,
        preferredLanguage: String,
        searchMode: SearchMode,
        appSearchPaths: [String],
        fileSearchPaths: [String],
        exclusionPaths: [String],
        excludedFolderNames: [String],
        excludedSuffixes: [String],
        fuzzyAppSearch: Bool,
        maxSearchResults: Int,
        bookmarkDirectSearchEnabled: Bool,
        openTabDirectSearchEnabled: Bool,
        themeStyle: ThemeStyle,
        themeID: ThemeID,
        appIconVariant: Int = 0,
        minimalMode: Bool,
        hideUsageMedal: Bool,
        windowPosition: WindowPositionPreference,
        clipboardCapacity: Int,
        clipboardRetentionDays: Int,
        clipboardViewMode: ClipboardViewMode,
        clipboardDefaultPlainText: Bool,
        clipboardPreserveFilter: Bool,
        clipboardFirstRowHighlight: ClipboardFirstRowHighlight,
        clipboardIgnoredBundleIDs: [String],
        clipboardPureTextCopyMode: Bool,
        clipboardSingleClickPaste: Bool,
        preferredTerminal: PreferredTerminalApp,
        dragShelfMode: DragShelfMode,
        dragShelfRopeStyle: DragShelfRopeStyle,
        screenshotFormat: ScreenshotSaveFormat,
        screenshotCompressionQuality: Double,
        screenshotFilenameTemplate: String,
        screenshotAddBorder: Bool,
        screenshotDoubleClickAction: ScreenshotDoubleClickAction,
        screenshotShutterSound: Bool,
        ocrSilentMode: Bool,
        ocrAutoOpenQRURL: Bool,
        finderCommandXEnabled: Bool,
        windowGapConfig: WindowGapConfiguration,
        customWindowLayouts: [CustomWindowLayout],
        aliases: [CustomAliasConfig],
        directLinks: [DirectLinkConfig],
        systemCommands: [SystemCommandConfig],
        translateServices: [TranslateServiceConfig],
        enabledExtensions: Set<String>,
        screenRecordHotkey: HotkeyDescriptor = SettingsSnapshot.defaultScreenRecordHotkey,
        dragShelfHotkey: HotkeyDescriptor = SettingsSnapshot.defaultDragShelfHotkey,
        vaultHotkey: HotkeyDescriptor = SettingsSnapshot.defaultVaultHotkey,
        vaultAutoLockMinutes: Int = 15,
        vaultClipboardClearSeconds: Int = 30,
        vaultTouchIDEnabled: Bool = true,
        vaultMandatoryPasswordDays: Int = 14
    ) {
        self.schemaVersion = schemaVersion
        self.launchHotkey = launchHotkey
        self.clipboardHotkey = clipboardHotkey
        self.snippetHotkey = snippetHotkey
        self.screenshotHotkey = screenshotHotkey
        self.quickNoteHotkey = quickNoteHotkey
        self.translateHotkey = translateHotkey
        self.screenshotTranslateHotkey = screenshotTranslateHotkey
        self.ocrHotkey = ocrHotkey
        self.gptAIHotkey = gptAIHotkey
        self.menuSearchHotkey = menuSearchHotkey
        self.launchAtLogin = launchAtLogin
        self.forceEnglishInput = forceEnglishInput
        self.hideMenubarIcon = hideMenubarIcon
        self.retainQuerySeconds = retainQuerySeconds
        self.autoGrabClipboardSeconds = autoGrabClipboardSeconds
        self.showDragGuides = showDragGuides
        self.preferredLanguage = preferredLanguage
        self.searchMode = searchMode
        self.appSearchPaths = appSearchPaths
        self.fileSearchPaths = fileSearchPaths
        self.exclusionPaths = exclusionPaths
        self.excludedFolderNames = excludedFolderNames
        self.excludedSuffixes = excludedSuffixes
        self.fuzzyAppSearch = fuzzyAppSearch
        self.maxSearchResults = maxSearchResults
        self.bookmarkDirectSearchEnabled = bookmarkDirectSearchEnabled
        self.openTabDirectSearchEnabled = openTabDirectSearchEnabled
        self.themeStyle = themeStyle
        self.themeID = themeID
        self.appIconVariant = appIconVariant
        self.minimalMode = minimalMode
        self.hideUsageMedal = hideUsageMedal
        self.windowPosition = windowPosition
        self.clipboardCapacity = clipboardCapacity
        self.clipboardRetentionDays = clipboardRetentionDays
        self.clipboardViewMode = clipboardViewMode
        self.clipboardDefaultPlainText = clipboardDefaultPlainText
        self.clipboardPreserveFilter = clipboardPreserveFilter
        self.clipboardFirstRowHighlight = clipboardFirstRowHighlight
        self.clipboardIgnoredBundleIDs = clipboardIgnoredBundleIDs
        self.clipboardPureTextCopyMode = clipboardPureTextCopyMode
        self.clipboardSingleClickPaste = clipboardSingleClickPaste
        self.preferredTerminal = preferredTerminal
        self.dragShelfMode = dragShelfMode
        self.dragShelfRopeStyle = dragShelfRopeStyle
        self.screenshotFormat = screenshotFormat
        self.screenshotCompressionQuality = screenshotCompressionQuality
        self.screenshotFilenameTemplate = screenshotFilenameTemplate
        self.screenshotAddBorder = screenshotAddBorder
        self.screenshotDoubleClickAction = screenshotDoubleClickAction
        self.screenshotShutterSound = screenshotShutterSound
        self.ocrSilentMode = ocrSilentMode
        self.ocrAutoOpenQRURL = ocrAutoOpenQRURL
        self.finderCommandXEnabled = finderCommandXEnabled
        self.windowGapConfig = windowGapConfig
        self.customWindowLayouts = customWindowLayouts
        self.aliases = aliases
        self.directLinks = directLinks
        self.systemCommands = systemCommands
        self.translateServices = translateServices
        self.enabledExtensions = enabledExtensions
        self.screenRecordHotkey = screenRecordHotkey
        self.dragShelfHotkey = dragShelfHotkey
        self.vaultHotkey = vaultHotkey
        self.vaultAutoLockMinutes = vaultAutoLockMinutes
        self.vaultClipboardClearSeconds = vaultClipboardClearSeconds
        self.vaultTouchIDEnabled = vaultTouchIDEnabled
        self.vaultMandatoryPasswordDays = max(1, vaultMandatoryPasswordDays)
    }

    /// `⇧⌥R` (keyCode 15 = R).
    public static let defaultScreenRecordHotkey = HotkeyDescriptor(keyCode: 15, modifiers: [.option, .shift])
    /// `⇧⌘D` (keyCode 2 = D).
    public static let defaultDragShelfHotkey = HotkeyDescriptor(keyCode: 2, modifiers: [.command, .shift])
    /// `⌥K` (keyCode 40 = K).
    public static let defaultVaultHotkey = HotkeyDescriptor(keyCode: 40, modifiers: .option)

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = SettingsSnapshot.default

        let decodedSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1

        self.launchHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .launchHotkey) ?? d.launchHotkey
        self.clipboardHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .clipboardHotkey) ?? d.clipboardHotkey
        self.snippetHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .snippetHotkey) ?? d.snippetHotkey
        let decodedScreenshotHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .screenshotHotkey) ?? d.screenshotHotkey
        if decodedSchemaVersion < 3 && decodedScreenshotHotkey == HotkeyDescriptor(keyCode: 14, modifiers: .option) {
            self.screenshotHotkey = HotkeyDescriptor(keyCode: 0, modifiers: [.command, .shift])
        } else {
            self.screenshotHotkey = decodedScreenshotHotkey
        }
        self.quickNoteHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .quickNoteHotkey) ?? d.quickNoteHotkey
        self.translateHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .translateHotkey) ?? d.translateHotkey
        self.screenshotTranslateHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .screenshotTranslateHotkey) ?? d.screenshotTranslateHotkey
        self.ocrHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .ocrHotkey) ?? d.ocrHotkey
        self.gptAIHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .gptAIHotkey) ?? d.gptAIHotkey
        self.menuSearchHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .menuSearchHotkey) ?? d.menuSearchHotkey
        self.screenRecordHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .screenRecordHotkey) ?? d.screenRecordHotkey
        self.dragShelfHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .dragShelfHotkey) ?? d.dragShelfHotkey
        self.vaultHotkey = try container.decodeIfPresent(HotkeyDescriptor.self, forKey: .vaultHotkey) ?? d.vaultHotkey
        self.vaultAutoLockMinutes = try container.decodeIfPresent(Int.self, forKey: .vaultAutoLockMinutes) ?? d.vaultAutoLockMinutes
        self.vaultClipboardClearSeconds = try container.decodeIfPresent(Int.self, forKey: .vaultClipboardClearSeconds) ?? d.vaultClipboardClearSeconds
        self.vaultTouchIDEnabled = try container.decodeIfPresent(Bool.self, forKey: .vaultTouchIDEnabled) ?? d.vaultTouchIDEnabled
        self.vaultMandatoryPasswordDays = max(1, try container.decodeIfPresent(Int.self, forKey: .vaultMandatoryPasswordDays) ?? d.vaultMandatoryPasswordDays)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.forceEnglishInput = try container.decodeIfPresent(Bool.self, forKey: .forceEnglishInput) ?? d.forceEnglishInput
        self.hideMenubarIcon = try container.decodeIfPresent(Bool.self, forKey: .hideMenubarIcon) ?? d.hideMenubarIcon
        self.retainQuerySeconds = try container.decodeIfPresent(Int.self, forKey: .retainQuerySeconds) ?? d.retainQuerySeconds
        self.autoGrabClipboardSeconds = try container.decodeIfPresent(Int.self, forKey: .autoGrabClipboardSeconds) ?? d.autoGrabClipboardSeconds
        self.showDragGuides = try container.decodeIfPresent(Bool.self, forKey: .showDragGuides) ?? d.showDragGuides
        self.preferredLanguage = try container.decodeIfPresent(String.self, forKey: .preferredLanguage) ?? d.preferredLanguage

        self.searchMode = try container.decodeIfPresent(SearchMode.self, forKey: .searchMode) ?? d.searchMode
        self.appSearchPaths = try container.decodeIfPresent([String].self, forKey: .appSearchPaths) ?? d.appSearchPaths
        self.fileSearchPaths = try container.decodeIfPresent([String].self, forKey: .fileSearchPaths) ?? d.fileSearchPaths
        self.exclusionPaths = try container.decodeIfPresent([String].self, forKey: .exclusionPaths) ?? d.exclusionPaths
        self.excludedFolderNames = try container.decodeIfPresent([String].self, forKey: .excludedFolderNames) ?? d.excludedFolderNames
        self.excludedSuffixes = try container.decodeIfPresent([String].self, forKey: .excludedSuffixes) ?? d.excludedSuffixes
        self.fuzzyAppSearch = try container.decodeIfPresent(Bool.self, forKey: .fuzzyAppSearch) ?? d.fuzzyAppSearch
        self.maxSearchResults = try container.decodeIfPresent(Int.self, forKey: .maxSearchResults) ?? d.maxSearchResults
        self.bookmarkDirectSearchEnabled = try container.decodeIfPresent(Bool.self, forKey: .bookmarkDirectSearchEnabled) ?? d.bookmarkDirectSearchEnabled
        self.openTabDirectSearchEnabled = try container.decodeIfPresent(Bool.self, forKey: .openTabDirectSearchEnabled) ?? d.openTabDirectSearchEnabled

        self.themeStyle = try container.decodeIfPresent(ThemeStyle.self, forKey: .themeStyle) ?? d.themeStyle
        self.themeID = try container.decodeIfPresent(ThemeID.self, forKey: .themeID) ?? d.themeID
        self.appIconVariant = try container.decodeIfPresent(Int.self, forKey: .appIconVariant) ?? d.appIconVariant
        self.minimalMode = try container.decodeIfPresent(Bool.self, forKey: .minimalMode) ?? d.minimalMode
        self.hideUsageMedal = try container.decodeIfPresent(Bool.self, forKey: .hideUsageMedal) ?? d.hideUsageMedal
        self.windowPosition = try container.decodeIfPresent(WindowPositionPreference.self, forKey: .windowPosition) ?? d.windowPosition

        self.clipboardCapacity = try container.decodeIfPresent(Int.self, forKey: .clipboardCapacity) ?? d.clipboardCapacity
        self.clipboardRetentionDays = try container.decodeIfPresent(Int.self, forKey: .clipboardRetentionDays) ?? d.clipboardRetentionDays
        self.clipboardViewMode = try container.decodeIfPresent(ClipboardViewMode.self, forKey: .clipboardViewMode) ?? d.clipboardViewMode
        self.clipboardDefaultPlainText = try container.decodeIfPresent(Bool.self, forKey: .clipboardDefaultPlainText) ?? d.clipboardDefaultPlainText
        self.clipboardPreserveFilter = try container.decodeIfPresent(Bool.self, forKey: .clipboardPreserveFilter) ?? d.clipboardPreserveFilter
        self.clipboardFirstRowHighlight = try container.decodeIfPresent(ClipboardFirstRowHighlight.self, forKey: .clipboardFirstRowHighlight) ?? d.clipboardFirstRowHighlight

        var mergedIgnored = try container.decodeIfPresent([String].self, forKey: .clipboardIgnoredBundleIDs) ?? d.clipboardIgnoredBundleIDs
        // v2 introduced the default password-manager ignore list. Only merge for pre-v2 configs so
        // later schema bumps never resurrect bundle IDs the user deliberately removed.
        if decodedSchemaVersion < 2 {
            var seen = Set(mergedIgnored.map { $0.lowercased() })
            for bundleID in Self.defaultClipboardIgnoredBundleIDs where !seen.contains(bundleID.lowercased()) {
                mergedIgnored.append(bundleID)
                seen.insert(bundleID.lowercased())
            }
        }
        self.clipboardIgnoredBundleIDs = mergedIgnored

        self.clipboardPureTextCopyMode = try container.decodeIfPresent(Bool.self, forKey: .clipboardPureTextCopyMode) ?? d.clipboardPureTextCopyMode
        self.clipboardSingleClickPaste = try container.decodeIfPresent(Bool.self, forKey: .clipboardSingleClickPaste) ?? d.clipboardSingleClickPaste

        self.preferredTerminal = try container.decodeIfPresent(PreferredTerminalApp.self, forKey: .preferredTerminal) ?? d.preferredTerminal
        // v4: the Drag Shelf is opt-in. Configs written before v4 that still carry the old
        // `.regular` default are switched to `.off`; any explicit non-default choice is preserved.
        let decodedDragShelfMode = try container.decodeIfPresent(DragShelfMode.self, forKey: .dragShelfMode) ?? d.dragShelfMode
        if decodedSchemaVersion < 4 && decodedDragShelfMode == .regular {
            self.dragShelfMode = .off
        } else {
            self.dragShelfMode = decodedDragShelfMode
        }
        self.dragShelfRopeStyle = try container.decodeIfPresent(DragShelfRopeStyle.self, forKey: .dragShelfRopeStyle) ?? d.dragShelfRopeStyle
        self.screenshotFormat = try container.decodeIfPresent(ScreenshotSaveFormat.self, forKey: .screenshotFormat) ?? d.screenshotFormat
        self.screenshotCompressionQuality = try container.decodeIfPresent(Double.self, forKey: .screenshotCompressionQuality) ?? d.screenshotCompressionQuality
        self.screenshotFilenameTemplate = try container.decodeIfPresent(String.self, forKey: .screenshotFilenameTemplate) ?? d.screenshotFilenameTemplate
        self.screenshotAddBorder = try container.decodeIfPresent(Bool.self, forKey: .screenshotAddBorder) ?? d.screenshotAddBorder
        self.screenshotDoubleClickAction = try container.decodeIfPresent(ScreenshotDoubleClickAction.self, forKey: .screenshotDoubleClickAction) ?? d.screenshotDoubleClickAction
        self.screenshotShutterSound = try container.decodeIfPresent(Bool.self, forKey: .screenshotShutterSound) ?? d.screenshotShutterSound
        self.ocrSilentMode = try container.decodeIfPresent(Bool.self, forKey: .ocrSilentMode) ?? d.ocrSilentMode
        self.ocrAutoOpenQRURL = try container.decodeIfPresent(Bool.self, forKey: .ocrAutoOpenQRURL) ?? d.ocrAutoOpenQRURL
        self.finderCommandXEnabled = try container.decodeIfPresent(Bool.self, forKey: .finderCommandXEnabled) ?? d.finderCommandXEnabled
        self.windowGapConfig = try container.decodeIfPresent(WindowGapConfiguration.self, forKey: .windowGapConfig) ?? d.windowGapConfig
        self.customWindowLayouts = try container.decodeIfPresent([CustomWindowLayout].self, forKey: .customWindowLayouts) ?? d.customWindowLayouts

        self.aliases = try container.decodeIfPresent([CustomAliasConfig].self, forKey: .aliases) ?? d.aliases
        self.directLinks = try container.decodeIfPresent([DirectLinkConfig].self, forKey: .directLinks) ?? d.directLinks
        self.systemCommands = try container.decodeIfPresent([SystemCommandConfig].self, forKey: .systemCommands) ?? d.systemCommands
        self.translateServices = try container.decodeIfPresent([TranslateServiceConfig].self, forKey: .translateServices) ?? d.translateServices
        var decodedEnabledExt = try container.decodeIfPresent(Set<String>.self, forKey: .enabledExtensions) ?? d.enabledExtensions
        if decodedSchemaVersion < 5 {
            decodedEnabledExt.insert("vault")
        }
        self.enabledExtensions = decodedEnabledExt

        self.schemaVersion = SettingsSnapshot.currentSchemaVersion
    }

    public static var `default`: SettingsSnapshot {
        SettingsSnapshot(
            launchHotkey: HotkeyDescriptor(keyCode: 49, modifiers: .option),             // Option + Space
            clipboardHotkey: HotkeyDescriptor(keyCode: 8, modifiers: [.command, .shift]), // Shift + Cmd + C
            snippetHotkey: HotkeyDescriptor(keyCode: 45, modifiers: .option),             // Option + N
            screenshotHotkey: HotkeyDescriptor(keyCode: 0, modifiers: [.command, .shift]), // Shift + Cmd + A
            quickNoteHotkey: HotkeyDescriptor(keyCode: 3, modifiers: .option),            // Option + F
            translateHotkey: HotkeyDescriptor(keyCode: 2, modifiers: .option),            // Option + D
            screenshotTranslateHotkey: HotkeyDescriptor(keyCode: 1, modifiers: .option),  // Option + S
            ocrHotkey: HotkeyDescriptor(keyCode: 0, modifiers: .option),                  // Option + A
            gptAIHotkey: HotkeyDescriptor(keyCode: 34, modifiers: .option),               // Option + I
            menuSearchHotkey: HotkeyDescriptor(keyCode: 46, modifiers: .option),          // Option + M
            launchAtLogin: false,
            forceEnglishInput: true,
            hideMenubarIcon: false,
            retainQuerySeconds: 20,
            autoGrabClipboardSeconds: 3,
            showDragGuides: true,
            preferredLanguage: "en",
            searchMode: .hybrid,
            appSearchPaths: defaultAppSearchPaths,
            fileSearchPaths: defaultFileSearchPaths,
            exclusionPaths: [],
            excludedFolderNames: ["node_modules", ".git", ".build"],
            excludedSuffixes: [".noindex"],
            fuzzyAppSearch: true,
            maxSearchResults: 100,
            bookmarkDirectSearchEnabled: true,
            openTabDirectSearchEnabled: true,
            themeStyle: .classic,
            themeID: .light,
            appIconVariant: 0,
            minimalMode: false,
            hideUsageMedal: false,
            windowPosition: .centered,
            clipboardCapacity: 500,
            clipboardRetentionDays: 60,
            clipboardViewMode: .dynamicList,
            clipboardDefaultPlainText: true,
            clipboardPreserveFilter: false,
            clipboardFirstRowHighlight: .firstRow,
            clipboardIgnoredBundleIDs: defaultClipboardIgnoredBundleIDs,
            clipboardPureTextCopyMode: false,
            clipboardSingleClickPaste: false,
            preferredTerminal: .terminal,
            dragShelfMode: .off,
            dragShelfRopeStyle: .classic,
            screenshotFormat: .png,
            screenshotCompressionQuality: 0.9,
            screenshotFilenameTemplate: "Oribar_{date}_{time}",
            screenshotAddBorder: false,
            screenshotDoubleClickAction: .copy,
            screenshotShutterSound: true,
            ocrSilentMode: false,
            ocrAutoOpenQRURL: false,
            finderCommandXEnabled: false,
            windowGapConfig: .zero,
            customWindowLayouts: [],
            aliases: [],
            directLinks: defaultDirectLinks,
            systemCommands: defaultSystemCommands,
            translateServices: defaultTranslateServices,
            enabledExtensions: [
                "gptAI", "clipboard", "translate", "ocr", "screenshot",
                "directLink", "systemCommands", "terminal", "openTabs",
                "bookmarks", "devTools", "windowManagement", "oribarNotes", "vault"
            ]
        )
    }

    public static let defaultDirectLinks: [DirectLinkConfig] = [
        DirectLinkConfig(displayName: "Google", keyword: "go", urls: ["https://www.google.com/search?q={query}"], fallbackURL: "https://www.google.com", isDefaultSearch: true),
        DirectLinkConfig(displayName: "Baidu", keyword: "bd", urls: ["https://www.baidu.com/s?wd={query}"], fallbackURL: "https://www.baidu.com", isDefaultSearch: true),
        DirectLinkConfig(displayName: "Bing", keyword: "bi", urls: ["https://www.bing.com/search?q={query}"], fallbackURL: "https://www.bing.com", isDefaultSearch: true),
        DirectLinkConfig(displayName: "GitHub", keyword: "gh", urls: ["https://github.com/search?q={query}"], fallbackURL: "https://github.com"),
        DirectLinkConfig(displayName: "Zhihu", keyword: "zh", urls: ["https://www.zhihu.com/search?type=content&q={query}"], fallbackURL: "https://www.zhihu.com"),
        DirectLinkConfig(displayName: "Bilibili", keyword: "bl", urls: ["https://search.bilibili.com/all?keyword={query}"], fallbackURL: "https://www.bilibili.com"),
        DirectLinkConfig(displayName: "ChatGPT", keyword: "cg", urls: ["https://chatgpt.com/?q={query}"], fallbackURL: "https://chatgpt.com")
    ]

    public static let defaultSystemCommands: [SystemCommandConfig] = [
        SystemCommandConfig(commandID: "switchBluetooth", displayName: "Switch Bluetooth", keyword: "bluetoothswitch", needsConfirmation: true),
        SystemCommandConfig(commandID: "switchWiFi", displayName: "Switch Wi-Fi", keyword: "wifiswitch", needsConfirmation: true),
        SystemCommandConfig(commandID: "ejectVolume", displayName: "Eject All Volumes", keyword: "popallvolume", needsConfirmation: true),
        SystemCommandConfig(commandID: "switchHiddenFiles", displayName: "Show/Hide Hidden Files", keyword: "showhiddenfiles", needsConfirmation: false),
        SystemCommandConfig(commandID: "switchHiddenDesktopFiles", displayName: "Show/Hide Desktop Files", keyword: "hidedesktopfiles", needsConfirmation: false),
        SystemCommandConfig(commandID: "switchDarkMode", displayName: "Switch Dark Mode", keyword: "switchdarkmode", needsConfirmation: false),
        SystemCommandConfig(commandID: "resetTrackpadZoomInOut", displayName: "Reset Trackpad Zoom", keyword: "resettrackpadzoomin/out", needsConfirmation: false),
        SystemCommandConfig(commandID: "showTrash", displayName: "Show Trash", keyword: "showtrash", needsConfirmation: false),
        SystemCommandConfig(commandID: "emptyTrash", displayName: "Empty Trash", keyword: "emptytrash", needsConfirmation: true),
        SystemCommandConfig(commandID: "activeScreenSaver", displayName: "Screen Saver", keyword: "screensaver", needsConfirmation: false),
        SystemCommandConfig(commandID: "sleep", displayName: "Sleep", keyword: "entersleep", needsConfirmation: true),
        SystemCommandConfig(commandID: "displaySleep", displayName: "Display Sleep", keyword: "displaysleep", needsConfirmation: false),
        SystemCommandConfig(commandID: "shutdown", displayName: "Shut Down", keyword: "shutdown", needsConfirmation: true),
        SystemCommandConfig(commandID: "restart", displayName: "Restart", keyword: "restart", needsConfirmation: true),
        SystemCommandConfig(commandID: "switchTrackpadScrollDirection", displayName: "Switch Trackpad Scroll", keyword: "trackpad", needsConfirmation: true),
        SystemCommandConfig(commandID: "rebuildSpotlightIndex", displayName: "Rebuild Spotlight Index", keyword: "reindex", needsConfirmation: true),
        SystemCommandConfig(commandID: "lockScreen", displayName: "Lock Screen", keyword: "lockscreen", needsConfirmation: true),
        SystemCommandConfig(commandID: "finderCut", displayName: "Finder Command+X", keyword: "findercut", needsConfirmation: false, isEnabled: false),
        SystemCommandConfig(commandID: "keyboardClean", displayName: "Clean Screen & Keyboard", keyword: "cleanscreen", needsConfirmation: false, isEnabled: true)
    ]

    public static let defaultTranslateServices: [TranslateServiceConfig] = [
        TranslateServiceConfig(serviceIdentifier: "aiDictionary", displayName: "AI Dictionary", isEnabled: true, model: "gpt-4o-mini"),
        TranslateServiceConfig(serviceIdentifier: "appleViaShortcuts", displayName: "Apple Translate", isEnabled: true),
        TranslateServiceConfig(serviceIdentifier: "youdao", displayName: "Youdao", isEnabled: false),
        TranslateServiceConfig(serviceIdentifier: "tencent", displayName: "Tencent TMT", isEnabled: false),
        TranslateServiceConfig(serviceIdentifier: "deepL", displayName: "DeepL", isEnabled: false),
        TranslateServiceConfig(serviceIdentifier: "caiyun", displayName: "Caiyun", isEnabled: false),
        TranslateServiceConfig(serviceIdentifier: "baidu", displayName: "Baidu", isEnabled: false),
        TranslateServiceConfig(serviceIdentifier: "google", displayName: "Google", isEnabled: false),
        TranslateServiceConfig(serviceIdentifier: "chatgpt", displayName: "GPT Translate", isEnabled: false, model: "gpt-4o-mini")
    ]
}

/// Persists settings to `UserDefaults(suiteName: "io.oribar.app")` AND mirrors to JSON at
/// `~/Library/Application Support/Oribar/config.json`.
public final class SettingsStore: ObservableObject, @unchecked Sendable {
    public static let suiteName = "io.oribar.app"
    private static let snapshotDefaultsKey = "io.oribar.settings.snapshot.v1"

    public static let shared = SettingsStore()

    @Published public private(set) var snapshot: SettingsSnapshot

    public let userDefaults: UserDefaults
    public let applicationSupportDirectory: URL
    public var configFileURL: URL {
        applicationSupportDirectory.appendingPathComponent("config.json")
    }

    public var asyncDiskPersistence: Bool = false

    private let lock = NSLock()
    private let persistQueue = DispatchQueue(label: "io.oribar.settings.persist", qos: .utility)
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static func resolveDefaultUserDefaults(suiteName: String = SettingsStore.suiteName) -> UserDefaults {
        if Bundle.main.bundleIdentifier == suiteName {
            return .standard
        }
        return UserDefaults(suiteName: suiteName) ?? .standard
    }

    public init(
        userDefaults: UserDefaults = SettingsStore.resolveDefaultUserDefaults(),
        applicationSupportDirectory: URL? = nil
    ) {
        self.userDefaults = userDefaults
        let baseSupport = applicationSupportDirectory ?? {
            let sysSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            return sysSupport.appendingPathComponent("Oribar", isDirectory: true)
        }()
        self.applicationSupportDirectory = baseSupport

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc
        self.decoder = JSONDecoder()

        let configURL = baseSupport.appendingPathComponent("config.json")
        if let loaded = Self.loadInitialSnapshot(userDefaults: userDefaults, configURL: configURL, decoder: decoder) {
            self.snapshot = loaded.snapshot
            if loaded.needsMigrationPersist {
                try? persistQueue.sync {
                    try self.persistSnapshot(loaded.snapshot)
                }
            }
        } else {
            Self.backupCorruptConfigIfNeeded(at: configURL)
            self.snapshot = .default
            try? persistQueue.sync {
                try self.persistSnapshot(self.snapshot)
            }
        }
    }

    public func update(_ transform: (inout SettingsSnapshot) -> Void) {
        lock.lock()
        var copy = _backingSnapshot ?? snapshot
        transform(&copy)
        _backingSnapshot = copy
        let useAsync = asyncDiskPersistence
        lock.unlock()

        if useAsync {
            persistQueue.async { [weak self] in
                guard let self else { return }
                try? self.persistSnapshot(copy)
            }
        } else {
            persistQueue.sync {
                try? self.persistSnapshot(copy)
            }
        }
        snapshot = copy
    }

    private var _backingSnapshot: SettingsSnapshot?

    public func replace(with newSnapshot: SettingsSnapshot) throws {
        try persistQueue.sync {
            try self.persistSnapshot(newSnapshot)
        }
        lock.lock()
        _backingSnapshot = newSnapshot
        lock.unlock()
        snapshot = newSnapshot
    }

    public func resetToDefaults() throws {
        try replace(with: .default)
    }

    /// Directory receiving automatic `.oriconfs` safety backups (`<Application Support>/Backups`).
    public var settingsBackupDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Writes a timestamped `.oriconfs` backup of the current settings, then resets to defaults.
    /// Throws (without resetting) if the backup cannot be written.
    @discardableResult
    public func resetToDefaultsWithBackup(now: Date = Date()) throws -> URL {
        let data = try exportConfigurationData()
        let dir = settingsBackupDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var url = dir.appendingPathComponent("settings-before-reset-\(formatter.string(from: now)).oriconfs")
        var suffix = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("settings-before-reset-\(formatter.string(from: now))-\(suffix).oriconfs")
            suffix += 1
        }
        try data.write(to: url, options: .atomic)
        try resetToDefaults()
        return url
    }

    /// Exports portable `.oriconfs` JSON data.
    public func exportConfigurationData() throws -> Data {
        lock.lock()
        let copy = _backingSnapshot ?? snapshot
        lock.unlock()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(copy)
    }

    /// Imports portable `.oriconfs` JSON data.
    public func importConfigurationData(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(SettingsSnapshot.self, from: data)
        try replace(with: decoded)
    }

    private static func loadInitialSnapshot(
        userDefaults: UserDefaults,
        configURL: URL,
        decoder: JSONDecoder
    ) -> (snapshot: SettingsSnapshot, needsMigrationPersist: Bool)? {
        if let fileData = try? Data(contentsOf: configURL),
           let decoded = try? decoder.decode(SettingsSnapshot.self, from: fileData) {
            let rawVersion = (try? JSONSerialization.jsonObject(with: fileData) as? [String: Any])?["schemaVersion"] as? Int ?? 1
            return (decoded, rawVersion < SettingsSnapshot.currentSchemaVersion)
        }
        if let udData = userDefaults.data(forKey: snapshotDefaultsKey),
           let decoded = try? decoder.decode(SettingsSnapshot.self, from: udData) {
            let rawVersion = (try? JSONSerialization.jsonObject(with: udData) as? [String: Any])?["schemaVersion"] as? Int ?? 1
            return (decoded, rawVersion < SettingsSnapshot.currentSchemaVersion)
        }
        return nil
    }

    private static func backupCorruptConfigIfNeeded(at configURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configURL.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let backupURL = configURL.deletingLastPathComponent().appendingPathComponent("config.json.bak.\(stamp)")
        try? fm.copyItem(at: configURL, to: backupURL)
    }

    private func persistSnapshot(_ snapshot: SettingsSnapshot) throws {
        let data = try encoder.encode(snapshot)
        userDefaults.set(data, forKey: Self.snapshotDefaultsKey)
        try FileManager.default.createDirectory(at: applicationSupportDirectory, withIntermediateDirectories: true)
        try data.write(to: configFileURL, options: .atomic)
    }
}

/// Strictly isolated in-memory `UserDefaults` replacement for unit tests and self-test captures
/// so `cfprefsd` never persists temporary `.plist` files into `~/Library/Preferences`.
public final class InMemoryUserDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Any] = [:]

    public init() {
        super.init(suiteName: nil)!
    }

    public override func object(forKey defaultName: String) -> Any? {
        lock.withLock { storage[defaultName] }
    }

    public override func set(_ value: Any?, forKey defaultName: String) {
        _ = lock.withLock {
            if let value {
                storage[defaultName] = value
            } else {
                storage.removeValue(forKey: defaultName)
            }
        }
    }

    public override func set(_ value: Int, forKey defaultName: String) {
        set(NSNumber(value: value), forKey: defaultName)
    }

    public override func set(_ value: Float, forKey defaultName: String) {
        set(NSNumber(value: value), forKey: defaultName)
    }

    public override func set(_ value: Double, forKey defaultName: String) {
        set(NSNumber(value: value), forKey: defaultName)
    }

    public override func set(_ value: Bool, forKey defaultName: String) {
        set(NSNumber(value: value), forKey: defaultName)
    }

    public override func set(_ url: URL?, forKey defaultName: String) {
        set(url?.absoluteString, forKey: defaultName)
    }

    public override func removeObject(forKey defaultName: String) {
        lock.withLock {
            _ = storage.removeValue(forKey: defaultName)
        }
    }

    public override func data(forKey defaultName: String) -> Data? {
        object(forKey: defaultName) as? Data
    }

    public override func string(forKey defaultName: String) -> String? {
        object(forKey: defaultName) as? String
    }

    public override func stringArray(forKey defaultName: String) -> [String]? {
        object(forKey: defaultName) as? [String]
    }

    public override func array(forKey defaultName: String) -> [Any]? {
        object(forKey: defaultName) as? [Any]
    }

    public override func dictionary(forKey defaultName: String) -> [String: Any]? {
        object(forKey: defaultName) as? [String: Any]
    }

    public override func integer(forKey defaultName: String) -> Int {
        if let n = object(forKey: defaultName) as? NSNumber { return n.intValue }
        if let s = object(forKey: defaultName) as? String, let v = Int(s) { return v }
        return 0
    }

    public override func float(forKey defaultName: String) -> Float {
        if let n = object(forKey: defaultName) as? NSNumber { return n.floatValue }
        if let s = object(forKey: defaultName) as? String, let v = Float(s) { return v }
        return 0
    }

    public override func double(forKey defaultName: String) -> Double {
        if let n = object(forKey: defaultName) as? NSNumber { return n.doubleValue }
        if let s = object(forKey: defaultName) as? String, let v = Double(s) { return v }
        return 0
    }

    public override func bool(forKey defaultName: String) -> Bool {
        if let n = object(forKey: defaultName) as? NSNumber { return n.boolValue }
        if let s = object(forKey: defaultName) as? String {
            return (s as NSString).boolValue
        }
        return false
    }

    public override func url(forKey defaultName: String) -> URL? {
        if let u = object(forKey: defaultName) as? URL { return u }
        if let s = object(forKey: defaultName) as? String { return URL(string: s) }
        return nil
    }

    public override func dictionaryRepresentation() -> [String: Any] {
        lock.withLock { storage }
    }

    public override func removePersistentDomain(forName domainName: String) {
        lock.withLock { storage.removeAll() }
    }

    public override func synchronize() -> Bool {
        true
    }
}
