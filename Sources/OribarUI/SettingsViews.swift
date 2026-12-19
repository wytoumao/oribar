import AppKit
import Combine
import Foundation
import OribarCore
import SwiftUI
import UniformTypeIdentifiers

public enum SettingsTabID: String, CaseIterable, Identifiable, Sendable {
    case general
    case search
    case aliases
    case clipboard
    case snippets
    case extensions
    case appearance
    case about

    public var id: String { rawValue }

    public func title(language: String) -> String {
        switch self {
        case .general: return OribarL10n.pick(en: "General", zh: "通用", language: language)
        case .search: return OribarL10n.pick(en: "Search", zh: "搜索", language: language)
        case .aliases: return OribarL10n.pick(en: "Hotkeys", zh: "快捷键与别名", language: language)
        case .clipboard: return OribarL10n.pick(en: "Clipboard", zh: "剪贴板", language: language)
        case .snippets: return OribarL10n.pick(en: "Snippets", zh: "文本片段", language: language)
        case .extensions: return OribarL10n.pick(en: "Extensions", zh: "扩展", language: language)
        case .appearance: return OribarL10n.pick(en: "Appearance", zh: "外观", language: language)
        case .about: return OribarL10n.pick(en: "Usage & About", zh: "用量与授权", language: language)
        }
    }

    public var iconName: String {
        switch self {
        case .general: return "gearshape"
        case .search: return "magnifyingglass"
        case .aliases: return "character.cursor.ibeam"
        case .clipboard: return "doc.on.clipboard"
        case .snippets: return "scissors"
        case .extensions: return "puzzlepiece.extension"
        case .appearance: return "paintpalette"
        case .about: return "checkmark.seal"
        }
    }
}

// MARK: - Interactive Hotkey Recorder Pill

public struct HotkeyRecorderPill: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let descriptor: HotkeyDescriptor
    public let tokens: ThemeTokens
    public let language: String
    public let presets: [(String, HotkeyDescriptor)]?
    public let reservePresetSlot: Bool
    public let onChange: (HotkeyDescriptor) -> Void

    @UIState private var isRecording = false
    @UIState private var keyMonitor: Any?

    public static let launcherPresets: [(String, HotkeyDescriptor)] = [
        ("⌥ Space", HotkeyDescriptor(keyCode: 49, modifiers: .option)),
        ("⌘ Double-Tap", .doubleTap(.command)),
        ("⌥ Double-Tap", .doubleTap(.option)),
        ("⌃ Double-Tap", .doubleTap(.control)),
        ("Fn", .fnTap)
    ]

    public static let screenshotPresets: [(String, HotkeyDescriptor)] = [
        ("⇧⌘A", HotkeyDescriptor(keyCode: 0, modifiers: [.command, .shift])),
        ("⌃⌘A", HotkeyDescriptor(keyCode: 0, modifiers: [.command, .control])),
        ("⌥E", HotkeyDescriptor(keyCode: 14, modifiers: .option)),
        ("⇧⌘4", HotkeyDescriptor(keyCode: 21, modifiers: [.command, .shift]))
    ]

    public static let screenRecordPresets: [(String, HotkeyDescriptor)] = [
        ("⌥⇧R", HotkeyDescriptor(keyCode: 15, modifiers: [.option, .shift])),
        ("⇧⌘R", HotkeyDescriptor(keyCode: 15, modifiers: [.command, .shift])),
        ("⇧⌘5", HotkeyDescriptor(keyCode: 23, modifiers: [.command, .shift]))
    ]

    public static let dragShelfPresets: [(String, HotkeyDescriptor)] = [
        ("⇧⌘D", HotkeyDescriptor(keyCode: 2, modifiers: [.command, .shift])),
        ("⌥⇧D", HotkeyDescriptor(keyCode: 2, modifiers: [.option, .shift])),
        ("⌃⇧D", HotkeyDescriptor(keyCode: 2, modifiers: [.control, .shift]))
    ]

    public static let vaultPresets: [(String, HotkeyDescriptor)] = [
        ("⌥K", HotkeyDescriptor(keyCode: 40, modifiers: .option)),
        ("⇧⌘K", HotkeyDescriptor(keyCode: 40, modifiers: [.command, .shift])),
        ("⌥⇧V", HotkeyDescriptor(keyCode: 9, modifiers: [.option, .shift]))
    ]

    public init(
        descriptor: HotkeyDescriptor,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        presets: [(String, HotkeyDescriptor)]? = nil,
        reservePresetSlot: Bool = false,
        onChange: @escaping (HotkeyDescriptor) -> Void
    ) {
        self.descriptor = descriptor
        self.tokens = tokens
        self.language = language
        self.presets = presets
        self.reservePresetSlot = reservePresetSlot
        self.onChange = onChange
    }

    public var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording.toggle()
                if isRecording { startCapture() } else { stopCapture() }
            } label: {
                HStack(spacing: 6) {
                    if isRecording {
                        Text(OribarL10n.pick(en: "Press keys… (Esc)", zh: "按下快捷键… (Esc)", language: language))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(tokens.accent.swiftUIColor)
                    } else if let dt = descriptor.doubleTapModifier {
                        Text("⇧ ⌃ ⌥")
                            .font(.system(size: 11.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor.opacity(0.45))
                        Text("\(dt.symbol) Double-Tap")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(tokens.accent.swiftUIColor)
                    } else if descriptor.isFnKey {
                        Text("Fn")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(tokens.accent.swiftUIColor)
                    } else {
                        Text(descriptor.displayString)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(tokens.accent.swiftUIColor)
                    }
                    Spacer(minLength: 4)
                    if isRecording {
                        Button {
                            stopCapture()
                            isRecording = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .frame(width: 18, height: 18)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(width: 175, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isRecording ? tokens.accent.swiftUIColor : Color.clear, lineWidth: 2)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(
                en: "Click to record a new shortcut",
                zh: "点击后按下新快捷键组合即可修改",
                language: language
            ))

            if let presets, !presets.isEmpty {
                if isOffscreenSnapshot {
                    Image(systemName: "chevron.down.circle")
                        .font(.system(size: 13))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 20)
                } else {
                    Menu {
                        ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                            Button(preset.0) { onChange(preset.1) }
                        }
                    } label: {
                        Image(systemName: "chevron.down.circle")
                            .font(.system(size: 13))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 20)
                }
            } else if reservePresetSlot {
                Color.clear
                    .frame(width: 20, height: 1)
            }
        }
        .onDisappear { stopCapture() }
    }

    private func startCapture() {
        stopCapture()
        GlobalHotkeyManager.shared.setSuspended(true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = HotkeyModifiers(nsFlags: event.modifierFlags).subtracting(.function)
            let code = UInt32(event.keyCode)
            if code == 53 && mods.isEmpty {
                stopCapture()
                isRecording = false
                return nil
            }
            if mods.isEmpty && !HotkeyDescriptor.functionKeyCodes.contains(code) {
                return nil
            }
            let descriptor = HotkeyDescriptor(keyCode: code, modifiers: mods)
            stopCapture()
            isRecording = false
            onChange(descriptor)
            return nil
        }
    }

    private func stopCapture() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
            GlobalHotkeyManager.shared.setSuspended(false)
        }
    }
}

// MARK: - 8-Tab Settings Window View (760 × 560 pt)

public struct SettingsRootView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var settingsStore: SettingsStore
    @ObservedObject public var themeManager: ThemeManager
    @ObservedObject private var permissionMonitor = SystemPermissionMonitor.shared
    public let usageStats: [DailyUsageStat]
    public let usageMilestone: Int
    @UIState public var selectedTab: SettingsTabID
    @UIState public var selectedExtensionDetail: ExtensionSectionID = .gptAI
    @StateObject private var fallbackSnippetsVM = SnippetsViewModel()
    private let externalTabBinding: Binding<SettingsTabID>?

    public var onOpenSnippetsManager: (() -> Void)?
    public var onOpenVault: (() -> Void)?
    public var onImportOrisnp: (() -> Void)?
    public var onExportOrisnp: (() -> Void)?
    public var onExportConfig: (() -> Void)?
    public var onImportConfig: (() -> Void)?

    public struct FinderMenuActionState: Identifiable, Codable, Hashable {
        public var id: String { name }
        public var name: String
        public var isCollapsed: Bool
        public var isEnabled: Bool

        public init(name: String, isCollapsed: Bool, isEnabled: Bool) {
            self.name = name
            self.isCollapsed = isCollapsed
            self.isEnabled = isEnabled
        }
    }

    @UIState private var finderActionStates: [String: [FinderMenuActionState]] = Self.defaultFinderActionStates
    @UIState private var hasLoadedFinderActionStates = false
    @UIState private var hoveredTab: SettingsTabID?
    @UIState private var hoveredSearchSubTab: Int?
    @UIState private var hoveredExtension: ExtensionSectionID?
    @UIState private var showResetDefaultsConfirmation = false
    @UIState private var resetDefaultsStatus: String?
    @UIState private var resetDefaultsFailed = false
    @UIState private var newIgnoredBundleID = ""

    private static let finderStatesKey = "oribar.settings.finderMenuStates"
    private static let defaultFinderActionStates: [String: [FinderMenuActionState]] = [
        "Oribar Actions": [
            FinderMenuActionState(name: "Annotate Image", isCollapsed: true, isEnabled: true),
            FinderMenuActionState(name: "Search Folder", isCollapsed: true, isEnabled: true)
        ],
        "Finder Actions": [
            FinderMenuActionState(name: "Copy Full Path", isCollapsed: true, isEnabled: true),
            FinderMenuActionState(name: "Open in Terminal", isCollapsed: true, isEnabled: true),
            FinderMenuActionState(name: "Hide File", isCollapsed: true, isEnabled: true),
            FinderMenuActionState(name: "Shred Delete", isCollapsed: true, isEnabled: true)
        ],
        "New File Templates": [
            FinderMenuActionState(name: "Untitled.txt", isCollapsed: true, isEnabled: true),
            FinderMenuActionState(name: "Untitled.docx", isCollapsed: true, isEnabled: true),
            FinderMenuActionState(name: "Untitled.xlsx", isCollapsed: true, isEnabled: true)
        ]
    ]

    private static func loadFinderActionStates() -> [String: [FinderMenuActionState]] {
        guard let data = UserDefaults.standard.data(forKey: finderStatesKey),
              let decoded = try? JSONDecoder().decode([String: [FinderMenuActionState]].self, from: data) else {
            return defaultFinderActionStates
        }
        return decoded
    }

    private func persistFinderActionStates() {
        if let data = try? JSONEncoder().encode(finderActionStates) {
            UserDefaults.standard.set(data, forKey: Self.finderStatesKey)
        }
    }

    public enum ExtensionSectionID: String, CaseIterable, Identifiable {
        case vault = "Local Vault"
        case gptAI = "GPT AI"
        case translateOCR = "Translate & OCR"
        case screenshot = "Screenshot"
        case directLinks = "Direct Links"
        case systemCommands = "System Commands"
        case windowManagement = "Window Management"
        case finderMenu = "Finder Context Menu"
        case dragShelf = "Drag Shelf"

        public var id: String { rawValue }

        public var icon: String {
            switch self {
            case .vault: return "lock.shield.fill"
            case .gptAI: return "sparkles"
            case .translateOCR: return "character.book.closed"
            case .screenshot: return "camera.viewfinder"
            case .directLinks: return "globe"
            case .systemCommands: return "moon.circle.fill"
            case .windowManagement: return "macwindow.on.rectangle"
            case .finderMenu: return "face.smiling"
            case .dragShelf: return "tray.and.arrow.down"
            }
        }

        public func localizedTitle(language: String) -> String {
            switch self {
            case .vault: return OribarL10n.pick(en: "Local Vault", zh: "本地加密保险库", language: language)
            case .gptAI: return "GPT AI"
            case .translateOCR: return OribarL10n.pick(en: "Translate & OCR", zh: "翻译与 OCR", language: language)
            case .screenshot: return OribarL10n.pick(en: "Screenshot", zh: "截图", language: language)
            case .directLinks: return OribarL10n.pick(en: "Direct Links", zh: "网页直达", language: language)
            case .systemCommands: return OribarL10n.pick(en: "System Commands", zh: "系统命令", language: language)
            case .windowManagement: return OribarL10n.pick(en: "Window Management", zh: "窗口管理", language: language)
            case .finderMenu: return OribarL10n.pick(en: "Finder Context Menu", zh: "「访达」右键菜单", language: language)
            case .dragShelf: return OribarL10n.pick(en: "Drag Shelf", zh: "拖放架", language: language)
            }
        }
    }

    public init(
        settingsStore: SettingsStore = .shared,
        themeManager: ThemeManager = .shared,
        initialTab: SettingsTabID = .appearance,
        initialExtensionDetail: ExtensionSectionID = .vault,
        usageStats: [DailyUsageStat] = [],
        usageMilestone: Int = 100,
        onOpenSnippetsManager: (() -> Void)? = nil,
        onOpenVault: (() -> Void)? = nil,
        onImportOrisnp: (() -> Void)? = nil,
        onExportOrisnp: (() -> Void)? = nil,
        onExportConfig: (() -> Void)? = nil,
        onImportConfig: (() -> Void)? = nil
    ) {
        self.settingsStore = settingsStore
        self.themeManager = themeManager
        self._selectedTab = UIState(initialValue: initialTab)
        self._selectedExtensionDetail = UIState(initialValue: initialExtensionDetail)
        self.externalTabBinding = nil
        self.usageStats = usageStats
        self.usageMilestone = usageMilestone
        self.onOpenSnippetsManager = onOpenSnippetsManager
        self.onOpenVault = onOpenVault
        self.onImportOrisnp = onImportOrisnp
        self.onExportOrisnp = onExportOrisnp
        self.onExportConfig = onExportConfig
        self.onImportConfig = onImportConfig
    }

    internal init(
        settingsStore: SettingsStore,
        themeManager: ThemeManager,
        selectedTabBinding: Binding<SettingsTabID>,
        usageStats: [DailyUsageStat] = [],
        usageMilestone: Int = 100,
        onOpenSnippetsManager: (() -> Void)? = nil,
        onOpenVault: (() -> Void)? = nil,
        onImportOrisnp: (() -> Void)? = nil,
        onExportOrisnp: (() -> Void)? = nil,
        onExportConfig: (() -> Void)? = nil,
        onImportConfig: (() -> Void)? = nil
    ) {
        self.settingsStore = settingsStore
        self.themeManager = themeManager
        self._selectedTab = UIState(initialValue: selectedTabBinding.wrappedValue)
        self._selectedExtensionDetail = UIState(initialValue: .vault)
        self.externalTabBinding = selectedTabBinding
        self.usageStats = usageStats
        self.usageMilestone = usageMilestone
        self.onOpenSnippetsManager = onOpenSnippetsManager
        self.onOpenVault = onOpenVault
        self.onImportOrisnp = onImportOrisnp
        self.onExportOrisnp = onExportOrisnp
        self.onExportConfig = onExportConfig
        self.onImportConfig = onImportConfig
    }

    private var snap: SettingsSnapshot { settingsStore.snapshot }
    private var tokens: ThemeTokens { themeManager.tokens }
    private var lang: String { snap.preferredLanguage }
    private var activeTab: SettingsTabID { externalTabBinding?.wrappedValue ?? selectedTab }

    public var body: some View {
        VStack(spacing: 0) {
            // macOS Preferences Toolbar
            VStack(spacing: 6) {
                Text(OribarL10n.pick(en: "Settings", zh: "设置", language: lang))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .padding(.top, 8)

                HStack(spacing: 4) {
                    ForEach(SettingsTabID.allCases) { tab in
                        let active = (activeTab == tab)
                        let hovered = (hoveredTab == tab && !isOffscreenSnapshot)
                        Button {
                            if let ext = externalTabBinding {
                                ext.wrappedValue = tab
                            } else {
                                selectedTab = tab
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.iconName)
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundColor(active ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                                    .frame(height: 22)
                                Text(tab.title(language: lang))
                                    .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                                    .lineLimit(1)
                            }
                            .frame(width: 82, height: 50)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(
                                        active
                                            ? tokens.primaryText.swiftUIColor.opacity(0.08)
                                            : (hovered ? tokens.primaryText.swiftUIColor.opacity(0.05) : Color.clear)
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { isHover in
                            hoveredTab = isHover ? tab : (hoveredTab == tab ? nil : hoveredTab)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity)
            .background(tokens.searchBarBackground.swiftUIColor.opacity(0.92))

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            Group {
                switch activeTab {
                case .general: generalTab
                case .search: searchTab
                case .aliases: aliasesTab
                case .clipboard: clipboardTab
                case .snippets: snippetsTab
                case .extensions: extensionsTab
                case .appearance: appearanceTab
                case .about: aboutAndUsageTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tokens.isDark ? Color(hex: "#232325") : Color(hex: "#F6F6F6"))
        }
        .frame(width: SecondaryPanelGeometry.settingsSize.width, height: SecondaryPanelGeometry.settingsSize.height)
        .environment(\.colorScheme, tokens.isDark ? .dark : .light)
        .onAppear {
            if !isOffscreenSnapshot {
                permissionMonitor.refreshAsync()
                if !hasLoadedFinderActionStates {
                    hasLoadedFinderActionStates = true
                    finderActionStates = Self.loadFinderActionStates()
                }
            }
        }
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        OribarScrollArea {
            VStack(alignment: .leading, spacing: 18) {
                settingRow(OribarL10n.pick(en: "Launch Hotkey:", zh: "启动快捷键:", language: lang)) {
                    HotkeyRecorderPill(
                        descriptor: snap.launchHotkey,
                        tokens: tokens,
                        language: lang,
                        presets: HotkeyRecorderPill.launcherPresets
                    ) { newKey in
                        settingsStore.update { $0.launchHotkey = newKey }
                    }
                }
                settingRow(OribarL10n.pick(en: "Screenshot Hotkey:", zh: "截图快捷键:", language: lang)) {
                    HStack(spacing: 10) {
                        HotkeyRecorderPill(
                            descriptor: snap.screenshotHotkey,
                            tokens: tokens,
                            language: lang,
                            presets: HotkeyRecorderPill.screenshotPresets
                        ) { newKey in
                            settingsStore.update { $0.screenshotHotkey = newKey }
                        }
                        OribarPillButton(OribarL10n.pick(en: "All Hotkeys →", zh: "全部快捷键 →", language: lang)) {
                            if let ext = externalTabBinding {
                                ext.wrappedValue = .aliases
                            } else {
                                selectedTab = .aliases
                            }
                        }
                    }
                }
                settingRow(OribarL10n.pick(en: "Launch at Login:", zh: "开机启动:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.launchAtLogin), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Permissions:", zh: "系统权限:", language: lang)) {
                    HStack(spacing: 8) {
                        permissionPill(
                            OribarL10n.pick(en: "Accessibility", zh: "辅助功能", language: lang),
                            granted: permissionMonitor.accessibilityGranted,
                            settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                        )
                        permissionPill(
                            OribarL10n.pick(en: "Screen Recording", zh: "屏幕录制", language: lang),
                            granted: permissionMonitor.screenRecordingGranted,
                            settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                        )
                        permissionPill(
                            OribarL10n.pick(en: "Full Disk Access", zh: "完全磁盘访问", language: lang),
                            granted: permissionMonitor.fullDiskAccessGranted,
                            settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
                        )
                        Button {
                            permissionMonitor.refreshAsync(force: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                settingRow(OribarL10n.pick(en: "Force English IME:", zh: "自动切换英文输入法:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.forceEnglishInput), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Hide Menubar Icon:", zh: "隐藏菜单栏图标:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.hideMenubarIcon), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Alignment Drag Guides:", zh: "窗口拖拽对齐参考线:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.showDragGuides), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Retain Query (sec):", zh: "保留搜索内容 (秒):", language: lang)) {
                    let unit = OribarL10n.pick(en: "s", zh: "秒", language: lang)
                    let options = [0, 10, 20, 30, 60].map { "\($0) \(unit)" }
                    OribarDropdownPill(selectedTitle: "\(snap.retainQuerySeconds) \(unit)", options: options, tokens: tokens) { picked in
                        let digits = picked.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                        let val = Int(digits) ?? 20
                        settingsStore.update { $0.retainQuerySeconds = val }
                    }
                    .frame(width: 120)
                }
                settingRow(OribarL10n.pick(en: "Auto-Grab Clipboard:", zh: "自动抓取剪贴板:", language: lang)) {
                    let unit = OribarL10n.pick(en: "s", zh: "秒", language: lang)
                    let options = [0, 3, 5, 10].map { "\($0) \(unit)" }
                    OribarDropdownPill(selectedTitle: "\(snap.autoGrabClipboardSeconds) \(unit)", options: options, tokens: tokens) { picked in
                        let digits = picked.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                        let val = Int(digits) ?? 3
                        settingsStore.update { $0.autoGrabClipboardSeconds = val }
                    }
                    .frame(width: 120)
                }
                settingRow(OribarL10n.pick(en: "Language:", zh: "界面语言:", language: lang)) {
                    OribarDropdownPill(selectedTitle: snap.preferredLanguage == "zh-Hans" ? "简体中文" : "English", options: ["English", "简体中文"], tokens: tokens) { picked in
                        settingsStore.update { $0.preferredLanguage = (picked == "简体中文" ? "zh-Hans" : "en") }
                    }
                    .frame(width: 150)
                }
                settingRow(OribarL10n.pick(en: "Config Backup (.oriconfs):", zh: "配置导出与导入 (.oriconfs):", language: lang)) {
                    HStack(spacing: 8) {
                        OribarPillButton(OribarL10n.pick(en: "Export .oriconfs", zh: "导出 .oriconfs", language: lang)) { onExportConfig?() }
                        OribarPillButton(OribarL10n.pick(en: "Import .oriconfs", zh: "导入 .oriconfs", language: lang)) { onImportConfig?() }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Tab 2: Search Scope & Exclusions

    @UIState private var searchSubTab = 2 // 0=Docs, 1=Apps, 2=Exclusions

    private var searchTab: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(OribarL10n.pick(en: "Search Settings", zh: "搜索设置", language: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 14)

                sidebarChoice(0, icon: "doc.text.magnifyingglass", color: .orange, title: OribarL10n.pick(en: "Document Search", zh: "文档搜索", language: lang))
                sidebarChoice(1, icon: "app.badge", color: .blue, title: OribarL10n.pick(en: "App Search", zh: "应用搜索", language: lang))

                Text(OribarL10n.pick(en: "Privacy Settings", zh: "隐私设置", language: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)

                sidebarChoice(2, icon: "line.3.horizontal.decrease.circle.fill", color: .gray, title: OribarL10n.pick(en: "Search Exclusions", zh: "文档搜索排除", language: lang))
                Spacer()
            }
            .frame(width: 196)
            .background(tokens.isDark ? Color(hex: "#2B2B2E") : Color(hex: "#ECECEC"))

            Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)

            OribarScrollArea {
                VStack(alignment: .leading, spacing: 14) {
                    if searchSubTab == 0 {
                        let modeTitle: (SearchMode) -> String = { mode in
                            switch mode {
                            case .appsFirst: return OribarL10n.pick(en: "Apps First", zh: "应用优先", language: lang)
                            case .docsFirst: return OribarL10n.pick(en: "Documents First", zh: "文档优先", language: lang)
                            case .hybrid: return OribarL10n.pick(en: "Hybrid", zh: "混合模式", language: lang)
                            }
                        }
                        settingRow(OribarL10n.pick(en: "Default Search Mode:", zh: "默认搜索模式:", language: lang)) {
                            OribarDropdownPill(
                                selectedTitle: modeTitle(snap.searchMode),
                                options: SearchMode.allCases.map(modeTitle),
                                tokens: tokens
                            ) { picked in
                                if let m = SearchMode.allCases.first(where: { modeTitle($0) == picked }) {
                                    settingsStore.update { $0.searchMode = m }
                                }
                            }
                            .frame(width: 160)
                        }
                        settingRow(OribarL10n.pick(en: "Max Results:", zh: "最大结果数:", language: lang)) {
                            OribarDropdownPill(selectedTitle: "\(snap.maxSearchResults)", options: ["100", "200", "300"], tokens: tokens) { picked in
                                settingsStore.update { $0.maxSearchResults = Int(picked) ?? 100 }
                            }
                            .frame(width: 110)
                        }
                        settingRow(OribarL10n.pick(en: "Bookmark Direct Search:", zh: "书签直达搜索:", language: lang)) {
                            OribarSwitchToggle(isOn: binding(\.bookmarkDirectSearchEnabled), tint: tokens.accent.swiftUIColor)
                        }
                        settingRow(OribarL10n.pick(en: "Open Tab Direct Search:", zh: "浏览器标签直达搜索:", language: lang)) {
                            OribarSwitchToggle(isOn: binding(\.openTabDirectSearchEnabled), tint: tokens.accent.swiftUIColor)
                        }
                        Text(OribarL10n.pick(en: "Indexed File Scopes", zh: "已索引文件目录", language: lang))
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(snap.fileSearchPaths, id: \.self) { path in
                            scopePillRow(icon: "folder.fill", text: path)
                        }
                    } else if searchSubTab == 1 {
                        settingRow(OribarL10n.pick(en: "Fuzzy App Search:", zh: "应用模糊拼音搜索:", language: lang)) {
                            OribarSwitchToggle(isOn: binding(\.fuzzyAppSearch), tint: tokens.accent.swiftUIColor)
                        }
                        Text(OribarL10n.pick(
                            en: "Application Search Paths (\(snap.appSearchPaths.count))",
                            zh: "应用搜索目录 (\(snap.appSearchPaths.count))",
                            language: lang
                        ))
                        .font(.system(size: 12, weight: .semibold))
                        ForEach(snap.appSearchPaths, id: \.self) { path in
                            scopePillRow(icon: "app.dashed", text: path)
                        }
                    } else {
                        Text(OribarL10n.pick(en: "Search Exclusions", zh: "搜索排除", language: lang))
                            .font(.system(size: 14, weight: .semibold))

                        exclusionGroupCard(
                            title: OribarL10n.pick(en: "Exclude by Path", zh: "按路径排除", language: lang),
                            items: snap.exclusionPaths.isEmpty ? ["~/Documents/Tencent Files"] : snap.exclusionPaths,
                            icon: "folder.fill"
                        )
                        exclusionGroupCard(
                            title: OribarL10n.pick(en: "Exclude by Suffix", zh: "按后缀排除", language: lang),
                            items: snap.excludedSuffixes,
                            icon: "doc.fill"
                        )
                        exclusionGroupCard(
                            title: OribarL10n.pick(en: "Exclude by Folder Name", zh: "按文件夹名称排除", language: lang),
                            items: snap.excludedFolderNames,
                            icon: "folder.fill"
                        )
                    }
                }
                .padding(18)
            }
        }
    }

    private func sidebarChoice(_ id: Int, icon: String, color: Color, title: String) -> some View {
        let active = searchSubTab == id
        let hovered = (hoveredSearchSubTab == id && !isOffscreenSnapshot)
        return Button { searchSubTab = id } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5).fill(color).frame(width: 20, height: 20)
                    .overlay(Image(systemName: icon).font(.system(size: 11)).foregroundColor(.white))
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? .white : tokens.primaryText.swiftUIColor)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? tokens.accent.swiftUIColor : (hovered ? tokens.primaryText.swiftUIColor.opacity(0.06) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
        .onHover { isHover in
            hoveredSearchSubTab = isHover ? id : (hoveredSearchSubTab == id ? nil : hoveredSearchSubTab)
        }
    }

    private func scopePillRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(Color(hex: "#3DA5F4"))
            Text(text).font(.system(size: 12, design: .monospaced))
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
    }

    private func exclusionGroupCard(title: String, items: [String], icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                Text("\(title) (\(items.count))")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)))

            ForEach(items, id: \.self) { item in
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundColor(Color(hex: "#3DA5F4"))
                    Text(item).font(.system(size: 12.5))
                    Spacer()
                    Image(systemName: "trash").foregroundColor(.secondary).font(.system(size: 12))
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
            }
        }
    }

    // MARK: - Tab 3: Aliases & Hotkeys

    @UIState private var aliasQuery = ""

    private var aliasesTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                OribarTextField(OribarL10n.pick(en: "Search apps, extensions, files, folders & aliases…", zh: "搜索应用、扩展、文档、文件夹与别名…", language: lang), text: $aliasQuery, font: .system(size: 13.5), foregroundColor: tokens.primaryText.swiftUIColor)
                Button {
                    settingsStore.update {
                        $0.aliases.append(CustomAliasConfig(targetItemID: "/System/Applications/Notes.app", displayName: "Notes", alias: "bwl"))
                    }
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(tokens.cardBackground.swiftUIColor.opacity(0.5))

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack {
                Text(OribarL10n.pick(en: "Name", zh: "名称", language: lang)).frame(width: 170, alignment: .leading)
                Text(OribarL10n.pick(en: "Category", zh: "类别", language: lang)).frame(width: 90, alignment: .leading)
                Text(OribarL10n.pick(en: "Alias", zh: "别名", language: lang)).frame(width: 90, alignment: .leading)
                Text(OribarL10n.pick(en: "Open/Run", zh: "打开/执行", language: lang)).frame(width: 120, alignment: .leading)
                Text(OribarL10n.pick(en: "Enter Ext", zh: "进入扩展", language: lang)).frame(width: 120, alignment: .leading)
                Spacer()
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 18)
            .frame(height: 30)

            OribarScrollArea {
                VStack(alignment: .leading, spacing: 10) {
                    let queryFilter = aliasQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

                    Text("⌄  \(OribarL10n.pick(en: "Global Feature Hotkeys", zh: "全局功能快捷键", language: lang))")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)))
                        .padding(.horizontal, 14)

                    VStack(spacing: 6) {
                        globalHotkeyRow(
                            icon: "magnifyingglass",
                            en: "Launch Search",
                            zh: "搜索启动",
                            descriptor: snap.launchHotkey,
                            presets: HotkeyRecorderPill.launcherPresets,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.launchHotkey = hk } }

                        globalHotkeyRow(
                            icon: "camera.viewfinder",
                            en: "Screenshot & Annotate",
                            zh: "截图与标注",
                            descriptor: snap.screenshotHotkey,
                            presets: HotkeyRecorderPill.screenshotPresets,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.screenshotHotkey = hk } }

                        globalHotkeyRow(
                            icon: "record.circle",
                            en: "Screen Recording",
                            zh: "屏幕录制 / 录屏",
                            descriptor: snap.screenRecordHotkey,
                            presets: HotkeyRecorderPill.screenRecordPresets,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.screenRecordHotkey = hk } }

                        globalHotkeyRow(
                            icon: "tray.and.arrow.down",
                            en: "Toggle Drag Shelf",
                            zh: "开关拖放暂存架",
                            descriptor: snap.dragShelfHotkey,
                            presets: HotkeyRecorderPill.dragShelfPresets,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.dragShelfHotkey = hk } }

                        globalHotkeyRow(
                            icon: "doc.on.clipboard",
                            en: "Clipboard History",
                            zh: "剪贴板历史",
                            descriptor: snap.clipboardHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.clipboardHotkey = hk } }

                        globalHotkeyRow(
                            icon: "text.viewfinder",
                            en: "OCR / QR",
                            zh: "文本识别 OCR",
                            descriptor: snap.ocrHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.ocrHotkey = hk } }

                        globalHotkeyRow(
                            icon: "character.textbox",
                            en: "Screenshot Translate",
                            zh: "截图翻译",
                            descriptor: snap.screenshotTranslateHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.screenshotTranslateHotkey = hk } }

                        globalHotkeyRow(
                            icon: "character.book.closed",
                            en: "Input Translate",
                            zh: "输入速译",
                            descriptor: snap.translateHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.translateHotkey = hk } }

                        globalHotkeyRow(
                            icon: "scissors",
                            en: "New Snippet",
                            zh: "新建文本片段",
                            descriptor: snap.snippetHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.snippetHotkey = hk } }

                        globalHotkeyRow(
                            icon: "sparkles",
                            en: "GPT AI Chat",
                            zh: "AI 对话",
                            descriptor: snap.gptAIHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.gptAIHotkey = hk } }

                        globalHotkeyRow(
                            icon: "note.text",
                            en: "Quick Notes",
                            zh: "快捷笔记",
                            descriptor: snap.quickNoteHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.quickNoteHotkey = hk } }

                        globalHotkeyRow(
                            icon: "lock.shield.fill",
                            en: "Local Vault",
                            zh: "本地加密保险库",
                            descriptor: snap.vaultHotkey,
                            presets: HotkeyRecorderPill.vaultPresets,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.vaultHotkey = hk } }

                        globalHotkeyRow(
                            icon: "menubar.rectangle",
                            en: "App Menu Search",
                            zh: "应用菜单搜索",
                            descriptor: snap.menuSearchHotkey,
                            queryFilter: queryFilter
                        ) { hk in settingsStore.update { $0.menuSearchHotkey = hk } }
                    }
                    .padding(.bottom, 6)

                    let groupSpecs: [(id: String, en: String, zh: String)] = [
                        ("Custom", "Custom", "自定义别名"),
                        ("Extensions", "Extensions", "扩展功能"),
                        ("System Commands", "System Commands", "系统命令"),
                        ("Direct Links", "Direct Links", "网页直达"),
                        ("Utilities", "Utilities", "实用工具")
                    ]
                    ForEach(groupSpecs, id: \.id) { grp in
                        Text("⌄  \(OribarL10n.pick(en: grp.en, zh: grp.zh, language: lang))")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 6).fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)))
                            .padding(.horizontal, 14)

                        if grp.id == "Custom" {
                            let allRows = snap.aliases.isEmpty
                                ? [
                                    CustomAliasConfig(targetItemID: "~/Desktop", displayName: OribarL10n.pick(en: "Desktop", zh: "桌面", language: lang), alias: "zm"),
                                    CustomAliasConfig(targetItemID: "/System/Applications/Notes.app", displayName: OribarL10n.pick(en: "Notes", zh: "备忘录", language: lang), alias: "bwl")
                                ]
                                : snap.aliases
                            let rows = queryFilter.isEmpty
                                ? allRows
                                : allRows.filter {
                                    $0.displayName.lowercased().contains(queryFilter)
                                        || $0.alias.lowercased().contains(queryFilter)
                                        || $0.targetItemID.lowercased().contains(queryFilter)
                                }
                            ForEach(rows) { row in
                                HStack {
                                    Label(row.displayName, systemImage: "folder.fill").frame(width: 170, alignment: .leading)
                                    Text(row.targetItemID.hasSuffix(".app")
                                         ? OribarL10n.pick(en: "App", zh: "应用", language: lang)
                                         : OribarL10n.pick(en: "Folder", zh: "文件夹", language: lang))
                                        .foregroundColor(.secondary).frame(width: 90, alignment: .leading)
                                    Text(row.alias).font(.system(size: 12, design: .monospaced)).frame(width: 90, alignment: .leading)
                                    Text(row.openHotkey?.displayString ?? OribarL10n.pick(en: "Hotkey", zh: "快捷键", language: lang))
                                        .foregroundColor(.secondary).frame(width: 120, alignment: .leading)
                                    Text(row.enterExtensionHotkey?.displayString ?? OribarL10n.pick(en: "Hotkey", zh: "快捷键", language: lang))
                                        .foregroundColor(.secondary).frame(width: 120, alignment: .leading)
                                    Spacer()
                                    Button {
                                        settingsStore.update { $0.aliases.removeAll { $0.id == row.id } }
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundColor(.secondary)
                                            .frame(width: 24, height: 24)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 22)
                                .frame(height: 32)
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Tab 4: Clipboard

    private var clipboardTab: some View {
        OribarScrollArea {
            VStack(alignment: .leading, spacing: 16) {
                settingRow(OribarL10n.pick(en: "Clipboard Hotkey:", zh: "剪贴板快捷键:", language: lang)) {
                    HotkeyRecorderPill(descriptor: snap.clipboardHotkey, tokens: tokens, language: lang) { hk in
                        settingsStore.update { $0.clipboardHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Default View Mode:", zh: "默认视图:", language: lang)) {
                    OribarDropdownPill(
                        selectedTitle: snap.clipboardViewMode.localizedTitle(language: lang),
                        options: ClipboardViewMode.allCases.map { $0.localizedTitle(language: lang) },
                        tokens: tokens
                    ) { picked in
                        if let m = ClipboardViewMode.allCases.first(where: { $0.localizedTitle(language: lang) == picked }) {
                            settingsStore.update { $0.clipboardViewMode = m }
                        }
                    }
                    .frame(width: 170)
                }
                settingRow(OribarL10n.pick(en: "Capacity Limit:", zh: "保存上限:", language: lang)) {
                    let unlimitedTitle = OribarL10n.pick(en: "Unlimited", zh: "无限制", language: lang)
                    let currentCap = snap.clipboardCapacity >= 100_000 ? unlimitedTitle : "\(snap.clipboardCapacity)"
                    OribarDropdownPill(selectedTitle: currentCap, options: ["500", "1000", "2000", unlimitedTitle], tokens: tokens) { picked in
                        settingsStore.update { $0.clipboardCapacity = (picked == unlimitedTitle ? 100_000 : (Int(picked) ?? 500)) }
                    }
                    .frame(width: 130)
                }
                settingRow(OribarL10n.pick(en: "Retention Days:", zh: "保留天数:", language: lang)) {
                    Text(OribarL10n.isChinese(lang) ? "\(snap.clipboardRetentionDays) 天" : "\(snap.clipboardRetentionDays) days")
                        .font(.system(size: 12.5, weight: .medium))
                }
                settingRow(OribarL10n.pick(en: "Default Paste Plain Text:", zh: "默认粘贴纯文本:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.clipboardDefaultPlainText), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Preserve Filter:", zh: "保留筛选:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.clipboardPreserveFilter), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Single-Click Paste:", zh: "单击直接粘贴:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.clipboardSingleClickPaste), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Ignored Apps:", zh: "忽略的应用:", language: lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            OribarTextField(
                                OribarL10n.pick(en: "Bundle ID (e.g. com.example.app)", zh: "应用 Bundle ID（如 com.example.app）", language: lang),
                                text: $newIgnoredBundleID,
                                font: .system(size: 11.5, design: .monospaced),
                                foregroundColor: tokens.primaryText.swiftUIColor,
                                isRoundedBorder: true
                            )
                            .frame(width: 210)
                            OribarPillButton(OribarL10n.pick(en: "Add", zh: "添加", language: lang), isProminent: true, tint: tokens.accent.swiftUIColor) {
                                addIgnoredBundleID(newIgnoredBundleID)
                            }
                            OribarPillButton(OribarL10n.pick(en: "Choose App…", zh: "选择应用…", language: lang)) {
                                presentIgnoredAppPicker()
                            }
                        }

                        if snap.clipboardIgnoredBundleIDs.isEmpty {
                            Text(OribarL10n.pick(en: "No ignored apps", zh: "暂无忽略应用", language: lang))
                                .font(.system(size: 11.5))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(snap.clipboardIgnoredBundleIDs, id: \.self) { bid in
                                    HStack(spacing: 6) {
                                        Text(bid)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundColor(tokens.primaryText.swiftUIColor)
                                        Spacer(minLength: 4)
                                        Button {
                                            settingsStore.update { $0.clipboardIgnoredBundleIDs.removeAll { $0 == bid } }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 11.5))
                                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(OribarL10n.pick(en: "Remove Ignored App \(bid)", zh: "移除忽略应用 \(bid)", language: lang))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(tokens.cardBackground.swiftUIColor))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Tab 5: Snippets

    private var snippetsTab: some View {
        OribarScrollArea {
            VStack(alignment: .leading, spacing: 18) {
                settingRow(OribarL10n.pick(en: "New Snippet Hotkey:", zh: "新建片段快捷键:", language: lang)) {
                    HotkeyRecorderPill(descriptor: snap.snippetHotkey, tokens: tokens, language: lang) { hk in
                        settingsStore.update { $0.snippetHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Snippet Manager:", zh: "片段管理器:", language: lang)) {
                    OribarPillButton(OribarL10n.pick(en: "Open Snippets Window", zh: "打开片段管理器", language: lang), isProminent: true, tint: tokens.accent.swiftUIColor) {
                        onOpenSnippetsManager?()
                    }
                }
                settingRow(OribarL10n.pick(en: "Portable Format:", zh: "便携导出 (.orisnp):", language: lang)) {
                    HStack(spacing: 8) {
                        OribarPillButton(OribarL10n.pick(en: "Import .orisnp", zh: "导入 .orisnp", language: lang)) {
                            if let onImportOrisnp {
                                onImportOrisnp()
                            } else {
                                fallbackSnippetsVM.presentImportOrisnpPanel()
                            }
                        }
                        OribarPillButton(OribarL10n.pick(en: "Export .orisnp", zh: "导出 .orisnp", language: lang)) {
                            if let onExportOrisnp {
                                onExportOrisnp()
                            } else {
                                fallbackSnippetsVM.presentExportOrisnpPanel()
                            }
                        }
                    }
                }
                settingRow(OribarL10n.pick(en: "Placeholder Tokens:", zh: "动态占位符:", language: lang)) {
                    Text("{input} · {multiline} · {dropdown} · {checkbox} · {cursor} · {clipboard} · {date} · {time}")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: 380, alignment: .leading)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Tab 6: Extensions (GPT AI, Translate/OCR, Screenshot, Direct Links, System Cmds, Window Mgmt, Finder Menu, Drag Shelf)

    private var extensionsTab: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(OribarL10n.pick(en: "Search Extensions", zh: "搜索扩展", language: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)

                ForEach(ExtensionSectionID.allCases) { sec in
                    let active = (selectedExtensionDetail == sec)
                    let hovered = (hoveredExtension == sec && !isOffscreenSnapshot)
                    Button { selectedExtensionDetail = sec } label: {
                        HStack(spacing: 8) {
                            Image(systemName: sec.icon)
                                .font(.system(size: 12))
                                .foregroundColor(active ? .white : tokens.accent.swiftUIColor)
                                .frame(width: 20)
                            Text(sec.localizedTitle(language: lang))
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                .foregroundColor(active ? .white : tokens.primaryText.swiftUIColor)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(active ? Color(hex: "#8E44AD") : (hovered ? tokens.primaryText.swiftUIColor.opacity(0.06) : Color.clear))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                    .onHover { isHover in
                        hoveredExtension = isHover ? sec : (hoveredExtension == sec ? nil : hoveredExtension)
                    }
                }
                Spacer()
            }
            .frame(width: 196)
            .background(tokens.isDark ? Color(hex: "#2B2B2E") : Color(hex: "#ECECEC"))

            Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)

            OribarScrollArea {
                extensionDetailContent
                    .padding(18)
            }
        }
    }

    @ViewBuilder
    private var extensionDetailContent: some View {
        switch selectedExtensionDetail {
        case .vault:
            VStack(alignment: .leading, spacing: 14) {
                Text(OribarL10n.pick(en: "Local Encrypted Vault (AES-256-GCM)", zh: "本地加密保险库（AES-256-GCM）", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                settingRow(OribarL10n.pick(en: "Vault Hotkey:", zh: "保险库快捷键:", language: lang)) {
                    HotkeyRecorderPill(
                        descriptor: snap.vaultHotkey,
                        tokens: tokens,
                        language: lang,
                        presets: HotkeyRecorderPill.vaultPresets
                    ) { hk in
                        settingsStore.update { $0.vaultHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Idle Auto-Lock:", zh: "闲置自动锁定:", language: lang)) {
                    let choices: [(Int, String)] = [
                        (1, OribarL10n.pick(en: "1 minute", zh: "1 分钟", language: lang)),
                        (5, OribarL10n.pick(en: "5 minutes", zh: "5 分钟", language: lang)),
                        (15, OribarL10n.pick(en: "15 minutes", zh: "15 分钟", language: lang)),
                        (30, OribarL10n.pick(en: "30 minutes", zh: "30 分钟", language: lang)),
                        (60, OribarL10n.pick(en: "60 minutes", zh: "60 分钟", language: lang)),
                        (0, OribarL10n.pick(en: "Never", zh: "从不", language: lang))
                    ]
                    let current = choices.first(where: { $0.0 == snap.vaultAutoLockMinutes })?.1 ?? "\(snap.vaultAutoLockMinutes) min"
                    OribarDropdownPill(selectedTitle: current, options: choices.map(\.1), tokens: tokens) { picked in
                        if let match = choices.first(where: { $0.1 == picked }) {
                            settingsStore.update { $0.vaultAutoLockMinutes = match.0 }
                        }
                    }
                    .frame(width: 150)
                }
                settingRow(OribarL10n.pick(en: "Clipboard Auto-Clear:", zh: "密文剪贴板自动清除:", language: lang)) {
                    let choices: [(Int, String)] = [
                        (15, OribarL10n.pick(en: "15 seconds", zh: "15 秒", language: lang)),
                        (30, OribarL10n.pick(en: "30 seconds", zh: "30 秒", language: lang)),
                        (60, OribarL10n.pick(en: "60 seconds", zh: "60 秒", language: lang)),
                        (0, OribarL10n.pick(en: "Off", zh: "关闭", language: lang))
                    ]
                    let current = choices.first(where: { $0.0 == snap.vaultClipboardClearSeconds })?.1 ?? "\(snap.vaultClipboardClearSeconds)s"
                    OribarDropdownPill(selectedTitle: current, options: choices.map(\.1), tokens: tokens) { picked in
                        if let match = choices.first(where: { $0.1 == picked }) {
                            settingsStore.update { $0.vaultClipboardClearSeconds = match.0 }
                        }
                    }
                    .frame(width: 150)
                }
                settingRow(OribarL10n.pick(en: "Manual Password Check:", zh: "强制手动验证主密码:", language: lang)) {
                    Text(OribarL10n.pick(
                        en: "Every \(snap.vaultMandatoryPasswordDays) days (required before Touch ID resumes)",
                        zh: "每 \(snap.vaultMandatoryPasswordDays) 天强制手动输入一次主密码（到期前可用 Touch ID）",
                        language: lang
                    ))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                }
                settingRow(OribarL10n.pick(en: "Vault Window:", zh: "保险库管理:", language: lang)) {
                    OribarPillButton(
                        OribarL10n.pick(en: "Open Local Vault", zh: "打开本地保险库", language: lang),
                        systemImage: "lock.shield.fill",
                        isProminent: true,
                        tint: Color(hex: "#0D9488")
                    ) {
                        onOpenVault?()
                    }
                }
            }
        case .gptAI:
            VStack(alignment: .leading, spacing: 14) {
                Text("GPT AI & DeepSeek").font(.system(size: 15, weight: .semibold))
                settingRow(OribarL10n.pick(en: "AI Chat Hotkey:", zh: "AI 对话快捷键:", language: lang)) {
                    HotkeyRecorderPill(descriptor: snap.gptAIHotkey, tokens: tokens, language: lang) { hk in
                        settingsStore.update { $0.gptAIHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Default Model:", zh: "默认模型:", language: lang)) {
                    Text("gpt-4o-mini / deepseek-reasoner")
                        .font(.system(size: 12.5, design: .monospaced))
                }
            }
        case .translateOCR:
            VStack(alignment: .leading, spacing: 14) {
                Text(OribarL10n.pick(en: "Translate & OCR", zh: "翻译与 OCR", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                settingRow(OribarL10n.pick(en: "Input Translate:", zh: "输入翻译快捷键:", language: lang)) {
                    HotkeyRecorderPill(descriptor: snap.translateHotkey, tokens: tokens, language: lang) { hk in
                        settingsStore.update { $0.translateHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Screenshot Translate:", zh: "截图翻译快捷键:", language: lang)) {
                    HotkeyRecorderPill(descriptor: snap.screenshotTranslateHotkey, tokens: tokens, language: lang) { hk in
                        settingsStore.update { $0.screenshotTranslateHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "OCR / QR:", zh: "OCR / 二维码快捷键:", language: lang)) {
                    HotkeyRecorderPill(descriptor: snap.ocrHotkey, tokens: tokens, language: lang) { hk in
                        settingsStore.update { $0.ocrHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "OCR Silent Mode:", zh: "OCR 静默复制:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.ocrSilentMode), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "QR Auto Open URL:", zh: "自动打开二维码链接:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.ocrAutoOpenQRURL), tint: tokens.accent.swiftUIColor)
                }
                Text(OribarL10n.pick(
                    en: "Active Translate Engines (\(snap.translateServices.count))",
                    zh: "翻译引擎 (\(snap.translateServices.count))",
                    language: lang
                ))
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.top, 6)
                ForEach(snap.translateServices) { svc in
                    HStack {
                        Text(svc.displayName).font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Text(svc.isEnabled
                             ? OribarL10n.pick(en: "Enabled", zh: "已启用", language: lang)
                             : OribarL10n.pick(en: "Disabled", zh: "已禁用", language: lang))
                            .font(.system(size: 11))
                            .foregroundColor(svc.isEnabled ? .green : .secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
                }
            }
        case .screenshot:
            VStack(alignment: .leading, spacing: 14) {
                Text(OribarL10n.pick(en: "Screenshot & Recording", zh: "截图与录屏", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                settingRow(OribarL10n.pick(en: "Screenshot Hotkey:", zh: "截图快捷键:", language: lang)) {
                    HotkeyRecorderPill(
                        descriptor: snap.screenshotHotkey,
                        tokens: tokens,
                        language: lang,
                        presets: HotkeyRecorderPill.screenshotPresets
                    ) { hk in
                        settingsStore.update { $0.screenshotHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Screen Recording Hotkey:", zh: "录屏快捷键:", language: lang)) {
                    HotkeyRecorderPill(
                        descriptor: snap.screenRecordHotkey,
                        tokens: tokens,
                        language: lang,
                        presets: HotkeyRecorderPill.screenRecordPresets
                    ) { hk in
                        settingsStore.update { $0.screenRecordHotkey = hk }
                    }
                }
                settingRow(OribarL10n.pick(en: "Double-Click Action:", zh: "双击选区动作:", language: lang)) {
                    let options = ScreenshotDoubleClickAction.allCases.map { doubleClickTitle($0, language: lang) }
                    OribarDropdownPill(
                        selectedTitle: doubleClickTitle(snap.screenshotDoubleClickAction, language: lang),
                        options: options,
                        tokens: tokens
                    ) { picked in
                        if let action = ScreenshotDoubleClickAction.allCases.first(where: { doubleClickTitle($0, language: lang) == picked }) {
                            settingsStore.update { $0.screenshotDoubleClickAction = action }
                        }
                    }
                    .frame(width: 150)
                }
                settingRow(OribarL10n.pick(en: "Save Format:", zh: "保存格式:", language: lang)) {
                    OribarDropdownPill(selectedTitle: snap.screenshotFormat.rawValue.uppercased(), options: ScreenshotSaveFormat.allCases.map { $0.rawValue.uppercased() }, tokens: tokens) { picked in
                        if let fmt = ScreenshotSaveFormat(rawValue: picked.lowercased()) { settingsStore.update { $0.screenshotFormat = fmt } }
                    }
                    .frame(width: 110)
                }
                settingRow(OribarL10n.pick(en: "Quality:", zh: "压缩质量:", language: lang)) {
                    OribarSlider(value: binding(\.screenshotCompressionQuality), in: 0.2...1.0, accentColor: tokens.accent.swiftUIColor).frame(width: 150)
                }
                settingRow(OribarL10n.pick(en: "Filename Template:", zh: "文件名模板:", language: lang)) {
                    OribarTextField("", text: binding(\.screenshotFilenameTemplate), isRoundedBorder: true).frame(width: 200)
                }
                settingRow(OribarL10n.pick(en: "1px Image Border:", zh: "1px 图片边框:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.screenshotAddBorder), tint: tokens.accent.swiftUIColor)
                }
                settingRow(OribarL10n.pick(en: "Shutter Sound:", zh: "快门音效:", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.screenshotShutterSound), tint: tokens.accent.swiftUIColor)
                }
            }
        case .directLinks:
            VStack(alignment: .leading, spacing: 12) {
                Text(OribarL10n.pick(en: "Direct Links (Multi-URL Templates)", zh: "网页直达（多链接参数模板）", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                ForEach(snap.directLinks) { link in
                    HStack {
                        Text(link.displayName).font(.system(size: 12.5, weight: .semibold)).frame(width: 90, alignment: .leading)
                        Text(link.keyword).font(.system(size: 12, design: .monospaced)).padding(.horizontal, 6).background(RoundedRectangle(cornerRadius: 4).fill(tokens.accent.swiftUIColor.opacity(0.14)))
                        Text(link.urls.first ?? "").font(.system(size: 11.5)).foregroundColor(.secondary).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
                }
            }
        case .systemCommands:
            VStack(alignment: .leading, spacing: 10) {
                Text(OribarL10n.pick(en: "System Commands & Terminal", zh: "系统命令与终端指令", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                ForEach(Array(snap.systemCommands.prefix(10).enumerated()), id: \.element.id) { idx, cmd in
                    HStack {
                        Text(cmd.displayName).font(.system(size: 12.5)).frame(width: 170, alignment: .leading)
                        Text(cmd.keyword).font(.system(size: 11.5, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 5).fill(tokens.cardBackground.swiftUIColor))
                        OribarSwitchToggle(
                            isOn: Binding(
                                get: { snap.systemCommands.indices.contains(idx) ? snap.systemCommands[idx].needsConfirmation : cmd.needsConfirmation },
                                set: { newVal in
                                    settingsStore.update { snapshot in
                                        if snapshot.systemCommands.indices.contains(idx) {
                                            snapshot.systemCommands[idx].needsConfirmation = newVal
                                        }
                                    }
                                }
                            ),
                            tint: tokens.accent.swiftUIColor,
                            isMini: true
                        )
                    }
                }
                Divider()
                HStack {
                    Text(OribarL10n.pick(en: "Terminal Prefix: >", zh: "终端触发前缀: >", language: lang))
                        .font(.system(size: 12.5, design: .monospaced))
                    Spacer()
                    OribarDropdownPill(selectedTitle: snap.preferredTerminal.rawValue, options: PreferredTerminalApp.allCases.map(\.rawValue), tokens: tokens) { picked in
                        if let app = PreferredTerminalApp(rawValue: picked) { settingsStore.update { $0.preferredTerminal = app } }
                    }
                    .frame(width: 150)
                }
            }
        case .windowManagement:
            VStack(alignment: .leading, spacing: 14) {
                Text(OribarL10n.pick(en: "Window Management (33 Built-in Presets + Custom Layouts)", zh: "窗口管理（33 组内置预设 + 自定义布局）", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                settingRow(OribarL10n.pick(en: "Window Gap (H / V):", zh: "窗口间距 (水平 / 垂直):", language: lang)) {
                    HStack {
                        Stepper("H: \(Int(snap.windowGapConfig.windowGapHorizontal))", value: binding(\.windowGapConfig.windowGapHorizontal), in: 0...40, step: 2)
                        Stepper("V: \(Int(snap.windowGapConfig.windowGapVertical))", value: binding(\.windowGapConfig.windowGapVertical), in: 0...40, step: 2)
                    }
                }
                settingRow(OribarL10n.pick(en: "Screen Edge Gap (H / V):", zh: "屏幕边距 (水平 / 垂直):", language: lang)) {
                    HStack {
                        Stepper("H: \(Int(snap.windowGapConfig.screenGapHorizontal))", value: binding(\.windowGapConfig.screenGapHorizontal), in: 0...40, step: 2)
                        Stepper("V: \(Int(snap.windowGapConfig.screenGapVertical))", value: binding(\.windowGapConfig.screenGapVertical), in: 0...40, step: 2)
                    }
                }
            }
        case .finderMenu:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(OribarL10n.pick(en: "Finder Context Menu", zh: "「访达」右键菜单", language: lang))
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    OribarSwitchToggle(isOn: binding(\.finderCommandXEnabled), tint: Color(hex: "#8E44AD"))
                }
                finderMenuGroup(key: "Oribar Actions", title: OribarL10n.pick(en: "Oribar Actions", zh: "Oribar 动作", language: lang))
                finderMenuGroup(key: "Finder Actions", title: OribarL10n.pick(en: "Finder Actions", zh: "访达动作", language: lang))
                finderMenuGroup(key: "New File Templates", title: OribarL10n.pick(en: "New File Templates", zh: "新建文件", language: lang))
            }
        case .dragShelf:
            let shelfModeTitle: (DragShelfMode) -> String = { m in
                switch m {
                case .off: return OribarL10n.pick(en: "Off", zh: "关闭", language: lang)
                case .regular: return OribarL10n.pick(en: "Regular", zh: "标准窗", language: lang)
                case .mini: return OribarL10n.pick(en: "Mini", zh: "迷你侧条", language: lang)
                case .hanging: return OribarL10n.pick(en: "Hanging", zh: "顶部挂绳", language: lang)
                }
            }
            let ropeTitle: (DragShelfRopeStyle) -> String = { r in
                switch r {
                case .classic: return OribarL10n.pick(en: "Classic", zh: "经典简约", language: lang)
                case .candyCane: return OribarL10n.pick(en: "Candy Cane", zh: "糖果条纹", language: lang)
                case .christmasLights: return OribarL10n.pick(en: "Christmas Lights", zh: "霓虹彩灯", language: lang)
                case .snow: return OribarL10n.pick(en: "Snow", zh: "冰雪霜线", language: lang)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(OribarL10n.pick(en: "Drag Shelf & Clothesline", zh: "文件暂存架与顶部挂绳", language: lang))
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: 14) {
                    ForEach(DragShelfMode.allCases, id: \.self) { m in
                        let selected = snap.dragShelfMode == m
                        Button {
                            settingsStore.update { $0.dragShelfMode = m }
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(LinearGradient(colors: [Color(hex: "#F97316"), Color(hex: "#2563EB")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 96, height: 64)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(selected ? tokens.accent.swiftUIColor : Color.clear, lineWidth: 2.5)
                                    )
                                Text(shelfModeTitle(m))
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                settingRow(OribarL10n.pick(en: "Rope Style:", zh: "挂绳样式:", language: lang)) {
                    OribarDropdownPill(
                        selectedTitle: ropeTitle(snap.dragShelfRopeStyle),
                        options: DragShelfRopeStyle.allCases.map(ropeTitle),
                        tokens: tokens
                    ) { picked in
                        if let r = DragShelfRopeStyle.allCases.first(where: { ropeTitle($0) == picked }) {
                            settingsStore.update { $0.dragShelfRopeStyle = r }
                        }
                    }
                    .frame(width: 160)
                }
                settingRow(OribarL10n.pick(en: "Toggle Shortcut:", zh: "快捷键开关:", language: lang)) {
                    HotkeyRecorderPill(
                        descriptor: snap.dragShelfHotkey,
                        tokens: tokens,
                        language: lang,
                        presets: HotkeyRecorderPill.dragShelfPresets
                    ) { hk in
                        settingsStore.update { $0.dragShelfHotkey = hk }
                    }
                }
            }
        }
    }

    private func localizedFinderActionTitle(_ raw: String) -> String {
        guard OribarL10n.isChinese(lang) else { return raw }
        switch raw {
        case "Annotate Image": return "图片标注"
        case "Search Folder": return "搜索文件夹"
        case "Copy Full Path": return "拷贝完整路径"
        case "Open in Terminal": return "在终端打开"
        case "Hide File": return "隐藏文件"
        case "Shred Delete": return "彻底删除"
        case "Untitled.txt": return "未命名.txt"
        case "Untitled.docx": return "未命名.docx"
        case "Untitled.xlsx": return "未命名.xlsx"
        default: return raw
        }
    }

    private func finderMenuGroup(key: String, title: String) -> some View {
        let rows = finderActionStates[key] ?? Self.defaultFinderActionStates[key] ?? []
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("⌄ \(title)").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(OribarL10n.pick(en: "Collapse", zh: "折叠", language: lang))
                    .font(.system(size: 11)).foregroundColor(.secondary).frame(width: 56)
                Text(OribarL10n.pick(en: "Enable", zh: "启用", language: lang))
                    .font(.system(size: 11)).foregroundColor(.secondary).frame(width: 56)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                HStack {
                    Label(localizedFinderActionTitle(row.name), systemImage: "app.fill").font(.system(size: 12))
                    Spacer()
                    OribarSwitchToggle(
                        isOn: Binding(
                            get: { finderActionStates[key]?[idx].isCollapsed ?? row.isCollapsed },
                            set: { newVal in
                                var groupRows = finderActionStates[key] ?? Self.defaultFinderActionStates[key] ?? []
                                guard groupRows.indices.contains(idx) else { return }
                                groupRows[idx].isCollapsed = newVal
                                finderActionStates[key] = groupRows
                                persistFinderActionStates()
                            }
                        ),
                        tint: Color(hex: "#8E44AD"),
                        isMini: true
                    )
                    .frame(width: 56)

                    OribarSwitchToggle(
                        isOn: Binding(
                            get: { finderActionStates[key]?[idx].isEnabled ?? row.isEnabled },
                            set: { newVal in
                                var groupRows = finderActionStates[key] ?? Self.defaultFinderActionStates[key] ?? []
                                guard groupRows.indices.contains(idx) else { return }
                                groupRows[idx].isEnabled = newVal
                                finderActionStates[key] = groupRows
                                persistFinderActionStates()
                            }
                        ),
                        tint: Color(hex: "#8E44AD"),
                        isMini: true
                    )
                    .frame(width: 56)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
            }
        }
    }

    // MARK: - Tab 7: Appearance & Themes (9 Classic + 9 Glass = 18 Thumbnails!)

    private var appearanceTab: some View {
        OribarScrollArea {
            VStack(alignment: .leading, spacing: 9) {
                settingRow(OribarL10n.pick(en: "Theme Style:", zh: "主题风格:", language: lang)) {
                    HStack(spacing: 12) {
                        themeStyleCard(.glass, title: OribarL10n.pick(en: "Glass", zh: "玻璃", language: lang))
                        themeStyleCard(.classic, title: OribarL10n.pick(en: "Classic", zh: "经典", language: lang))
                    }
                }

                settingRow(OribarL10n.pick(en: "Default Themes:", zh: "默认主题:", language: lang)) {
                    HStack(spacing: 10) {
                        themePreviewCard(.light)
                        themePreviewCard(.dark)
                        themePreviewCard(.system)
                    }
                }

                settingRow(OribarL10n.pick(en: "PRO Themes:", zh: "PRO 主题:", language: lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            themePreviewCard(.beigeYellow)
                            themePreviewCard(.peaGreen)
                            themePreviewCard(.skyBlue)
                        }
                        HStack(spacing: 10) {
                            themePreviewCard(.greenGradient)
                            themePreviewCard(.blueGradient)
                            themePreviewCard(.purpleGradient)
                        }
                    }
                }

                settingRow(OribarL10n.pick(en: "App Icon:", zh: "默认图标:", language: lang)) {
                    HStack(spacing: 12) {
                        ForEach(0..<3, id: \.self) { variant in
                            let selected = snap.appIconVariant == variant
                            Button {
                                settingsStore.update { $0.appIconVariant = variant }
                                if let liveIcon = OribarAppIconRenderer.makeNSImage(variant: variant) {
                                    NSApp.applicationIconImage = liveIcon
                                }
                            } label: {
                                OribarBrandIcon(size: 40, variant: variant)
                                    .padding(2.5)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                                            .strokeBorder(
                                                selected
                                                    ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                                    : AnyShapeStyle(Color.clear),
                                                lineWidth: 2.5
                                            )
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                settingRow(OribarL10n.pick(en: "Minimal Mode:", zh: "简约模式 (61pt):", language: lang)) {
                    OribarSwitchToggle(isOn: binding(\.minimalMode), tint: tokens.accent.swiftUIColor)
                }

                settingRow(OribarL10n.pick(en: "Window Position:", zh: "默认窗口位置:", language: lang)) {
                    let labels: [WindowPositionPreference: String] = [
                        .centered: OribarL10n.pick(en: "Centered", zh: "屏幕居中", language: lang),
                        .topLeft: OribarL10n.pick(en: "Top Left", zh: "左上角", language: lang),
                        .rememberLast: OribarL10n.pick(en: "Remember Last", zh: "记住上次位置", language: lang)
                    ]
                    let currentLabel = labels[snap.windowPosition] ?? snap.windowPosition.rawValue.capitalized
                    let optionTitles = WindowPositionPreference.allCases.map { labels[$0] ?? $0.rawValue.capitalized }
                    OribarDropdownPill(selectedTitle: currentLabel, options: optionTitles, tokens: tokens) { picked in
                        if let pos = WindowPositionPreference.allCases.first(where: { labels[$0] == picked }) {
                            settingsStore.update { $0.windowPosition = pos }
                        }
                    }
                    .frame(width: 170)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
    }

    private func themeStyleCard(_ style: ThemeStyle, title: String) -> some View {
        let selected = (snap.themeStyle == style)
        let previewTokens = ThemeTokens.resolve(themeID: snap.themeID, style: style, systemIsDark: false)
        return Button {
            settingsStore.update { $0.themeStyle = style }
        } label: {
            VStack(spacing: 4) {
                miniLauncherThumbnail(tokens: previewTokens, isGlass: style == .glass)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(
                                selected
                                    ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    : AnyShapeStyle(Color.clear),
                                lineWidth: 2.5
                            )
                    )
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func themePreviewCard(_ id: ThemeID) -> some View {
        let selected = (snap.themeID == id)
        let resolved = ThemeTokens.resolve(themeID: id, style: snap.themeStyle, systemIsDark: false)
        return Button {
            settingsStore.update { $0.themeID = id }
        } label: {
            VStack(spacing: 4) {
                if id == .system {
                    HStack(spacing: 0) {
                        miniLauncherThumbnail(tokens: ThemeTokens.resolve(themeID: .light, style: snap.themeStyle, systemIsDark: false), isGlass: snap.themeStyle == .glass)
                            .frame(width: 42)
                            .clipped()
                        miniLauncherThumbnail(tokens: ThemeTokens.resolve(themeID: .dark, style: snap.themeStyle, systemIsDark: true), isGlass: snap.themeStyle == .glass)
                            .frame(width: 42)
                            .clipped()
                    }
                    .frame(width: 84, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(
                                selected
                                    ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    : AnyShapeStyle(Color.clear),
                                lineWidth: 2.5
                            )
                    )
                } else {
                    miniLauncherThumbnail(tokens: resolved, isGlass: snap.themeStyle == .glass)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(
                                    selected
                                        ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        : AnyShapeStyle(Color.clear),
                                    lineWidth: 2.5
                                )
                        )
                }
                Text(OribarL10n.isChinese(lang) ? id.chineseDisplayName : id.displayName)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func miniLauncherThumbnail(tokens t: ThemeTokens, isGlass: Bool) -> some View {
        ZStack {
            OribarStudioBackdrop(showOrigamiFacets: true)
            RoundedRectangle(cornerRadius: isGlass ? 9 : 6, style: .continuous)
                .fill(t.gradientStops.isEmpty ? AnyShapeStyle(t.leftListBackground.swiftUIColor.opacity(isGlass ? 0.85 : 0.96)) : AnyShapeStyle(LinearGradient(colors: t.gradientStops.map(\.swiftUIColor), startPoint: .top, endPoint: .bottom)))
                .frame(width: 64, height: 38)
                .overlay(
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 2.5) {
                            Circle().fill(Color(hex: "#FF5F56")).frame(width: 4.5, height: 4.5)
                            Circle().fill(Color(hex: "#FFBD2E")).frame(width: 4.5, height: 4.5)
                            Circle().fill(Color(hex: "#27C93F")).frame(width: 4.5, height: 4.5)
                        }
                        RoundedRectangle(cornerRadius: 2).fill(t.activeSelectionBackground.swiftUIColor).frame(width: 30, height: 6)
                        RoundedRectangle(cornerRadius: 2).fill(t.primaryText.swiftUIColor.opacity(0.18)).frame(width: 40, height: 4.5)
                    }
                    .padding(5),
                    alignment: .topLeading
                )
                .shadow(color: Color.black.opacity(0.22), radius: 3)
        }
        .frame(width: 84, height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Tab 8: Usage Heatmap & About

    private var aboutAndUsageTab: some View {
        OribarScrollArea {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    UsageMedalBadge(milestone: usageMilestone, isSearching: false, tokens: tokens)
                        .scaleEffect(1.4)
                        .padding(6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(OribarL10n.pick(
                            en: "Usage Milestone: \(usageMilestone)+ Launches",
                            zh: "使用里程碑：累计使用 \(usageMilestone)+ 次",
                            language: lang
                        ))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        Text(OribarL10n.pick(
                            en: "Daily activity across Launcher, Clipboard, Translate, OCR & AI",
                            zh: "统计启动器、剪贴板、速译、OCR 与 AI 的每日使用活跃度",
                            language: lang
                        ))
                            .font(.system(size: 11.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    Spacer()
                    Text(OribarL10n.pick(en: "Hide Medal", zh: "隐藏勋章", language: lang))
                        .font(.system(size: 12))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    OribarSwitchToggle(isOn: binding(\.hideUsageMedal), tint: tokens.accent.swiftUIColor)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(tokens.cardBackground.swiftUIColor))

                // GitHub-style daily heatmap grid (24 weeks × 7 days)
                let hasActivity = usageStats.contains { $0.total > 0 }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(OribarL10n.pick(en: "Activity Heatmap", zh: "使用活跃度热力图", language: lang))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        if !hasActivity {
                            Text(OribarL10n.pick(en: "No activity recorded yet", zh: "暂无使用数据", language: lang))
                                .font(.system(size: 11))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach(0..<24, id: \.self) { week in
                            VStack(spacing: 4) {
                                ForEach(0..<7, id: \.self) { day in
                                    let idx = week * 7 + day
                                    let count = idx < usageStats.count ? max(0, usageStats[idx].total) : 0
                                    let alpha = count == 0 ? 0.08 : min(1.0, 0.22 + Double(count) * 0.1)
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill(count == 0 ? Color.gray.opacity(0.18) : Color(hex: "#06B6D4").opacity(alpha))
                                        .frame(width: 12, height: 12)
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(tokens.cardBackground.swiftUIColor))

                // Oribar Prism Hero Card
                HStack(spacing: 14) {
                    OribarBrandIcon(size: 50, variant: snap.appIconVariant)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Oribar（折羽）")
                                .font(.system(size: 16, weight: .bold))
                            Text("v1.0.5")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.22)))
                        }
                        Text(OribarL10n.pick(
                            en: "Native SwiftUI & AppKit Desktop Launcher · macOS 14–26+",
                            zh: "原生 SwiftUI & AppKit 桌面效率启动器 · 支持 macOS 14–26+",
                            language: lang
                        ))
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.92))
                    }
                    Spacer()
                    OribarPillButton(OribarL10n.pick(en: "Reset Defaults", zh: "恢复默认设置", language: lang), isProminent: true, tint: Color.white.opacity(0.24)) {
                        // Never reset on a single click: open an explicit confirmation first.
                        resetDefaultsStatus = nil
                        resetDefaultsFailed = false
                        showResetDefaultsConfirmation = true
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.75)
                    )
                }
                .foregroundColor(.white)
                .padding(18)
                .background(
                    OribarStudioBackdrop(variant: snap.appIconVariant == 2 ? 0 : snap.appIconVariant)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                )

                if showResetDefaultsConfirmation {
                    resetDefaultsConfirmationCard(lang: lang)
                }
                if let resetDefaultsStatus {
                    Label(resetDefaultsStatus, systemImage: resetDefaultsFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(resetDefaultsFailed ? Color(hex: "#FF3B30") : tokens.secondaryText.swiftUIColor)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    private func resetDefaultsConfirmationCard(lang: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                OribarL10n.pick(en: "Reset all settings to defaults?", zh: "确定将所有设置恢复为默认值？", language: lang),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(tokens.primaryText.swiftUIColor)
            Text(OribarL10n.pick(
                en: "Hotkeys, aliases, layouts and preferences will be replaced. A .oriconfs backup is saved to Application Support/Oribar/Backups first.",
                zh: "快捷键、别名、布局和偏好都会被替换。重置前会先自动导出 .oriconfs 备份到 Application Support/Oribar/Backups。",
                language: lang
            ))
            .font(.system(size: 11.5))
            .foregroundColor(tokens.secondaryText.swiftUIColor)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: lang)) {
                    showResetDefaultsConfirmation = false
                }
                OribarPillButton(OribarL10n.pick(en: "Back Up & Reset", zh: "备份并重置", language: lang), isProminent: true, isDestructive: true) {
                    showResetDefaultsConfirmation = false
                    do {
                        let backupURL = try settingsStore.resetToDefaultsWithBackup()
                        resetDefaultsFailed = false
                        resetDefaultsStatus = OribarL10n.pick(
                            en: "Settings reset. Backup saved: \(backupURL.lastPathComponent)",
                            zh: "已恢复默认设置，备份：\(backupURL.lastPathComponent)",
                            language: lang
                        )
                    } catch {
                        resetDefaultsFailed = true
                        resetDefaultsStatus = OribarL10n.pick(
                            en: "Reset failed (settings unchanged): \(error.localizedDescription)",
                            zh: "重置失败（设置未改动）：\(error.localizedDescription)",
                            language: lang
                        )
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tokens.cardBackground.swiftUIColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(hex: "#FF3B30").opacity(0.45), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    // MARK: - Form Helpers

    private func settingRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(tokens.primaryText.swiftUIColor)
                .frame(width: 175, alignment: .trailing)
                .padding(.top, 4)
            content()
            Spacer()
        }
    }

    private func permissionPill(_ name: String, granted: Bool, settingsURL: String) -> some View {
        Button {
            if let url = URL(string: settingsURL) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundColor(granted ? .green : .orange)
                Text(name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        // The icon color alone carries the state; VoiceOver (and the live E2E) read it from here.
        .accessibilityValue(Self.permissionStateValue(granted: granted))
    }

    static func permissionStateValue(granted: Bool, language: String = SettingsStore.shared.snapshot.preferredLanguage) -> String {
        granted
            ? OribarL10n.pick(en: "Granted", zh: "已授权", language: language)
            : OribarL10n.pick(en: "Not granted", zh: "未授权", language: language)
    }

    @ViewBuilder
    private func globalHotkeyRow(
        icon: String,
        en: String,
        zh: String,
        descriptor: HotkeyDescriptor,
        presets: [(String, HotkeyDescriptor)]? = nil,
        queryFilter: String,
        onChange: @escaping (HotkeyDescriptor) -> Void
    ) -> some View {
        let matches = queryFilter.isEmpty
            || en.lowercased().contains(queryFilter)
            || zh.lowercased().contains(queryFilter)
            || descriptor.displayString.lowercased().contains(queryFilter)
        if matches {
            HStack(spacing: 10) {
                Label(OribarL10n.pick(en: en, zh: zh, language: lang), systemImage: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 190, alignment: .leading)
                Text(OribarL10n.pick(en: "Global Hotkey", zh: "全局快捷键", language: lang))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HotkeyRecorderPill(
                    descriptor: descriptor,
                    tokens: tokens,
                    language: lang,
                    presets: presets,
                    reservePresetSlot: true,
                    onChange: onChange
                )
            }
            .padding(.horizontal, 22)
            .frame(height: 32)
        }
    }

    private func addIgnoredBundleID(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        settingsStore.update { snap in
            if !snap.clipboardIgnoredBundleIDs.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                snap.clipboardIgnoredBundleIDs.append(trimmed)
            }
        }
        newIgnoredBundleID = ""
    }

    @MainActor
    private func presentIgnoredAppPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if panel.runModal() == .OK,
           let url = panel.url,
           let bundleID = Bundle(url: url)?.bundleIdentifier {
            addIgnoredBundleID(bundleID)
        }
    }

    private func doubleClickTitle(_ action: ScreenshotDoubleClickAction, language: String) -> String {
        switch action {
        case .copy: return OribarL10n.pick(en: "Copy to Clipboard", zh: "复制到剪贴板", language: language)
        case .save: return OribarL10n.pick(en: "Save to File", zh: "保存为文件", language: language)
        case .pinToDesktop: return OribarL10n.pick(en: "Pin to Screen", zh: "钉在屏幕", language: language)
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<SettingsSnapshot, T>) -> Binding<T> {
        Binding(
            get: { settingsStore.snapshot[keyPath: keyPath] },
            set: { newVal in
                settingsStore.update { $0[keyPath: keyPath] = newVal }
            }
        )
    }
}

@MainActor
private final class SettingsWindowState: ObservableObject {
    @Published var selectedTab: SettingsTabID = .general
    @Published var usageStats: [DailyUsageStat] = []
    @Published var usageMilestone: Int = 0
}

@MainActor
private struct LiveSettingsHostView: View {
    @ObservedObject var windowState: SettingsWindowState
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var themeManager: ThemeManager
    let onOpenSnippetsManager: (() -> Void)?
    let onOpenVault: (() -> Void)?
    let onImportOrisnp: (() -> Void)?
    let onExportOrisnp: (() -> Void)?

    var body: some View {
        SettingsRootView(
            settingsStore: settingsStore,
            themeManager: themeManager,
            selectedTabBinding: $windowState.selectedTab,
            usageStats: windowState.usageStats,
            usageMilestone: windowState.usageMilestone,
            onOpenSnippetsManager: onOpenSnippetsManager,
            onOpenVault: onOpenVault,
            onImportOrisnp: onImportOrisnp,
            onExportOrisnp: onExportOrisnp
        )
    }
}

@MainActor
public final class SettingsWindowController {
    public let settingsStore: SettingsStore
    public let themeManager: ThemeManager
    public var onOpenSnippetsManager: (() -> Void)?
    public var onOpenVault: (() -> Void)?
    public var onImportOrisnp: (() -> Void)?
    public var onExportOrisnp: (() -> Void)?
    public var usageProvider: (() -> (stats: [DailyUsageStat], milestone: Int))?
    private var window: NSWindow?
    private let windowState = SettingsWindowState()
    private var hostingView: NSHostingView<LiveSettingsHostView>?
    private var themeCancellable: AnyCancellable?

    public var currentWindow: NSWindow? { window }

    public init(settingsStore: SettingsStore = .shared, themeManager: ThemeManager = .shared) {
        self.settingsStore = settingsStore
        self.themeManager = themeManager
        self.themeCancellable = themeManager.$tokens
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tokens in
                self?.window?.appearance = NSAppearance(named: tokens.isDark ? .darkAqua : .aqua)
            }
    }

    public func show(tab: SettingsTabID = .general) {
        windowState.selectedTab = tab

        let win: NSWindow
        if let existing = window {
            win = existing
        } else {
            let size = SecondaryPanelGeometry.settingsSize
            let screen = NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
            let w = SettingsWindow(
                contentRect: frame,
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            w.title = "Oribar Settings"
            w.level = .normal
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: themeManager.tokens.isDark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: LiveSettingsHostView(
                windowState: windowState,
                settingsStore: settingsStore,
                themeManager: themeManager,
                onOpenSnippetsManager: onOpenSnippetsManager,
                onOpenVault: onOpenVault,
                onImportOrisnp: onImportOrisnp,
                onExportOrisnp: onExportOrisnp
            ))
            w.contentView = host
            hostingView = host
            window = w
            win = w
        }

        win.appearance = NSAppearance(named: themeManager.tokens.isDark ? .darkAqua : .aqua)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Refresh usage stats/milestone asynchronously after presenting the Settings window
        if let provider = usageProvider {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let (stats, milestone) = provider()
                self.windowState.usageStats = stats
                self.windowState.usageMilestone = milestone
            }
        }
    }

    public func hide() {
        window?.orderOut(nil)
    }
}

private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods == .command && event.keyCode == 13 {
                orderOut(nil)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
