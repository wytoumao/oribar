import AppKit
import Carbon
import Combine
import Foundation
import OribarCore
import SwiftUI

// MARK: - Main Launcher Root View (800 × 600 / 800 × 61 Minimal)

public struct LauncherRootView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: LauncherViewModel
    @ObservedObject public var settingsStore: SettingsStore
    public let tokens: ThemeTokens
    public let modifierState: ModifierHoldState
    public var forceShowFilterPopover: Bool
    public var inlinePanelOverride: LauncherInlinePanelKind?

    @FocusState private var isSearchFocused: Bool

    /// Open state lives in the view model so the panel controller can close it on Esc / hide (BUG-O34).
    private var showFilterPopover: Bool { viewModel.isFilterPopoverVisible }

    public enum LauncherInlinePanelKind: Sendable {
        case terminal
        case killProcess
        case windowManagement
        case devTools
    }

    public init(
        viewModel: LauncherViewModel,
        settingsStore: SettingsStore = .shared,
        tokens: ThemeTokens,
        modifierState: ModifierHoldState = .none,
        forceShowFilterPopover: Bool = false,
        inlinePanelOverride: LauncherInlinePanelKind? = nil
    ) {
        self.viewModel = viewModel
        self.settingsStore = settingsStore
        self.tokens = tokens
        self.modifierState = modifierState
        self.forceShowFilterPopover = forceShowFilterPopover
        self.inlinePanelOverride = inlinePanelOverride
    }

    private var snap: SettingsSnapshot { settingsStore.snapshot }
    private var lang: String { snap.preferredLanguage }

    private var isMinimalCollapsed: Bool {
        snap.minimalMode
            && viewModel.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && viewModel.activeExtensionID == nil
            && inlinePanelOverride == nil
    }

    private var activeInlinePanel: LauncherInlinePanelKind? {
        if let inlinePanelOverride { return inlinePanelOverride }
        if viewModel.queryText.hasPrefix(">") || viewModel.activeExtensionID == "terminal" {
            return .terminal
        }
        if viewModel.activeExtensionID == "kill" {
            return .killProcess
        }
        if viewModel.activeExtensionID == "windowManagement" {
            return .windowManagement
        }
        if viewModel.activeExtensionID == "devTools" {
            return .devTools
        }
        return nil
    }

    public var body: some View {
        let totalHeight: CGFloat = isMinimalCollapsed ? LauncherGeometry.minimalSize.height : LauncherGeometry.mainSize.height
        let dockHeight: CGFloat = (!viewModel.activeDockActions.isEmpty && !isMinimalCollapsed && activeInlinePanel == nil)
            ? (viewModel.isDockExpanded ? LauncherGeometry.dockExpandedHeight : LauncherGeometry.dockCollapsedHeight)
            : 0

        ZStack {
            OribarGlassSnapshotCanvas(tokens: tokens)

            VStack(spacing: 0) {
                searchBar

                if !isMinimalCollapsed {
                    Rectangle()
                        .fill(tokens.divider.swiftUIColor)
                        .frame(height: LauncherGeometry.dividerThickness)

                    if let panel = activeInlinePanel {
                        inlinePanelView(panel)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        if let navPath = viewModel.inlineFilePath {
                            FileBreadcrumbBar(
                                path: navPath,
                                tokens: tokens,
                                onSelectPath: { newPath in
                                    viewModel.inlineFilePath = newPath
                                    viewModel.queryText = newPath == "/" ? "/" : newPath + "/"
                                    viewModel.refreshSearch()
                                }
                            )
                            Rectangle()
                                .fill(tokens.divider.swiftUIColor)
                                .frame(height: 1)
                        }

                        HStack(spacing: 0) {
                            resultsListPane
                            Rectangle()
                                .fill(tokens.divider.swiftUIColor)
                                .frame(width: LauncherGeometry.dividerThickness)
                            LauncherPreviewPane(
                                item: viewModel.selectedItem,
                                isMetadataMode: $viewModel.isMetadataMode,
                                tokens: tokens,
                                language: lang,
                                onAction: { kind in
                                    if kind == .custom("openSettings") {
                                        viewModel.onOpenSettings?()
                                    } else if let idx = viewModel.activeDockActions.firstIndex(where: { $0.kind == kind }) {
                                        viewModel.executeSelectedAction(at: idx)
                                    }
                                },
                                onOpenExtensionSettings: { _ in viewModel.onOpenSettings?() },
                                onCopyText: { text in
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(text, forType: .string)
                                    viewModel.bannerToast = "Copied"
                                }
                            )
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if dockHeight > 0 {
                            ActionDockView(
                                actions: viewModel.activeDockActions,
                                selectedIndex: viewModel.selectedDockActionIndex,
                                isExpanded: $viewModel.isDockExpanded,
                                modifierState: modifierState,
                                tokens: tokens,
                                language: lang,
                                onSelectAction: { idx in
                                    viewModel.selectedDockActionIndex = idx
                                    viewModel.executeSelectedAction(at: idx)
                                }
                            )
                            .frame(height: dockHeight)
                        }
                    }
                }
            }
        }
        .frame(width: LauncherGeometry.mainSize.width, height: totalHeight)
        .oribarSurface(tokens: tokens)
        .overlay(alignment: .bottom) {
            if let toast = viewModel.bannerToast, !toast.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(tokens.accent.swiftUIColor)
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(tokens.cardBackground.swiftUIColor.opacity(0.96))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.20), radius: 8, x: 0, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, dockHeight > 0 ? dockHeight + 12 : 16)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: viewModel.bannerToast) { _, newValue in
            guard let msg = newValue, !msg.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                if viewModel.bannerToast == msg {
                    viewModel.bannerToast = nil
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if showFilterPopover || forceShowFilterPopover {
                ZStack(alignment: .topTrailing) {
                    OverlayPopoverDismissBackdrop { viewModel.isFilterPopoverVisible = false }
                    FilterPrefixPopoverView(
                        tokens: tokens,
                        language: lang,
                        onPickPrefix: { prefix in
                            viewModel.isFilterPopoverVisible = false
                            viewModel.applyFilterPrefix(prefix)
                        }
                    )
                    .offset(x: -14, y: LauncherGeometry.searchBarHeight - 2)
                }
                .zIndex(20)
            }
        }
        .overlay {
            if let confirmItem = viewModel.pendingConfirmationItem {
                CommandConfirmationModalView(
                    commandTitle: confirmItem.title,
                    tokens: tokens,
                    language: lang,
                    onCancel: {
                        viewModel.pendingConfirmationItem = nil
                        viewModel.pendingConfirmationActionIndex = nil
                    },
                    onConfirm: { viewModel.executeSelectedAction() }
                )
            }
        }
    }

    // MARK: - 61 pt Top Search Bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            WindowDragGrip(
                color: tokens.secondaryText.swiftUIColor,
                tooltip: OribarL10n.pick(en: "Drag to move", zh: "拖动以移动窗口", language: lang)
            )
            .padding(.trailing, -2)

            if viewModel.searchMode != .hybrid {
                SearchModeSegmentedPill(
                    mode: Binding(
                        get: { viewModel.searchMode },
                        set: { newMode in
                            viewModel.searchMode = newMode
                            viewModel.refreshSearch()
                        }
                    ),
                    tokens: tokens,
                    language: lang
                )
            }

            if let extTitle = viewModel.activeExtensionTitle {
                HStack(spacing: 4) {
                    Text(extTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(tokens.accent.swiftUIColor)
                    Button {
                        viewModel.exitSecondaryModeOrNavigateUp()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(tokens.accent.swiftUIColor.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tokens.accent.swiftUIColor.opacity(0.14))
                )
            }

            OribarTextField(
                searchPlaceholder,
                text: $viewModel.queryText,
                font: .system(size: 18, weight: .regular),
                foregroundColor: tokens.primaryText.swiftUIColor,
                placeholderColor: tokens.secondaryText.swiftUIColor.opacity(0.65),
                caretColor: tokens.accent.swiftUIColor
            )
            .focused($isSearchFocused)
            .onAppear {
                DispatchQueue.main.async {
                    isSearchFocused = true
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                HeaderCircleIconButton(
                    systemName: "line.3.horizontal.decrease.circle",
                    isActive: showFilterPopover || forceShowFilterPopover,
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Search Filters (', ,, ~, /)", zh: "搜索筛选 (', ,, ~, /)", language: lang)
                ) {
                    viewModel.isFilterPopoverVisible.toggle()
                }

                if !snap.hideUsageMedal {
                    UsageMedalBadge(
                        milestone: viewModel.usageMilestone,
                        isSearching: viewModel.isSearching,
                        tokens: tokens
                    ) {
                        viewModel.onOpenSettings?()
                    }
                }

                HeaderCircleIconButton(
                    systemName: viewModel.isPinned ? "pin.fill" : "pin",
                    isActive: viewModel.isPinned,
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Pin Window", zh: "窗口置顶", language: lang)
                ) {
                    viewModel.isPinned.toggle()
                }

                HeaderCircleIconButton(
                    systemName: "gearshape",
                    isActive: false,
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Settings (⌘,)", zh: "设置 (⌘,)", language: lang)
                ) {
                    viewModel.onOpenSettings?()
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(height: LauncherGeometry.searchBarHeight)
        // Header chrome (leading edge, grip, gaps between controls) drags the floating Launcher; the text field and
        // buttons sit above it and keep their own clicks and text editing (BUG-O35).
        .background { if !isOffscreenSnapshot { WindowDragRegion() } }
        .background(tokens.searchBarBackground.swiftUIColor.opacity(tokens.style == .glass ? 0.30 : 0.85))
    }

    private var searchPlaceholder: String {
        if viewModel.activeExtensionTitle != nil {
            return OribarL10n.pick(en: "Type keyword to filter…", zh: "请输入关键词进行搜索…", language: lang)
        }
        switch viewModel.searchMode {
        case .appsFirst:
            return OribarL10n.pick(en: "Press Space or Tab to search files…", zh: "按下空格或 Tab 搜索文件…", language: lang)
        case .docsFirst:
            return OribarL10n.pick(en: "Type ~ or / for path navigation…", zh: "输入「~」、「/」解锁更多功能…", language: lang)
        case .hybrid:
            return OribarL10n.pick(en: "Search apps, files, commands, or web…", zh: "搜索应用、文档、系统命令或网页…", language: lang)
        }
    }

    // MARK: - 480 pt Wide Left Results List

    private var resultsListPane: some View {
        ZStack(alignment: .topLeading) {
            tokens.leftListBackground.swiftUIColor
                .opacity(tokens.style == .glass ? 0.48 : 0.90)

            if viewModel.items.isEmpty {
                VStack(spacing: 8) {
                    Text(OribarL10n.pick(en: "No Results", zh: "无结果", language: lang))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isOffscreenSnapshot {
                OribarScrollArea(showsIndicators: false) {
                    resultsListContent
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        resultsListContent
                    }
                    .onChange(of: viewModel.selectedItemIndex) { _, newIdx in
                        if viewModel.items.indices.contains(newIdx) {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(viewModel.items[newIdx].id, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: LauncherGeometry.leftListWidth)
        .frame(maxHeight: .infinity)
    }

    private var resultsListContent: some View {
        OribarLazyVStack(alignment: .leading, spacing: 2) {
            ForEach(viewModel.groupedSections, id: \.group) { section in
                Text(OribarL10n.sectionTitle(for: section.group, language: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                    .padding(.leading, 16)
                    .frame(height: LauncherGeometry.sectionHeaderHeight, alignment: .bottomLeading)
                    .padding(.bottom, 2)

                ForEach(section.items, id: \.item.id) { entry in
                    LauncherResultRow(
                        item: entry.item,
                        rowIndex: entry.globalIndex,
                        isSelected: entry.globalIndex == viewModel.selectedItemIndex,
                        showCommandBadge: modifierState.isCommandHeld && entry.globalIndex < 9,
                        tokens: tokens,
                        language: lang
                    )
                    .id(entry.item.id)
                    // One single-tap handler: selection is immediate, a second click within the double-click
                    // interval executes (BUG-O36; a stacked count-2 tap held every single click back).
                    .onTapGesture {
                        viewModel.handleRowClick(at: entry.globalIndex)
                    }
                    // The Launcher is the drag source: it stays on screen for the whole drag session. Hiding it at
                    // drag start orphaned the drag image and dropped onto whatever was behind (BUG-O36).
                    .onDrag {
                        if let path = entry.item.filePath {
                            return NSItemProvider(object: URL(fileURLWithPath: path) as NSURL)
                        }
                        return NSItemProvider(object: entry.item.title as NSString)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Inline Extension Panels

    @ViewBuilder
    private func inlinePanelView(_ kind: LauncherInlinePanelKind) -> some View {
        switch kind {
        case .terminal:
            InlineTerminalRunnerView(viewModel: viewModel, tokens: tokens, language: lang)
        case .killProcess:
            InlineKillProcessView(viewModel: viewModel, tokens: tokens, language: lang)
        case .windowManagement:
            InlineWindowManagementGridView(viewModel: viewModel, settingsStore: settingsStore, tokens: tokens, language: lang)
        case .devTools:
            InlineDevToolsView(tokens: tokens, language: lang)
        }
    }
}

// MARK: - 52 pt Result Row

public struct LauncherResultRow: View {
    public let item: SearchItem
    public let rowIndex: Int
    public let isSelected: Bool
    public let showCommandBadge: Bool
    public let tokens: ThemeTokens
    public let language: String

    public init(
        item: SearchItem,
        rowIndex: Int,
        isSelected: Bool,
        showCommandBadge: Bool,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.item = item
        self.rowIndex = rowIndex
        self.isSelected = isSelected
        self.showCommandBadge = showCommandBadge
        self.tokens = tokens
        self.language = language
    }

    private var localizedRowTitle: String {
        guard OribarL10n.isChinese(language) else { return item.title }
        let prefix = "Search "
        let marker = " for \""
        if item.title.hasPrefix(prefix),
           let markerRange = item.title.range(of: marker),
           item.title.hasSuffix("\"") {
            let engineStart = item.title.index(item.title.startIndex, offsetBy: prefix.count)
            let engine = String(item.title[engineStart..<markerRange.lowerBound])
            let queryEnd = item.title.index(before: item.title.endIndex)
            let query = String(item.title[markerRange.upperBound..<queryEnd])
            return "使用 \(engine) 搜索「\(query)」"
        }
        return item.title
    }

    public var body: some View {
        let titleColor = isSelected ? tokens.activeSelectionText.swiftUIColor : tokens.primaryText.swiftUIColor
        let subtitleColor = isSelected ? tokens.activeSelectionSubtitle.swiftUIColor : tokens.secondaryText.swiftUIColor
        let highlightColor = isSelected
            ? (tokens.resolvedThemeID == .beigeYellow ? Color(hex: "#B45309") : Color(hex: "#FFE57F"))
            : tokens.accent.swiftUIColor

        HStack(spacing: 10) {
            ZStack(alignment: .topTrailing) {
                ItemIconView(item: item, size: 30)

                if showCommandBadge {
                    KeycapBadgeView("\(rowIndex + 1)", tokens: tokens)
                        .offset(x: 4, y: -4)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    HighlightedMatchText(
                        text: localizedRowTitle,
                        matchRanges: localizedRowTitle == item.title ? item.matchRanges : [],
                        baseColor: titleColor,
                        highlightColor: highlightColor,
                        font: .system(size: 13.5, weight: isSelected ? .semibold : .medium)
                    )

                    if let alias = item.alias, !alias.isEmpty {
                        Text(alias)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(isSelected ? .white.opacity(0.9) : tokens.accent.swiftUIColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isSelected ? Color.white.opacity(0.22) : tokens.accent.swiftUIColor.opacity(0.14))
                            )
                    }
                }

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(subtitleColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 6)

            if item.supportsSecondaryMode {
                Image(systemName: "arrow.right.to.line")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(isSelected ? tokens.activeSelectionText.swiftUIColor.opacity(0.9) : tokens.secondaryText.swiftUIColor)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: LauncherGeometry.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: tokens.rowCornerRadius, style: .continuous)
                .fill(isSelected ? tokens.activeSelectionBackground.swiftUIColor : Color.clear)
        )
        .padding(.horizontal, LauncherGeometry.rowHorizontalInset)
        .contentShape(Rectangle())
    }
}

// MARK: - Bottom Action Dock (72 pt -> 136 pt)

public struct ActionDockView: View {
    public let actions: [ActionItem]
    public let selectedIndex: Int
    @Binding public var isExpanded: Bool
    public let modifierState: ModifierHoldState
    public let tokens: ThemeTokens
    public let language: String
    public let onSelectAction: (Int) -> Void

    public init(
        actions: [ActionItem],
        selectedIndex: Int,
        isExpanded: Binding<Bool>,
        modifierState: ModifierHoldState,
        tokens: ThemeTokens,
        language: String,
        onSelectAction: @escaping (Int) -> Void
    ) {
        self.actions = actions
        self.selectedIndex = selectedIndex
        self._isExpanded = isExpanded
        self.modifierState = modifierState
        self.tokens = tokens
        self.language = language
        self.onSelectAction = onSelectAction
    }

    public var body: some View {
        let visibleCount = isExpanded ? min(actions.count, 16) : min(actions.count, 8)
        let firstRow = Array(actions.prefix(min(visibleCount, 8)))
        let secondRow = visibleCount > 8 ? Array(actions[8..<visibleCount]) : []

        VStack(spacing: 0) {
            Rectangle()
                .fill(tokens.divider.swiftUIColor)
                .frame(height: 1)

            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    dockRow(items: firstRow, indexOffset: 0)
                    Spacer(minLength: 4)
                    if actions.count > 8 || isExpanded {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                                .frame(width: 24, height: 24)
                                .background(
                                    Circle()
                                        .fill(tokens.primaryText.swiftUIColor.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .help(OribarL10n.pick(en: "Expand/Collapse Dock (⌘K)", zh: "展开/收起 Dock (⌘K)", language: language))
                    }
                }

                if isExpanded && !secondRow.isEmpty {
                    HStack(spacing: 4) {
                        dockRow(items: secondRow, indexOffset: 8)
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tokens.dockBackground.swiftUIColor.opacity(tokens.style == .glass ? 0.42 : 0.92))
        }
    }

    @ViewBuilder
    private func dockRow(items: [ActionItem], indexOffset: Int) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { localIdx, action in
            let globalIdx = indexOffset + localIdx
            let isHighlighted = (globalIdx == selectedIndex)

            let badgeText: String? = {
                if modifierState.isOptionHeld && globalIdx < 9 {
                    return "\(globalIdx + 1)"
                }
                if modifierState.isCommandHeld {
                    return action.commandBadge
                }
                return nil
            }()

            Button {
                onSelectAction(globalIdx)
            } label: {
                VStack(spacing: 4) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: action.iconName)
                            .font(.system(size: 17, weight: isHighlighted ? .semibold : .regular))
                            .foregroundColor(isHighlighted ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isHighlighted ? tokens.accent.swiftUIColor.opacity(0.14) : Color.clear)
                            )

                        if let badgeText {
                            KeycapBadgeView(badgeText, tokens: tokens, size: 15)
                                .offset(x: 6, y: -4)
                        }
                    }

                    Text(OribarL10n.localizedActionTitle(action.title, kind: action.kind, language: language))
                        .font(.system(size: 10.5, weight: isHighlighted ? .semibold : .medium))
                        .foregroundColor(isHighlighted ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                        .lineLimit(1)
                }
                .frame(width: 86, height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Filter Prefix Popover & File Breadcrumb Bar

public struct FilterPrefixPopoverView: View {
    public let tokens: ThemeTokens
    public let language: String
    public let onPickPrefix: (SearchFilterPrefix) -> Void

    public init(tokens: ThemeTokens, language: String, onPickPrefix: @escaping (SearchFilterPrefix) -> Void) {
        self.tokens = tokens
        self.language = language
        self.onPickPrefix = onPickPrefix
    }

    public var body: some View {
        let rows: [(String, String, SearchFilterPrefix)] = [
            (OribarL10n.pick(en: "Full-Text Search", zh: "全文搜索", language: language), "'", .fullText),
            (OribarL10n.pick(en: "Search Folders", zh: "搜索文件夹", language: language), ",", .foldersOnly),
            (OribarL10n.pick(en: "Home Directory", zh: "用户目录", language: language), "~", .homeDirectory),
            (OribarL10n.pick(en: "Root Directory", zh: "根目录", language: language), "/", .rootDirectory)
        ]

        VStack(spacing: 2) {
            ForEach(rows, id: \.1) { title, symbol, prefix in
                Button {
                    onPickPrefix(prefix)
                } label: {
                    HStack {
                        Text(title)
                            .font(.system(size: 13))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        Spacer()
                        Text(symbol)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .frame(width: 175)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tokens.cardBackground.swiftUIColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.20), radius: 12, x: 0, y: 6)
    }
}

public struct FileBreadcrumbBar: View {
    public let path: String
    public let tokens: ThemeTokens
    public let onSelectPath: (String) -> Void

    public init(path: String, tokens: ThemeTokens, onSelectPath: @escaping (String) -> Void) {
        self.path = path
        self.tokens = tokens
        self.onSelectPath = onSelectPath
    }

    public var body: some View {
        let components = buildBreadcrumbs()
        OribarScrollArea(.horizontal, showsIndicators: false, expandToFill: false) {
            HStack(spacing: 4) {
                ForEach(Array(components.enumerated()), id: \.offset) { idx, crumb in
                    if idx > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    Button {
                        onSelectPath(crumb.fullPath)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: idx == 0 ? "internaldrive" : "folder.fill")
                                .font(.system(size: 10.5))
                                .foregroundColor(tokens.accent.swiftUIColor)
                            Text(crumb.label)
                                .font(.system(size: 11.5, weight: idx == components.count - 1 ? .semibold : .regular))
                                .foregroundColor(tokens.primaryText.swiftUIColor)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(idx == components.count - 1 ? tokens.accent.swiftUIColor.opacity(0.14) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 30)
        .background(tokens.leftListBackground.swiftUIColor.opacity(0.6))
    }

    private func buildBreadcrumbs() -> [(label: String, fullPath: String)] {
        let url = URL(fileURLWithPath: path)
        var parts = url.pathComponents
        if parts.isEmpty { parts = ["/"] }
        var out: [(String, String)] = []
        var running = ""
        for comp in parts {
            if comp == "/" {
                running = "/"
                out.append(("Macintosh HD", "/"))
            } else {
                running = running == "/" ? "/\(comp)" : "\(running)/\(comp)"
                out.append((comp, running))
            }
        }
        return out
    }
}

// MARK: - Inline Extension Panels (Terminal, Kill Process, Window Management 33 Presets, DevTools)

public struct InlineTerminalRunnerView: View {
    @ObservedObject public var viewModel: LauncherViewModel
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var selectedTerminal: PreferredTerminalApp = SettingsStore.shared.snapshot.preferredTerminal

    public init(viewModel: LauncherViewModel, tokens: ThemeTokens, language: String) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 16))
                    .foregroundColor(tokens.accent.swiftUIColor)
                Text(OribarL10n.pick(en: "Terminal Command Runner", zh: "终端命令执行", language: language))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                Spacer()
                OribarDropdownPill(
                    selectedTitle: selectedTerminal.rawValue,
                    options: PreferredTerminalApp.allCases.map(\.rawValue),
                    tokens: tokens
                ) { picked in
                    if let app = PreferredTerminalApp(rawValue: picked) {
                        selectedTerminal = app
                    }
                }
                .frame(width: 120)

                OribarPillButton(OribarL10n.pick(en: "Run (↩)", zh: "执行 (↩)", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) {
                    let cmd = viewModel.terminalCommand
                    guard !cmd.isEmpty else { return }
                    Task {
                        if let out = await viewModel.systemToolsService?.runTerminalCommand(cmd) {
                            viewModel.terminalOutput = out
                        } else {
                            viewModel.terminalOutput = "$ \(cmd)\nExecuted in \(selectedTerminal.rawValue)"
                        }
                    }
                }
            }

            SyntaxHighlightedCodeView(
                code: viewModel.terminalOutput.isEmpty
                    ? "$ \(viewModel.terminalCommand.isEmpty ? "ls -la" : viewModel.terminalCommand)\n# Press Enter to execute in \(selectedTerminal.rawValue)"
                    : viewModel.terminalOutput,
                language: "bash",
                tokens: tokens,
                showCopyButton: true
            )

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

public struct InlineKillProcessView: View {
    @ObservedObject public var viewModel: LauncherViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(viewModel: LauncherViewModel, tokens: ThemeTokens, language: String) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("PID")
                    .frame(width: 66, alignment: .leading)
                Text(OribarL10n.pick(en: "Process", zh: "进程名称", language: language))
                    .frame(width: 180, alignment: .leading)
                Text(OribarL10n.pick(en: "Port", zh: "端口", language: language))
                    .frame(width: 80, alignment: .leading)
                Text("CPU / MEM")
                    .frame(width: 120, alignment: .trailing)
                Spacer()
                Text(OribarL10n.pick(en: "Actions", zh: "操作", language: language))
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(tokens.secondaryText.swiftUIColor)
            .padding(.horizontal, 16)
            .frame(height: 30)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            OribarScrollArea {
                OribarLazyVStack(spacing: 0) {
                    ForEach(viewModel.processRows) { proc in
                        HStack {
                            Text("\(proc.pid)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                                .frame(width: 66, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(proc.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(tokens.primaryText.swiftUIColor)
                                Text(proc.path)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(width: 180, alignment: .leading)
                            Text(proc.port ?? "—")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(proc.port != nil ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                                .frame(width: 80, alignment: .leading)
                            Text(String(format: "%.1f%% · %.0f MB", proc.cpuPercent, proc.memoryMB))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                                .frame(width: 120, alignment: .trailing)
                            Spacer()
                            HStack(spacing: 6) {
                                OribarPillButton("Kill") {
                                    Task { _ = await viewModel.systemToolsService?.killProcess(pid: proc.pid, force: false) }
                                }
                                OribarPillButton("Force", isProminent: true, isDestructive: true) {
                                    Task { _ = await viewModel.systemToolsService?.killProcess(pid: proc.pid, force: true) }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        Rectangle().fill(tokens.divider.swiftUIColor.opacity(0.45)).frame(height: 1)
                    }
                }
            }
        }
    }
}

public struct InlineWindowManagementGridView: View {
    @ObservedObject public var viewModel: LauncherViewModel
    @ObservedObject public var settingsStore: SettingsStore
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var showCustomBuilder = false
    @UIState private var customLayoutError: String?
    @UIState private var draftLayoutName = "Workspace Split"
    @UIState private var draftOps: [WindowLayoutOperation] = [
        WindowLayoutOperation(type: .alignLeft, unit: .percentage, value: 0, offset: 8),
        WindowLayoutOperation(type: .resizeWidth, unit: .percentage, value: 65, offset: 8),
        WindowLayoutOperation(type: .resizeHeight, unit: .percentage, value: 100, offset: 16)
    ]

    public init(viewModel: LauncherViewModel, settingsStore: SettingsStore, tokens: ThemeTokens, language: String) {
        self.viewModel = viewModel
        self.settingsStore = settingsStore
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(OribarL10n.pick(en: "Window Management (33 Presets)", zh: "窗口管理 (33 种预设)", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                if !(viewModel.windowManagementService?.isAccessibilityTrusted() ?? true) {
                    Label(
                        OribarL10n.pick(en: "Accessibility Required", zh: "需要辅助功能权限", language: language),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                }

                Spacer()

                OribarPillButton(
                    showCustomBuilder
                        ? OribarL10n.pick(en: "Presets Grid", zh: "预设网格", language: language)
                        : OribarL10n.pick(en: "+ Custom Layout", zh: "+ 自定义布局", language: language),
                    isProminent: true,
                    tint: tokens.accent.swiftUIColor
                ) {
                    showCustomBuilder.toggle()
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            if showCustomBuilder {
                customLayoutBuilder
            } else {
                let presets = WindowLayoutPreset.allCases
                let rows = stride(from: 0, to: presets.count, by: 5).map { idx in
                    Array(presets[idx..<min(idx + 5, presets.count)])
                }
                OribarScrollArea {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, rowPresets in
                            HStack(spacing: 8) {
                                ForEach(rowPresets, id: \.self) { preset in
                                    Button {
                                        viewModel.windowManagementService?.applyPreset(preset)
                                    } label: {
                                        VStack(spacing: 5) {
                                            miniPresetIcon(preset)
                                            Text(preset.displayName)
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundColor(tokens.primaryText.swiftUIColor)
                                                .lineLimit(1)
                                        }
                                        .padding(6)
                                        .frame(maxWidth: .infinity)
                                        .background(
                                            RoundedRectangle(cornerRadius: tokens.rowCornerRadius, style: .continuous)
                                                .fill(tokens.cardBackground.swiftUIColor.opacity(0.75))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: tokens.rowCornerRadius, style: .continuous)
                                                .strokeBorder(tokens.divider.swiftUIColor.opacity(0.6), lineWidth: 0.75)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                                if rowPresets.count < 5 {
                                    ForEach(0..<(5 - rowPresets.count), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                        }

                        Text(OribarL10n.pick(en: "33 presets total · Scroll for cross-display & restore actions", zh: "共 33 种预设 · 向下滚动查看更多跨屏与还原动作", language: language))
                            .font(.system(size: 10.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 2)
                    }
                    .padding(12)
                }
            }
        }
    }

    private func miniPresetIcon(_ preset: WindowLayoutPreset) -> some View {
        let previewSize = CGSize(width: 64, height: 40)
        let virtualScreen = CGRect(x: 0, y: 0, width: 640, height: 400)
        let target = preset.targetFrame(
            current: CGRect(x: 120, y: 80, width: 400, height: 240),
            visibleFrame: virtualScreen
        )
        let scaleX = previewSize.width / virtualScreen.width
        let scaleY = previewSize.height / virtualScreen.height
        let boxW = max(6, target.width * scaleX - 4)
        let boxH = max(5, target.height * scaleY - 4)
        let offX = max(2, min(previewSize.width - boxW - 2, target.minX * scaleX + 2))
        let offY = max(2, min(previewSize.height - boxH - 2, target.minY * scaleY + 2))

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(tokens.accent.swiftUIColor.opacity(0.80))
                .frame(width: boxW, height: boxH)
                .offset(x: offX, y: offY)
        }
        .frame(width: previewSize.width, height: previewSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var customLayoutBuilder: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                OribarTextField("Layout Name", text: $draftLayoutName, foregroundColor: tokens.primaryText.swiftUIColor, isRoundedBorder: true)
                    .frame(width: 220)
                OribarPillButton("+ Add Step") {
                    draftOps.append(WindowLayoutOperation(type: .centerVertically, unit: .percentage, value: 50, offset: 0))
                    customLayoutError = nil
                }
                Spacer()
                OribarPillButton("Save & Apply", isProminent: true, tint: tokens.accent.swiftUIColor) {
                    let layout = CustomWindowLayout(name: draftLayoutName, operations: draftOps)
                    if let error = viewModel.saveAndApplyCustomLayout(layout) {
                        customLayoutError = error
                    } else {
                        customLayoutError = nil
                        showCustomBuilder = false
                    }
                }
            }

            if let customLayoutError {
                Label(customLayoutError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color(hex: "#FF3B30"))
            }

            let savedLayouts = settingsStore.snapshot.customWindowLayouts
            if !savedLayouts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(OribarL10n.pick(en: "Saved Layouts", zh: "已保存的布局", language: language))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    ForEach(savedLayouts) { saved in
                        HStack(spacing: 8) {
                            Text(saved.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(tokens.primaryText.swiftUIColor)
                                .lineLimit(1)
                            Text(OribarL10n.pick(en: "\(saved.operations.count) steps", zh: "\(saved.operations.count) 步", language: language))
                                .font(.system(size: 10.5))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                            Spacer()
                            OribarPillButton(OribarL10n.pick(en: "Apply", zh: "应用", language: language)) {
                                viewModel.windowManagementService?.applyCustomLayout(saved)
                            }
                            Button {
                                viewModel.deleteCustomLayout(id: saved.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(Color(hex: "#FF3B30"))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(OribarL10n.pick(en: "Delete Layout \(saved.name)", zh: "删除布局 \(saved.name)", language: language))
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor.opacity(0.6)))
                    }
                }
            }

            OribarScrollArea {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(draftOps.enumerated()), id: \.element.id) { idx, op in
                        HStack(spacing: 10) {
                            OribarDropdownPill(
                                selectedTitle: op.type.rawValue,
                                options: WindowLayoutOperationType.allCases.map(\.rawValue),
                                tokens: tokens
                            ) { picked in
                                if let t = WindowLayoutOperationType(rawValue: picked) {
                                    draftOps[idx].type = t
                                }
                            }
                            .frame(width: 170)

                            OribarDropdownPill(
                                selectedTitle: op.unit == .percentage ? "%" : "pt",
                                options: ["%", "pt"],
                                tokens: tokens
                            ) { picked in
                                draftOps[idx].unit = (picked == "%") ? .percentage : .fixedPoints
                            }
                            .frame(width: 70)

                            OribarTextField(
                                "Val",
                                text: Binding(
                                    get: { String(format: "%.0f", draftOps[idx].value) },
                                    set: { if let v = Double($0) { draftOps[idx].value = v } }
                                ),
                                foregroundColor: tokens.primaryText.swiftUIColor,
                                isRoundedBorder: true
                            )
                            .frame(width: 70)

                            OribarTextField(
                                "Offset",
                                text: Binding(
                                    get: { String(format: "%.0f", draftOps[idx].offset) },
                                    set: { if let v = Double($0) { draftOps[idx].offset = v } }
                                ),
                                foregroundColor: tokens.primaryText.swiftUIColor,
                                isRoundedBorder: true
                            )
                            .frame(width: 70)

                            Spacer(minLength: 0)

                            Button {
                                guard draftOps.indices.contains(idx), draftOps.count > 1 else { return }
                                draftOps.remove(at: idx)
                                customLayoutError = nil
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundColor(draftOps.count > 1 ? Color(hex: "#FF3B30") : tokens.secondaryText.swiftUIColor.opacity(0.4))
                            }
                            .buttonStyle(.plain)
                            .disabled(draftOps.count <= 1)
                            .accessibilityLabel(OribarL10n.pick(en: "Delete Step \(idx + 1)", zh: "删除第 \(idx + 1) 步", language: language))
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor.opacity(0.75)))
                    }
                }
            }
        }
        .padding(14)
    }
}

public struct InlineDevToolsView: View {
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var selectedTab = 0
    @UIState private var unixInput = "\(Int(Date().timeIntervalSince1970))"
    @UIState private var rawInput = "Oribar SwiftUI"
    @UIState private var regexPattern = #"([A-Za-z]+)(\d+)"#
    @UIState private var regexSample = "Oribar10 Build100"
    @UIState private var generatedUUID = UUID().uuidString

    public init(tokens: ThemeTokens, language: String) {
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            OribarSegmentedControl(
                selection: $selectedTab,
                items: [
                    (0, "Timestamp", nil),
                    (1, "Base64 / URL", nil),
                    (2, "UUID", nil),
                    (3, "Regex", nil),
                    (4, "IP Lookup", nil)
                ],
                tokens: tokens
            )
            .padding(12)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            OribarScrollArea {
                VStack(alignment: .leading, spacing: 12) {
                    switch selectedTab {
                    case 0:
                        OribarTextField("Unix timestamp (s/ms)", text: $unixInput, isRoundedBorder: true)
                        let epoch = Double(unixInput) ?? Date().timeIntervalSince1970
                        let normalized = epoch > 10_000_000_000 ? epoch / 1000.0 : epoch
                        let date = Date(timeIntervalSince1970: normalized)
                        LabeledContent("ISO-8601", value: ISO8601DateFormatter().string(from: date))
                        LabeledContent("Local", value: DateFormatter.localizedString(from: date, dateStyle: .full, timeStyle: .medium))
                    case 1:
                        OribarTextField("Input Text", text: $rawInput, isRoundedBorder: true)
                        let b64 = Data(rawInput.utf8).base64EncodedString()
                        let urlEscaped = rawInput.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? rawInput
                        LabeledContent("Base64", value: b64)
                        LabeledContent("URL Encoded", value: urlEscaped)
                    case 2:
                        HStack {
                            Text(generatedUUID)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            OribarPillButton("Regenerate", isProminent: true, tint: tokens.accent.swiftUIColor) {
                                generatedUUID = UUID().uuidString
                            }
                        }
                    case 3:
                        OribarTextField("Regex Pattern", text: $regexPattern, isRoundedBorder: true)
                        OribarTextField("Test String", text: $regexSample, isRoundedBorder: true)
                        let matches = evaluateRegex()
                        Text("Matches: \(matches.count)")
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(Array(matches.enumerated()), id: \.offset) { idx, m in
                            Text("[\(idx)] \(m)")
                                .font(.system(size: 12, design: .monospaced))
                        }
                    default:
                        LabeledContent("Local Host", value: Host.current().localizedName ?? "localhost")
                        LabeledContent("Loopback", value: "127.0.0.1 / ::1")
                    }
                }
                .padding(16)
            }
        }
    }

    private func evaluateRegex() -> [String] {
        guard let rx = try? NSRegularExpression(pattern: regexPattern) else { return [] }
        let range = NSRange(regexSample.startIndex..<regexSample.endIndex, in: regexSample)
        return rx.matches(in: regexSample, range: range).compactMap { m in
            Range(m.range, in: regexSample).map { String(regexSample[$0]) }
        }
    }
}

// MARK: - Launcher NSPanel Controller

@MainActor
private struct LiveLauncherHostView: View {
    @ObservedObject var viewModel: LauncherViewModel
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var hotkeyManager: GlobalHotkeyManager

    var body: some View {
        LauncherRootView(
            viewModel: viewModel,
            settingsStore: settingsStore,
            tokens: themeManager.tokens,
            modifierState: hotkeyManager.modifierHoldState
        )
    }
}

@MainActor
public final class LauncherPanelController {
    public let viewModel: LauncherViewModel
    public let themeManager: ThemeManager
    public let settingsStore: SettingsStore
    public let hotkeyManager: GlobalHotkeyManager

    public var milestoneProvider: (() -> Int)?

    private var panel: OribarFloatingPanel?
    private var hostingView: NSHostingView<LiveLauncherHostView>?
    private var keyMonitor: Any?
    private var lastDismissedAt: Date?
    private var rememberedFrame: CGRect?
    private var themeCancellable: AnyCancellable?

    public init(
        viewModel: LauncherViewModel,
        themeManager: ThemeManager = .shared,
        settingsStore: SettingsStore = .shared,
        hotkeyManager: GlobalHotkeyManager = .shared
    ) {
        self.viewModel = viewModel
        self.themeManager = themeManager
        self.settingsStore = settingsStore
        self.hotkeyManager = hotkeyManager

        viewModel.onDismiss = { [weak self] in
            self?.hide()
        }

        self.themeCancellable = themeManager.$tokens
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tokens in
                self?.panel?.syncAppearance(isDark: tokens.isDark)
            }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    public func show(initialQuery: String? = nil) {
        if let initialQuery {
            viewModel.queryText = initialQuery
        } else if !isVisible, let lastDismissedAt {
            let retain = TimeInterval(settingsStore.snapshot.retainQuerySeconds)
            if Date().timeIntervalSince(lastDismissedAt) > retain {
                viewModel.queryText = ""
                viewModel.activeExtensionID = nil
                viewModel.activeExtensionTitle = nil
            }
        }

        if settingsStore.snapshot.forceEnglishInput {
            switchToASCIKeyboardSource()
        }
        viewModel.isFilterPopoverVisible = false

        let targetFrame = computeLaunchFrame()
        let p: OribarFloatingPanel
        if let existing = panel {
            p = existing
            p.setFrame(targetFrame, display: true)
        } else {
            p = OribarFloatingPanel(contentRect: targetFrame, level: .popUpMenu)
            // Moved only through the header `WindowDragRegion` (BUG-O35): whole-background dragging delays row clicks.
            p.isMovableByWindowBackground = false
            // The WindowServer moves it with the pointer: an app-driven move trails the cursor by a frame (BUG-O42).
            p.usesWindowServerDrag = true
            // While it holds that drag the WindowServer drops key events, so the panel reads Esc from the keyboard.
            p.onEscapeDuringWindowServerDrag = { [weak self] in
                self?.handleEscape()
            }
            p.onUserDragEnded = { [weak self, weak p] in
                guard let self, let p else { return }
                self.rememberedFrame = p.frame
                // Dragging the header must leave typing in the search field.
                if !(p.firstResponder is NSTextView) {
                    p.focusFirstEditableTextField(retryAsync: false)
                }
            }
            p.onResignKeyCallback = { [weak self] in
                guard let self else { return }
                if !self.viewModel.isPinned {
                    self.hide()
                }
            }
            p.onMoveEndedCallback = { [weak self] newFrame in
                self?.rememberedFrame = newFrame
            }
            let host = FirstMouseHostingView(rootView: LiveLauncherHostView(
                viewModel: viewModel,
                settingsStore: settingsStore,
                themeManager: themeManager,
                hotkeyManager: hotkeyManager
            ))
            p.contentView = host
            hostingView = host
            panel = p
        }

        if let milestoneProvider {
            viewModel.usageMilestone = milestoneProvider()
        }
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.makeKeyAndOrderFront(nil)
        p.focusFirstEditableTextField()
        installKeyMonitor()
        viewModel.refreshSearch()
    }

    public func hide() {
        lastDismissedAt = Date()
        panel?.cancelUserDrag()
        viewModel.isFilterPopoverVisible = false
        viewModel.isPinned = false
        viewModel.pendingConfirmationItem = nil
        viewModel.pendingConfirmationActionIndex = nil
        panel?.orderOut(nil)
        removeKeyMonitor()
        hotkeyManager.clearModifierHoldState()
    }

    private func computeLaunchFrame() -> CGRect {
        let size = LauncherGeometry.mainSize
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        switch settingsStore.snapshot.windowPosition {
        case .rememberLast:
            if let rememberedFrame {
                // A header drag may leave the panel partly off screen (or on a since-disconnected display).
                let origin = ClipboardGeometry.clampedOrigin(
                    rememberedFrame.origin,
                    size: rememberedFrame.size,
                    in: NSScreen.screens.map(\.visibleFrame)
                )
                return CGRect(origin: origin, size: rememberedFrame.size)
            }
            fallthrough
        case .centered:
            let x = visible.minX + (visible.width - size.width) / 2.0
            let y = visible.maxY - visible.height * 0.183 - size.height
            return CGRect(origin: CGPoint(x: x, y: max(visible.minY, y)), size: size)
        case .topLeft:
            return CGRect(x: visible.minX + 40, y: visible.maxY - size.height - 40, width: size.width, height: size.height)
        }
    }

    private func switchToASCIKeyboardSource() {
        if let source = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() {
            TISSelectInputSource(source)
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    /// Esc / ⌘W, from the key monitor or, while the WindowServer holds a header drag, from the panel's key poll.
    private func handleEscape() {
        if viewModel.pendingConfirmationItem != nil {
            viewModel.pendingConfirmationItem = nil
            viewModel.pendingConfirmationActionIndex = nil
        } else if viewModel.isFilterPopoverVisible {
            // First Esc closes only the filter popover; the next one closes the Launcher (BUG-O34).
            viewModel.isFilterPopoverVisible = false
        } else {
            hide()
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Escape / CMD+W
        if event.keyCode == 53 || (mods == .command && chars == "w") {
            handleEscape()
            return true
        }

        // Enter (held-Return auto-repeat must never confirm or re-run an action)
        if event.keyCode == 36 && mods.isEmpty {
            if !event.isARepeat {
                viewModel.executeSelectedAction()
            }
            return true
        }

        // Tab / Shift+Tab
        if event.keyCode == 48 {
            if mods.contains(.shift) {
                viewModel.exitSecondaryModeOrNavigateUp()
            } else {
                viewModel.enterSecondaryModeForSelection()
            }
            return true
        }

        // Up / Down / Ctrl+P / Ctrl+N / CMD+Up/Down
        if event.keyCode == 125 || (mods == .control && chars == "n") {
            if mods.contains(.command) {
                viewModel.moveSelection(delta: 6)
            } else {
                viewModel.moveSelection(delta: 1)
            }
            return true
        }
        if event.keyCode == 126 || (mods == .control && chars == "p") {
            if viewModel.queryText.isEmpty {
                viewModel.recallHistory(older: true)
            } else if mods.contains(.command) {
                viewModel.moveSelection(delta: -6)
            } else {
                viewModel.moveSelection(delta: -1)
            }
            return true
        }

        // Left / Right (dock cycling or file nav)
        if event.keyCode == 123 && mods.isEmpty {
            if viewModel.inlineFilePath != nil {
                viewModel.exitSecondaryModeOrNavigateUp()
            } else {
                viewModel.moveDockSelection(delta: -1)
            }
            return true
        }
        if event.keyCode == 124 && mods.isEmpty {
            if viewModel.inlineFilePath != nil {
                viewModel.enterSecondaryModeForSelection()
            } else {
                viewModel.moveDockSelection(delta: 1)
            }
            return true
        }

        // CMD+A fallback: if focus drifted off the search field in main search mode, restore focus and select all.
        if mods == .command && chars == "a",
           let p = panel,
           !(p.firstResponder is NSTextView),
           !(p.firstResponder is NSTextField),
           viewModel.activeExtensionID == nil {
            p.focusFirstEditableTextField(retryAsync: false)
            if let tv = p.firstResponder as? NSTextView {
                tv.selectAll(nil)
                return true
            }
            if let tf = p.firstResponder as? NSTextField {
                tf.selectText(nil)
                return true
            }
        }

        // CMD+K (expand dock), CMD+L (metadata), CMD+T (search mode), CMD+, (settings)
        if mods == .command {
            switch chars {
            case "k":
                viewModel.isDockExpanded.toggle()
                return true
            case "l":
                viewModel.isMetadataMode.toggle()
                return true
            case "t":
                viewModel.cycleSearchMode()
                return true
            case ",":
                viewModel.onOpenSettings?()
                return true
            case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                if let n = Int(chars) {
                    if !event.isARepeat { viewModel.executeRow(at: n) }
                    return true
                }
            case "q":
                if let idx = viewModel.activeDockActions.firstIndex(where: { $0.kind == .quitApp }) {
                    viewModel.executeSelectedAction(at: idx)
                    return true
                }
            case "r":
                if let idx = viewModel.activeDockActions.firstIndex(where: { $0.kind == .restartApp }) {
                    viewModel.executeSelectedAction(at: idx)
                    return true
                }
            case "e":
                if let idx = viewModel.activeDockActions.firstIndex(where: { $0.kind == .annotate }) {
                    viewModel.executeSelectedAction(at: idx)
                    return true
                }
            default:
                break
            }
        }

        // Option+1..9 dock execution
        if mods == .option, let n = Int(chars), (1...9).contains(n) {
            if !event.isARepeat { viewModel.executeSelectedAction(at: n - 1) }
            return true
        }

        return false
    }
}
