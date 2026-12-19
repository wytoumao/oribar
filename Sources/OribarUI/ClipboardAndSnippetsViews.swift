import AppKit
import Combine
import Foundation
import OribarCore
import SwiftUI

// MARK: - Thumbnail Decode Cache

private enum ClipboardThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 250
        return c
    }()

    static func image(forItemID id: String, data: Data) -> NSImage? {
        let key = "\(id)-\(data.count)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let decoded = NSImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
    }
}

// MARK: - Clipboard Composite Views (List Mode + Card Mode + Group Bar + Preview + Sequential)

public struct ClipboardGroupBarView: View {
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var showNewGroupPopover = false
    @UIState private var draftGroupName = ""
    @UIState private var draftGroupColor = "#34C759"

    private let paletteHexes = ["#6E6E73", "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#06B6D4", "#0284C7", "#5856D6", "#AF52DE", "#FF2D55"]

    public init(viewModel: ClipboardViewModel, tokens: ThemeTokens, language: String = SettingsStore.shared.snapshot.preferredLanguage) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        OribarScrollArea(.horizontal, showsIndicators: false, expandToFill: false) {
            HStack(spacing: 6) {
                groupChip(
                    id: nil,
                    name: OribarL10n.pick(en: "All", zh: "全部", language: language),
                    colorHex: "#6E6E73",
                    isSelected: viewModel.selectedGroupID == nil
                )

                ForEach(viewModel.groups) { grp in
                    groupChip(
                        id: grp.id,
                        name: grp.name,
                        colorHex: grp.colorHex,
                        isSelected: viewModel.selectedGroupID == grp.id
                    )
                }

                Spacer(minLength: 4)

                Button {
                    showNewGroupPopover.toggle()
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showNewGroupPopover) {
                    newGroupPopoverContent
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(width: ClipboardGeometry.groupPillSize.width, height: ClipboardGeometry.groupPillSize.height)
        .oribarSurface(tokens: tokens, cornerRadius: tokens.style == .glass ? 12 : 9)
    }

    private func groupChip(id: String?, name: String, colorHex: String, isSelected: Bool) -> some View {
        Button {
            viewModel.selectedGroupID = id
            viewModel.reload(selectFirst: true)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(hex: colorHex))
                    .frame(width: 8, height: 8)
                Text(name)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(isSelected ? tokens.primaryText.swiftUIColor.opacity(0.11) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var newGroupPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(OribarL10n.pick(en: "New Group", zh: "新建分组", language: language))
                .font(.system(size: 12.5, weight: .semibold))
            OribarTextField(OribarL10n.pick(en: "Group name", zh: "分组名称", language: language), text: $draftGroupName, isRoundedBorder: true)
                .frame(width: 190)

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 6), count: 5), spacing: 6) {
                ForEach(paletteHexes, id: \.self) { hex in
                    Button {
                        draftGroupColor = hex
                    } label: {
                        ZStack {
                            Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                            if draftGroupColor == hex {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            OribarPillButton(OribarL10n.pick(en: "Create", zh: "创建", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) {
                let name = draftGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let newGrp = ClipboardGroupDTO(name: name, colorHex: draftGroupColor)
                viewModel.groups.append(newGrp)
                if let service = viewModel.service {
                    Task { await service.createGroup(name: name, colorHex: draftGroupColor) }
                }
                draftGroupName = ""
                showNewGroupPopover = false
            }
            .frame(maxWidth: .infinity)
        }
        .padding(12)
    }
}

public struct ClipboardSearchPillView: View {
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let language: String
    public var forceShowFilterMenu: Bool
    public var forceShowGearMenu: Bool

    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @UIState private var showFilterMenu = false
    @UIState private var showGearMenu = false
    @FocusState private var isSearchFocused: Bool

    public init(
        viewModel: ClipboardViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        forceShowFilterMenu: Bool = false,
        forceShowGearMenu: Bool = false
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.forceShowFilterMenu = forceShowFilterMenu
        self.forceShowGearMenu = forceShowGearMenu
    }

    public var body: some View {
        HStack(spacing: 8) {
            WindowDragGrip(
                color: tokens.secondaryText.swiftUIColor,
                tooltip: OribarL10n.pick(en: "Drag to move", zh: "拖动以移动窗口", language: language)
            )
            .padding(.trailing, -2)

            OribarTextField(
                OribarL10n.pick(en: "Search Oribar Clipboard History", zh: "搜索 Oribar 历史剪贴板", language: language),
                text: $viewModel.query,
                font: .system(size: 14),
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
            .onChange(of: viewModel.query) { _, _ in
                viewModel.hasExplicitSelectionInSession = false
                viewModel.reload(selectFirst: true)
            }

            Spacer(minLength: 4)

            HeaderCircleIconButton(
                systemName: "line.3.horizontal.decrease.circle",
                isActive: viewModel.selectedKind != .all || showFilterMenu,
                tokens: tokens,
                tooltip: OribarL10n.pick(en: "Filter Type (⌥1–⌥6)", zh: "类型筛选 (⌥1–⌥6)", language: language)
            ) {
                showFilterMenu.toggle()
            }
            .popover(isPresented: $showFilterMenu) {
                ClipboardTypeFilterMenu(viewModel: viewModel, tokens: tokens, language: language) {
                    showFilterMenu = false
                }
            }

            HeaderCircleIconButton(
                systemName: "gearshape",
                isActive: showGearMenu,
                tokens: tokens,
                tooltip: OribarL10n.pick(en: "Clipboard Options", zh: "剪贴板设置", language: language)
            ) {
                showGearMenu.toggle()
            }
            .popover(isPresented: $showGearMenu) {
                ClipboardGearMenuPopover(viewModel: viewModel, tokens: tokens, language: language) {
                    showGearMenu = false
                }
            }

            HeaderCircleIconButton(
                systemName: viewModel.isPinned ? "pin.fill" : "pin",
                isActive: viewModel.isPinned,
                tokens: tokens,
                tooltip: OribarL10n.pick(en: "Pin Clipboard Window (⌥⌘P)", zh: "置顶窗口 (⌥⌘P)", language: language)
            ) {
                viewModel.isPinned.toggle()
            }
        }
        .padding(.horizontal, 12)
        .frame(width: ClipboardGeometry.searchPillSize.width, height: ClipboardGeometry.searchPillSize.height)
        .background { if !isOffscreenSnapshot { WindowDragRegion() } }
        .oribarSurface(tokens: tokens, cornerRadius: tokens.style == .glass ? 14 : 10)
    }
}

public struct ClipboardTypeFilterMenu: View {
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let language: String
    public let onPick: () -> Void

    public init(viewModel: ClipboardViewModel, tokens: ThemeTokens, language: String, onPick: @escaping () -> Void) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.onPick = onPick
    }

    public var body: some View {
        VStack(spacing: 1) {
            ForEach(ClipboardItemKind.allCases, id: \.self) { kind in
                Button {
                    viewModel.selectedKind = kind
                    viewModel.reload(selectFirst: true)
                    onPick()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: viewModel.selectedKind == kind ? "checkmark" : "")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 14)
                        Text(OribarL10n.isChinese(language) ? kind.chineseDisplayName : kind.displayName)
                            .font(.system(size: 12.5))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        Spacer()
                        Text("⌥\(kind.optionNumber)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 5)
        .frame(width: 145)
        .background(tokens.cardBackground.swiftUIColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tokens.divider.swiftUIColor.opacity(0.75), lineWidth: 0.75)
        )
    }
}

public struct ClipboardGearMenuPopover: View {
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let language: String
    public let onClose: () -> Void

    public init(viewModel: ClipboardViewModel, tokens: ThemeTokens, language: String, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            menuRow(
                icon: viewModel.isPaused ? "play.circle" : "pause.circle",
                title: viewModel.isPaused
                    ? OribarL10n.pick(en: "Resume Recording", zh: "继续记录", language: language)
                    : OribarL10n.pick(en: "Pause Recording", zh: "暂停记录", language: language)
            ) {
                viewModel.isPaused.toggle()
                onClose()
            }

            menuRow(
                icon: "list.number",
                title: OribarL10n.pick(en: "Sequential Pasteboard", zh: "顺序剪贴板", language: language),
                shortcut: "⌘T"
            ) {
                viewModel.isSequentialModeActive.toggle()
                onClose()
            }

            Divider().padding(.vertical, 4)

            Text(OribarL10n.pick(en: "View Mode", zh: "视图", language: language))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)

            viewModeRow(.dynamicList, icon: "list.bullet", title: OribarL10n.pick(en: "Dynamic List View", zh: "列表视图", language: language))
            viewModeRow(.fixedList, icon: "list.dash", title: OribarL10n.pick(en: "Fixed-Row List", zh: "固定行高列表", language: language))
            viewModeRow(.card, icon: "rectangle.split.3x1", title: OribarL10n.pick(en: "Card View", zh: "卡片视图", language: language))

            Divider().padding(.vertical, 4)

            menuRow(
                icon: "folder",
                title: viewModel.showGroupBar
                    ? OribarL10n.pick(en: "Hide Group Bar", zh: "隐藏分组栏", language: language)
                    : OribarL10n.pick(en: "Always Show Groups", zh: "始终显示分组", language: language)
            ) {
                viewModel.showGroupBar.toggle()
                onClose()
            }

            menuRow(
                icon: "gearshape",
                title: OribarL10n.pick(en: "Preferences…", zh: "剪贴板偏好设置…", language: language)
            ) {
                viewModel.onOpenSettings?()
                onClose()
            }
        }
        .padding(.vertical, 6)
        .frame(width: 210)
    }

    private func viewModeRow(_ mode: ClipboardViewMode, icon: String, title: String) -> some View {
        Button {
            viewModel.viewMode = mode
            SettingsStore.shared.update { $0.clipboardViewMode = mode }
            onClose()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: viewModel.viewMode == mode ? "checkmark" : "")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 14)
                Image(systemName: icon)
                    .font(.system(size: 12))
                Text(title)
                    .font(.system(size: 12.5))
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func menuRow(icon: String, title: String, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Clipboard List Panel (400 × 542 pt)

public struct ClipboardListPanelView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let modifierState: ModifierHoldState
    public let language: String

    public init(
        viewModel: ClipboardViewModel,
        tokens: ThemeTokens,
        modifierState: ModifierHoldState = .none,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.modifierState = modifierState
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let editing = viewModel.editingItem {
                ClipboardInlineEditorView(
                    item: editing,
                    tokens: tokens,
                    language: language,
                    onCancel: { viewModel.editingItem = nil },
                    onSave: { updatedText in
                        viewModel.commitInlineEdit(itemID: editing.id, newText: updatedText)
                    }
                )
            } else {
                if let pendingCount = viewModel.pendingClearUnpinnedCount {
                    clearUnpinnedConfirmationBanner(count: pendingCount)
                }
                if isOffscreenSnapshot {
                    OribarScrollArea {
                        listRowsContent
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            listRowsContent
                        }
                        .onChange(of: viewModel.focusedItemID) { _, newID in
                            guard let newID else { return }
                            withAnimation(.easeOut(duration: 0.10)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }

                if viewModel.selectedItemIDs.count > 1 {
                    mergePasteBar
                }

                Rectangle()
                    .fill(tokens.divider.swiftUIColor)
                    .frame(height: 1)

                HStack {
                    let selectedCount = viewModel.items.isEmpty ? 0 : max(1, viewModel.selectedItemIDs.count)
                    Text(
                        OribarL10n.isChinese(language)
                            ? "已选 \(selectedCount) 项，总共 \(viewModel.items.count) 项"
                            : "Selected \(selectedCount), Total \(viewModel.items.count)"
                    )
                    .font(.system(size: 11))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)

                    Spacer()

                    Button {
                        viewModel.showShortcutsPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(OribarL10n.pick(en: "Shortcuts", zh: "快捷键", language: language))
                            Image(systemName: "questionmark.circle")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $viewModel.showShortcutsPopover) {
                        clipboardShortcutsGuide
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
            }
        }
        .frame(width: ClipboardGeometry.listPanelSize.width, height: ClipboardGeometry.listPanelSize.height)
        .oribarSurface(tokens: tokens)
    }

    private var listRowsContent: some View {
        OribarLazyVStack(spacing: 4) {
            ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { idx, item in
                let isSelected = (viewModel.focusedItemID == item.id) || (viewModel.focusedItemID == nil && idx == 0)
                ClipboardListRowView(
                    item: item,
                    rowIndex: idx,
                    isSelected: isSelected,
                    isFixedRow: viewModel.viewMode == .fixedList,
                    showCommandBadge: modifierState.isCommandHeld && idx < 9,
                    tokens: tokens,
                    onEdit: { if viewModel.canInlineEdit(item) { viewModel.editingItem = item } },
                    onPreview: { viewModel.isPreviewPopoverVisible.toggle() }
                )
                .id(item.id)
                .onTapGesture {
                    viewModel.handleRowClick(item)
                }
                .contextMenu {
                    clipboardContextMenu(for: item)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var mergePasteBar: some View {
        HStack(spacing: 8) {
            Text("\(viewModel.selectedItemIDs.count) items selected")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tokens.accent.swiftUIColor)
            Spacer()
            OribarPillButton("Merge (Newline)", isProminent: true, tint: tokens.accent.swiftUIColor) {
                let chosen = viewModel.items.filter { viewModel.selectedItemIDs.contains($0.id) }
                if let service = viewModel.service {
                    Task { await service.pasteMerged(items: chosen, separator: "\n", ascending: true) }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(tokens.accent.swiftUIColor.opacity(0.08))
    }

    @ViewBuilder
    private func clipboardContextMenu(for item: ClipboardEntryDTO) -> some View {
        Button("Paste") {
            viewModel.focusedItemID = item.id
            viewModel.pasteFocused(plainText: nil)
        }
        Button("Copy (⌘C)") {
            viewModel.focusedItemID = item.id
            viewModel.copyFocused()
        }
        Button("Paste as Plain Text (⌥V)") {
            viewModel.focusedItemID = item.id
            viewModel.pasteFocused(plainText: true)
        }
        Button("Preview (⌥P)") { viewModel.isPreviewPopoverVisible.toggle() }
        Button(item.isPinned ? "Unpin (⌘P)" : "Pin (⌘P)") {
            if let idx = viewModel.items.firstIndex(where: { $0.id == item.id }) {
                viewModel.items[idx].isPinned.toggle()
            }
            if let service = viewModel.service {
                Task { await service.togglePin(itemID: item.id) }
            }
        }
        Divider()
        if let path = item.imagePath {
            Button("Annotate Image") { viewModel.onAnnotateImage?(path) }
        }
        Button("Pin to Desktop") { viewModel.onPinToDesktop?(item) }
        Button("Convert to Stack Clipboard") {
            viewModel.sequentialQueue.append(item)
            viewModel.isSequentialModeActive = true
        }
        Button("Splitlines to Stack Clipboard") {
            let lines = item.text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            for line in lines {
                viewModel.sequentialQueue.append(ClipboardEntryDTO(kind: .text, text: line, sourceAppName: item.sourceAppName))
            }
            viewModel.isSequentialModeActive = true
        }
        Button("Create Snippet") { viewModel.onCreateSnippet?(item) }
        if !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button(OribarL10n.pick(en: "Save to Vault & Remove", zh: "加密存入保险库并清除", language: language)) {
                viewModel.onSaveToVault?(item)
            }
        }
        Divider()
        Button("Delete (⌘⌫)", role: .destructive) {
            viewModel.items.removeAll { $0.id == item.id }
            if let service = viewModel.service {
                Task { await service.delete(itemID: item.id) }
            }
        }
        Button("Clear Unpinned… (⇧⌘⌫)", role: .destructive) {
            viewModel.requestClearUnpinned()
        }
    }

    private func clearUnpinnedConfirmationBanner(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundColor(Color(hex: "#FF9500"))
            Text(viewModel.hasActiveListFilter
                 ? OribarL10n.pick(en: "Clear \(count) unpinned item(s) in this filter?", zh: "清空当前筛选中的 \(count) 条未置顶记录？", language: language)
                 : OribarL10n.pick(en: "Clear \(count) unpinned item(s)?", zh: "清空 \(count) 条未置顶记录？", language: language))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(tokens.primaryText.swiftUIColor)
                .lineLimit(1)
            Spacer(minLength: 4)
            OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                viewModel.cancelClearUnpinned()
            }
            OribarPillButton(OribarL10n.pick(en: "Clear", zh: "清空", language: language), isProminent: true, isDestructive: true) {
                viewModel.confirmClearUnpinned()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tokens.cardBackground.swiftUIColor.opacity(0.9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(OribarL10n.pick(en: "Confirm Clear Unpinned", zh: "确认清空未置顶", language: language))
    }

    private var clipboardShortcutsGuide: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(OribarL10n.pick(en: "Clipboard Shortcuts", zh: "剪贴板快捷键", language: language))
                .font(.system(size: 13, weight: .semibold))
                .padding(.bottom, 4)
            shortcutLine("Copy / Paste", "⌘C / ↩ / ⌘V")
            shortcutLine("Paste Plain / Formatted", "↩ / ⌘↩")
            shortcutLine("Always Plain Text", "⌥V")
            shortcutLine("Pin Item / Window", "⌘P / ⌥⌘P")
            shortcutLine("Preview Popover", "⌥P / Space")
            shortcutLine("Inline Edit", "⌘E")
            shortcutLine("Sequential Pasteboard", "⌘T")
            shortcutLine("Filter Categories", "⌥1..6")
            shortcutLine("Delete / Clear Unpinned", "⌘⌫ / ⇧⌘⌫")
        }
        .padding(14)
        .frame(width: 260)
    }

    private func shortcutLine(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Text(keys)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
        }
    }
}

public struct ClipboardListRowView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let item: ClipboardEntryDTO
    public let rowIndex: Int
    public let isSelected: Bool
    public let isFixedRow: Bool
    public let showCommandBadge: Bool
    public let tokens: ThemeTokens
    public let onEdit: () -> Void
    public let onPreview: () -> Void

    public init(
        item: ClipboardEntryDTO,
        rowIndex: Int,
        isSelected: Bool,
        isFixedRow: Bool,
        showCommandBadge: Bool,
        tokens: ThemeTokens,
        onEdit: @escaping () -> Void,
        onPreview: @escaping () -> Void
    ) {
        self.item = item
        self.rowIndex = rowIndex
        self.isSelected = isSelected
        self.isFixedRow = isFixedRow
        self.showCommandBadge = showCommandBadge
        self.tokens = tokens
        self.onEdit = onEdit
        self.onPreview = onPreview
    }

    public var body: some View {
        let fg = isSelected ? tokens.activeSelectionText.swiftUIColor : tokens.primaryText.swiftUIColor
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                if showCommandBadge {
                    KeycapBadgeView("\(rowIndex + 1)", tokens: tokens, size: 16)
                }
                leadingBadge
            }

            rowBody(foreground: fg)

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundColor(isSelected ? .white.opacity(0.9) : tokens.accent.swiftUIColor)
            }

            if isSelected {
                HStack(spacing: 6) {
                    if item.kind != .image && item.kind != .file {
                        Button(action: onEdit) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 13))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: onPreview) {
                        Image(systemName: "eye")
                            .font(.system(size: 13))
                            .foregroundColor(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isFixedRow ? 0 : 8)
        .frame(minHeight: isFixedRow ? ClipboardGeometry.fixedRowHeight : 38)
        .frame(height: isFixedRow ? ClipboardGeometry.fixedRowHeight : nil)
        .background(
            RoundedRectangle(cornerRadius: tokens.rowCornerRadius, style: .continuous)
                .fill(isSelected ? tokens.activeSelectionBackground.swiftUIColor : tokens.cardBackground.swiftUIColor.opacity(0.55))
        )
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var leadingBadge: some View {
        if item.kind == .color, let hex = item.colorHex {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5))
        } else if let iconPath = item.sourceAppIconPath, let appIcon = IconCache.icon(forFile: iconPath) {
            Image(nsImage: appIcon)
                .resizable()
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            Image(systemName: kindSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isSelected ? .white : tokens.accent.swiftUIColor)
                .frame(width: 18, height: 18)
        }
    }

    @ViewBuilder
    private func rowBody(foreground: Color) -> some View {
        switch item.kind {
        case .image:
            HStack(spacing: 8) {
                if let data = item.thumbnailImageData, let nsImage = ClipboardThumbnailCache.image(forItemID: item.id, data: data) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: isFixedRow ? 34 : 58, height: isFixedRow ? 30 : 44)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else {
                    OribarBrandIcon(size: isFixedRow ? 30 : 44, variant: isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant)
                }
                if !item.text.isEmpty {
                    Text(item.text)
                        .font(.system(size: 12))
                        .foregroundColor(foreground.opacity(0.9))
                        .lineLimit(1)
                }
            }
        case .color:
            Text(item.colorHex ?? item.text)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundColor(foreground)
        case .file:
            HStack(spacing: 6) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 12))
                    .foregroundColor(foreground.opacity(0.85))
                Text(item.text)
                    .font(.system(size: 12.5))
                    .foregroundColor(foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        default:
            Text(item.text)
                .font(.system(size: 12.5))
                .foregroundColor(foreground)
                .lineLimit(isFixedRow ? 2 : 5)
                .truncationMode(.tail)
        }
    }

    private var kindSymbol: String {
        switch item.kind {
        case .all, .text: return "doc.text"
        case .image: return "photo"
        case .file: return "folder"
        case .link: return "safari.fill"
        case .color: return "paintpalette.fill"
        }
    }
}

// MARK: - Clipboard Card Strip View (830 × 207 pt)

public struct ClipboardCardStripView: View {
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let language: String
    public var forceShowFilterMenu: Bool

    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot

    /// Open state lives in the view model so the window controller can close it on Esc / hide (BUG-O34).
    private var showFilterMenu: Bool { viewModel.isCardFilterMenuVisible }

    public init(
        viewModel: ClipboardViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        forceShowFilterMenu: Bool = false
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.forceShowFilterMenu = forceShowFilterMenu
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                WindowDragGrip(
                    color: tokens.secondaryText.swiftUIColor,
                    tooltip: OribarL10n.pick(en: "Drag to move", zh: "拖动以移动窗口", language: language)
                )
                .padding(.trailing, -4)

                OribarTextField(
                    OribarL10n.pick(en: "Search Oribar Clipboard History", zh: "搜索 Oribar 历史剪贴板", language: language),
                    text: $viewModel.query,
                    font: .system(size: 14),
                    foregroundColor: tokens.primaryText.swiftUIColor,
                    placeholderColor: tokens.secondaryText.swiftUIColor.opacity(0.65),
                    caretColor: tokens.accent.swiftUIColor
                )

                Spacer()

                HeaderCircleIconButton(
                    systemName: "line.3.horizontal.decrease.circle",
                    isActive: viewModel.selectedKind != .all || showFilterMenu || forceShowFilterMenu,
                    tokens: tokens
                ) {
                    viewModel.isCardFilterMenuVisible.toggle()
                }
                HeaderCircleIconButton(systemName: "gearshape", tokens: tokens) {
                    viewModel.onOpenSettings?()
                }
                HeaderCircleIconButton(systemName: viewModel.isPinned ? "pin.fill" : "pin", isActive: viewModel.isPinned, tokens: tokens) {
                    viewModel.isPinned.toggle()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background { if !isOffscreenSnapshot { WindowDragRegion() } }

            OribarScrollArea(.horizontal, showsIndicators: false) {
                HStack(spacing: ClipboardGeometry.cardSpacing) {
                    ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { idx, item in
                        let isSelected = (viewModel.focusedItemID == item.id) || (viewModel.focusedItemID == nil && idx == 0)
                        ClipboardCardCell(item: item, isSelected: isSelected, tokens: tokens)
                            .onTapGesture {
                                viewModel.handleRowClick(item)
                            }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        // `.top`: with no results the (collapsed) card list must not let the stack re-center the search row (BUG-O31).
        .frame(width: ClipboardGeometry.cardStripSize.width, height: ClipboardGeometry.cardStripSize.height, alignment: .top)
        .oribarSurface(tokens: tokens, cornerRadius: tokens.style == .glass ? 18 : 14)
        .overlay(alignment: .topTrailing) {
            if showFilterMenu || forceShowFilterMenu {
                ZStack(alignment: .topTrailing) {
                    OverlayPopoverDismissBackdrop { viewModel.isCardFilterMenuVisible = false }
                    ClipboardTypeFilterMenu(viewModel: viewModel, tokens: tokens, language: language) {
                        viewModel.isCardFilterMenuVisible = false
                    }
                    .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 6)
                    .offset(x: -44, y: 38)
                }
            }
        }
    }
}

public struct ClipboardCardCell: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let item: ClipboardEntryDTO
    public let isSelected: Bool
    public let tokens: ThemeTokens

    public init(item: ClipboardEntryDTO, isSelected: Bool, tokens: ThemeTokens) {
        self.item = item
        self.isSelected = isSelected
        self.tokens = tokens
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let iconPath = item.sourceAppIconPath, let appIcon = IconCache.icon(forFile: iconPath) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Image(systemName: iconForKind)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(tokens.accent.swiftUIColor)
                        .frame(width: 18, height: 18)
                }
                Spacer()
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundColor(tokens.accent.swiftUIColor)
                }
            }

            switch item.kind {
            case .color:
                VStack(spacing: 10) {
                    Spacer()
                    Circle()
                        .fill(Color(hex: item.colorHex ?? tokens.accent.hexString))
                        .frame(width: 42, height: 42)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 2))
                        .shadow(color: Color.black.opacity(0.12), radius: 3)
                    Text(item.colorHex ?? item.text)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            case .image:
                VStack {
                    Spacer()
                    if let data = item.thumbnailImageData, let img = ClipboardThumbnailCache.image(forItemID: item.id, data: data) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        OribarBrandIcon(size: 72, variant: isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            case .file:
                VStack(spacing: 8) {
                    Text(item.text)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .lineLimit(2)
                    Spacer()
                    Image(systemName: "externaldrive.fill.badge.checkmark")
                        .font(.system(size: 36))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            default:
                Text(item.text)
                    .font(.system(size: 11))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(10)
        .frame(width: ClipboardGeometry.cardSize.width, height: ClipboardGeometry.cardSize.height)
        .background(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .fill(tokens.cardBackground.swiftUIColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? tokens.accent.swiftUIColor : tokens.divider.swiftUIColor.opacity(0.7),
                    lineWidth: isSelected ? 2 : 1
                )
        )
    }

    private var iconForKind: String {
        switch item.kind {
        case .link: return "safari.fill"
        case .image: return "photo.fill"
        case .file: return "folder.fill"
        case .color: return "paintpalette.fill"
        default: return "doc.text.fill"
        }
    }
}

// MARK: - Floating Preview Popover (332 × 265), Inline Editor & Sequential Pasteboard

public struct ClipboardFloatingPreviewPopover: View {
    public let item: ClipboardEntryDTO
    public let tokens: ThemeTokens
    public let language: String

    public init(
        item: ClipboardEntryDTO,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.item = item
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            OribarScrollArea {
                if item.kind == .color, let hex = item.colorHex {
                    VStack(spacing: 12) {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 84, height: 84)
                        Text(hex)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity)
                } else if item.kind == .image {
                    let fullImg = item.imagePath.flatMap { NSImage(contentsOfFile: $0) }
                        ?? item.thumbnailImageData.flatMap { ClipboardThumbnailCache.image(forItemID: item.id, data: $0) }
                    VStack(spacing: 10) {
                        if let img = fullImg {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(
                                    maxWidth: ClipboardGeometry.previewPopoverSize.width - 28,
                                    maxHeight: ClipboardGeometry.previewPopoverSize.height - 64
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        if !item.text.isEmpty {
                            Text(item.text)
                                .font(.system(size: 12))
                                .foregroundColor(tokens.primaryText.swiftUIColor)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                } else {
                    Text(item.text)
                        .font(.system(size: 12.5))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack {
                let kindLabel = OribarL10n.isChinese(language) ? item.kind.chineseDisplayName : item.kind.displayName
                Text("\(item.sourceAppName) · \(kindLabel)")
                Spacer()
                Text(OribarL10n.isChinese(language) ? "\(item.text.count) 字符" : "\(item.text.count) chars")
            }
            .font(.system(size: 11))
            .foregroundColor(tokens.secondaryText.swiftUIColor)
            .padding(.horizontal, 12)
            .frame(height: 28)
        }
        .frame(width: ClipboardGeometry.previewPopoverSize.width, height: ClipboardGeometry.previewPopoverSize.height)
        .oribarSurface(tokens: tokens, cornerRadius: tokens.style == .glass ? 14 : 10)
    }
}

public struct ClipboardInlineEditorView: View {
    public let item: ClipboardEntryDTO
    public let tokens: ThemeTokens
    public let language: String
    public let onCancel: () -> Void
    public let onSave: (String) -> Void

    @UIState private var draftText: String

    public init(
        item: ClipboardEntryDTO,
        tokens: ThemeTokens,
        language: String,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String) -> Void
    ) {
        self.item = item
        self.tokens = tokens
        self.language = language
        self.onCancel = onCancel
        self.onSave = onSave
        self._draftText = UIState(initialValue: item.text)
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(OribarL10n.pick(en: "Edit Clip", zh: "编辑剪贴板内容", language: language))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                Spacer()
                Text("⌘↩ Save · Esc Cancel")
                    .font(.system(size: 11))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
            }

            OribarTextEditor(text: $draftText, font: .system(size: 13), foregroundColor: tokens.primaryText.swiftUIColor)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tokens.cardBackground.swiftUIColor.opacity(0.85))
                )

            HStack {
                Spacer()
                OribarPillButton("Cancel", action: onCancel)
                OribarPillButton("Save", isProminent: true, tint: tokens.accent.swiftUIColor) { onSave(draftText) }
            }
        }
        .padding(14)
    }
}

/// Sequential Pasteboard (`顺序粘贴板`).
public struct SequentialPasteboardView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: ClipboardViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(OribarL10n.pick(en: "Sequential Pasteboard", zh: "顺序粘贴板", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                Spacer()

                if isOffscreenSnapshot {
                    HeaderCircleIconButton(systemName: "arrow.uturn.backward.circle", tokens: tokens) {}
                } else {
                    Menu {
                        Picker("Order", selection: $viewModel.sequentialOrder) {
                            Text("First Copy First Paste").tag(SequentialPasteOrder.fifo)
                            Text("First Copy Last Paste").tag(SequentialPasteOrder.lifo)
                        }
                        Picker("Paste Mode", selection: $viewModel.sequentialBehavior) {
                            Text("Paste & Remove").tag(SequentialPasteBehavior.pasteAndRemove)
                            Text("Paste Only").tag(SequentialPasteBehavior.pasteOnly)
                        }
                        Toggle("Close When Empty", isOn: $viewModel.autoCloseWhenQueueEmpty)
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .font(.system(size: 13))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 24, height: 24)
                }

                HeaderCircleIconButton(systemName: "gearshape", tokens: tokens) {
                    viewModel.onOpenSettings?()
                }
                HeaderCircleIconButton(systemName: "pin.fill", isActive: true, tokens: tokens) {
                    viewModel.isPinned.toggle()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            if viewModel.sequentialQueue.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 40))
                        .foregroundColor(tokens.secondaryText.swiftUIColor.opacity(0.6))
                    Text(OribarL10n.pick(en: "Empty Queue", zh: "无内容", language: language))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)

                    VStack(spacing: 8) {
                        legendRow(OribarL10n.pick(en: "Copy Content", zh: "复制内容", language: language), ["⌘", "C"])
                        legendRow(OribarL10n.pick(en: "Sequential Paste", zh: "顺序粘贴", language: language), ["⌘", "V"])
                        legendRow(OribarL10n.pick(en: "Switch Mode", zh: "切换剪贴板模式", language: language), ["⌘", "T"])
                    }
                    .padding(.top, 4)
                    Spacer()
                }
            } else {
                OribarScrollArea {
                    OribarLazyVStack(spacing: 6) {
                        ForEach(Array(viewModel.sequentialQueue.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 10) {
                                KeycapOutlineBadge("\(idx + 1)", tokens: tokens, size: 20)
                                Text(item.text)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(tokens.primaryText.swiftUIColor)
                                    .lineLimit(2)
                                Spacer()
                                Button {
                                    viewModel.sequentialQueue.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .font(.system(size: 12))
                                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: tokens.rowCornerRadius, style: .continuous)
                                    .fill(tokens.cardBackground.swiftUIColor.opacity(0.62))
                            )
                            .padding(.horizontal, 10)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack {
                Label(
                    OribarL10n.isChinese(language)
                        ? "剩余 \(viewModel.sequentialQueue.count) 项"
                        : "\(viewModel.sequentialQueue.count) remaining",
                    systemImage: "line.3.horizontal.decrease"
                )
                .font(.system(size: 11))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                if !viewModel.sequentialQueue.isEmpty {
                    Button(OribarL10n.pick(en: "Clear", zh: "清空", language: language)) {
                        viewModel.sequentialQueue.removeAll()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(tokens.accent.swiftUIColor)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
        }
        .frame(width: 340, height: 480)
        .oribarSurface(tokens: tokens)
    }

    private func legendRow(_ title: String, _ keys: [String]) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .frame(width: 110, alignment: .trailing)
            ForEach(keys, id: \.self) { key in
                KeycapOutlineBadge(key, tokens: tokens, size: 18)
            }
        }
    }
}

/// Complete Clipboard composite window layout (Group Bar + 6pt + Search Pill + 8pt + List Panel + optional side Preview Popover).
public struct ClipboardCompositeSnapshotView: View {
    @ObservedObject public var viewModel: ClipboardViewModel
    public let tokens: ThemeTokens
    public let modifierState: ModifierHoldState
    public let language: String

    public init(
        viewModel: ClipboardViewModel,
        tokens: ThemeTokens,
        modifierState: ModifierHoldState = .none,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.modifierState = modifierState
        self.language = language
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                if viewModel.showGroupBar {
                    ClipboardGroupBarView(viewModel: viewModel, tokens: tokens, language: language)
                        .padding(.bottom, 6)
                }
                ClipboardSearchPillView(viewModel: viewModel, tokens: tokens, language: language)
                    .padding(.bottom, ClipboardGeometry.stackGap)
                ClipboardListPanelView(viewModel: viewModel, tokens: tokens, modifierState: modifierState, language: language)
            }

            if viewModel.isPreviewPopoverVisible, let focused = viewModel.focusedItem {
                ClipboardFloatingPreviewPopover(item: focused, tokens: tokens, language: language)
                    .padding(.top, viewModel.showGroupBar ? 82 : 48)
            }
        }
    }
}

// MARK: - Clipboard Window Controller (Stacked Separate Floating NSPanels)

@MainActor
private struct LiveClipboardGroupBarHostView: View {
    @ObservedObject var viewModel: ClipboardViewModel
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        ClipboardGroupBarView(
            viewModel: viewModel,
            tokens: themeManager.tokens,
            language: settingsStore.snapshot.preferredLanguage
        )
    }
}

@MainActor
private struct LiveClipboardSearchPillHostView: View {
    @ObservedObject var viewModel: ClipboardViewModel
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        ClipboardSearchPillView(
            viewModel: viewModel,
            tokens: themeManager.tokens,
            language: settingsStore.snapshot.preferredLanguage
        )
    }
}

@MainActor
private struct LiveClipboardListPanelHostView: View {
    @ObservedObject var viewModel: ClipboardViewModel
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var hotkeyManager: GlobalHotkeyManager
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        ClipboardListPanelView(
            viewModel: viewModel,
            tokens: themeManager.tokens,
            modifierState: hotkeyManager.modifierHoldState,
            language: settingsStore.snapshot.preferredLanguage
        )
    }
}

@MainActor
private struct LiveClipboardCardStripHostView: View {
    @ObservedObject var viewModel: ClipboardViewModel
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        ClipboardCardStripView(
            viewModel: viewModel,
            tokens: themeManager.tokens,
            language: settingsStore.snapshot.preferredLanguage
        )
    }
}

@MainActor
private struct LiveClipboardPreviewPopoverHostView: View {
    @ObservedObject var viewModel: ClipboardViewModel
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        if let focused = viewModel.focusedItem {
            ClipboardFloatingPreviewPopover(
                item: focused,
                tokens: themeManager.tokens,
                language: settingsStore.snapshot.preferredLanguage
            )
        }
    }
}

@MainActor
private struct LiveSequentialPasteboardHostView: View {
    @ObservedObject var viewModel: ClipboardViewModel
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        SequentialPasteboardView(
            viewModel: viewModel,
            tokens: themeManager.tokens,
            language: settingsStore.snapshot.preferredLanguage
        )
    }
}

@MainActor
public final class ClipboardWindowController {
    public let viewModel: ClipboardViewModel
    public let themeManager: ThemeManager
    public let hotkeyManager: GlobalHotkeyManager
    public let settingsStore: SettingsStore

    private var groupPanel: OribarFloatingPanel?
    private var searchPanel: OribarFloatingPanel?
    private var listPanel: OribarFloatingPanel?
    private var cardPanel: OribarFloatingPanel?
    private var previewPanel: OribarFloatingPanel?
    private var sequentialPanel: OribarFloatingPanel?
    private var keyMonitor: Any?
    private var previousFrontmostApp: NSRunningApplication?
    private var cancellables: Set<AnyCancellable> = []

    /// Where the user last dragged the list stack / card strip (session-only, like the launcher's remembered frame).
    private var rememberedListOrigin: CGPoint?
    private var rememberedCardOrigin: CGPoint?
    /// Origins of every visible stack panel at the moment a drag began; drag deltas are applied to these.
    private var stackDragStartOrigins: [ObjectIdentifier: CGPoint] = [:]

    public init(
        viewModel: ClipboardViewModel,
        themeManager: ThemeManager = .shared,
        hotkeyManager: GlobalHotkeyManager = .shared,
        settingsStore: SettingsStore = .shared
    ) {
        self.viewModel = viewModel
        self.themeManager = themeManager
        self.hotkeyManager = hotkeyManager
        self.settingsStore = settingsStore

        viewModel.onDismiss = { [weak self] in
            self?.hideAll(restorePreviousApp: true)
        }
        viewModel.onBeforeSystemPaste = { [weak self] performPaste in
            guard let self else {
                performPaste()
                return
            }
            let targetPID = self.viewModel.isPinned ? nil : self.previousFrontmostApp?.processIdentifier
            Task { @MainActor in
                if let targetPID {
                    for _ in 0..<10 {
                        if NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID {
                            break
                        }
                        try? await Task.sleep(nanoseconds: 16_000_000)
                    }
                } else {
                    try? await Task.sleep(nanoseconds: 40_000_000)
                }
                performPaste()
            }
        }

        themeManager.$tokens
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tokens in
                self?.syncPanelAppearances(isDark: tokens.isDark)
            }
            .store(in: &cancellables)

        viewModel.$viewMode
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.show()
            }
            .store(in: &cancellables)

        viewModel.$showGroupBar
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.syncGroupPanel()
            }
            .store(in: &cancellables)

        viewModel.$isSequentialModeActive
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.syncSequentialPanel()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            viewModel.$isPreviewPopoverVisible,
            viewModel.$focusedItemID
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] isPreviewVisible, _ in
            guard let self, self.isVisible else { return }
            if isPreviewVisible || (self.previewPanel?.isVisible == true) {
                self.syncPreviewPanel()
                if self.viewModel.isSequentialModeActive {
                    self.syncSequentialPanel()
                }
            }
        }
        .store(in: &cancellables)

        viewModel.$editingItem
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] editing in
                guard let self, self.isVisible, let lp = self.listPanel else { return }
                if editing != nil {
                    lp.becomesKeyOnlyIfNeeded = false
                    lp.makeKeyAndOrderFront(nil)
                    lp.focusFirstEditableTextField()
                } else {
                    lp.becomesKeyOnlyIfNeeded = true
                    if let sp = self.searchPanel, sp.isVisible {
                        sp.makeKeyAndOrderFront(nil)
                        sp.focusFirstEditableTextField()
                    }
                }
            }
            .store(in: &cancellables)
    }

    public var isVisible: Bool {
        (listPanel?.isVisible ?? false) || (cardPanel?.isVisible ?? false)
    }

    public func toggle() {
        if isVisible { hideAll(restorePreviousApp: true) } else { show() }
    }

    public func show() {
        stackHiddenByUser = false
        if !isVisible {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
                previousFrontmostApp = front
            }
            viewModel.hasExplicitSelectionInSession = false
        }

        let shouldSelectFirst = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if shouldSelectFirst {
            viewModel.focusedItemID = nil
            viewModel.selectedItemIDs = []
        }
        viewModel.reload(selectFirst: shouldSelectFirst)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let isDark = themeManager.tokens.isDark

        if viewModel.viewMode == .card {
            listPanel?.orderOut(nil)
            searchPanel?.orderOut(nil)
            groupPanel?.orderOut(nil)
            let size = ClipboardGeometry.cardStripSize
            let defaultOrigin = CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 110)
            let origin = rememberedCardOrigin.map {
                ClipboardGeometry.clampedOrigin($0, size: size, in: NSScreen.screens.map(\.visibleFrame))
            } ?? defaultOrigin
            let frame = CGRect(origin: origin, size: size)
            let panel: OribarFloatingPanel
            if let existing = cardPanel {
                panel = existing
            } else {
                let cp = OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
                cp.isMovableByWindowBackground = false
                cp.contentView = FirstMouseHostingView(rootView: LiveClipboardCardStripHostView(
                    viewModel: viewModel,
                    themeManager: themeManager,
                    settingsStore: settingsStore
                ))
                cardPanel = cp
                panel = cp
            }
            panel.syncAppearance(isDark: isDark)
            if panel.frame != frame {
                panel.setFrame(frame, display: true)
            }
            panel.onResignKeyCallback = { [weak self] in
                self?.handlePanelResignKey()
            }
            panel.onCancelOperation = { [weak self] in
                guard let self else { return }
                // First Esc closes only the card filter menu; the next one closes the clipboard (BUG-O34).
                if self.viewModel.isCardFilterMenuVisible {
                    self.viewModel.isCardFilterMenuVisible = false
                } else {
                    self.hideAll(restorePreviousApp: true)
                }
            }
            installStackDragHandlers(on: panel)
            syncAuxiliaryPanels()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.focusFirstEditableTextField()
        } else {
            cardPanel?.orderOut(nil)
            let listSize = ClipboardGeometry.listPanelSize
            let pillSize = ClipboardGeometry.searchPillSize
            let defaultOrigin = CGPoint(x: visible.midX - listSize.width / 2, y: visible.minY + 40)
            let listOrigin = rememberedListOrigin.map {
                ClipboardGeometry.clampedOrigin(
                    $0,
                    size: listSize,
                    topReserve: ClipboardGeometry.listStackTopReserve,
                    in: NSScreen.screens.map(\.visibleFrame)
                )
            } ?? defaultOrigin
            let x = listOrigin.x

            let listFrame = CGRect(x: x, y: listOrigin.y, width: listSize.width, height: listSize.height)
            let pillFrame = CGRect(x: x, y: listFrame.maxY + ClipboardGeometry.stackGap, width: pillSize.width, height: pillSize.height)

            let lp: OribarFloatingPanel
            if let existing = listPanel {
                lp = existing
            } else {
                let panel = OribarFloatingPanel(contentRect: listFrame, level: .popUpMenu)
                panel.becomesKeyOnlyIfNeeded = (viewModel.editingItem == nil)
                panel.isMovableByWindowBackground = false
                panel.contentView = FirstMouseHostingView(rootView: LiveClipboardListPanelHostView(
                    viewModel: viewModel,
                    themeManager: themeManager,
                    hotkeyManager: hotkeyManager,
                    settingsStore: settingsStore
                ))
                listPanel = panel
                lp = panel
            }
            lp.becomesKeyOnlyIfNeeded = (viewModel.editingItem == nil)
            lp.isMovableByWindowBackground = false
            lp.syncAppearance(isDark: isDark)
            if lp.frame != listFrame {
                lp.setFrame(listFrame, display: true)
            }
            lp.onResignKeyCallback = { [weak self] in
                self?.handlePanelResignKey()
            }
            lp.onCancelOperation = { [weak self] in
                self?.hideAll(restorePreviousApp: true)
            }
            installStackDragHandlers(on: lp)

            let sp: OribarFloatingPanel
            if let existing = searchPanel {
                sp = existing
            } else {
                let panel = OribarFloatingPanel(contentRect: pillFrame, level: .popUpMenu)
                panel.isMovableByWindowBackground = false
                panel.contentView = FirstMouseHostingView(rootView: LiveClipboardSearchPillHostView(
                    viewModel: viewModel,
                    themeManager: themeManager,
                    settingsStore: settingsStore
                ))
                searchPanel = panel
                sp = panel
            }
            sp.isMovableByWindowBackground = false
            sp.syncAppearance(isDark: isDark)
            if sp.frame != pillFrame {
                sp.setFrame(pillFrame, display: true)
            }
            sp.onResignKeyCallback = { [weak self] in
                self?.handlePanelResignKey()
            }
            sp.onCancelOperation = { [weak self] in
                self?.hideAll(restorePreviousApp: true)
            }
            installStackDragHandlers(on: sp)

            syncAuxiliaryPanels()
            lp.orderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            sp.makeKeyAndOrderFront(nil)
            sp.focusFirstEditableTextField()
        }

        installKeyMonitor()
    }

    public func hideAll(restorePreviousApp: Bool = false) {
        removeKeyMonitor()
        viewModel.isCardFilterMenuVisible = false
        // Hidden mid-drag (Esc / hotkey): drop the drag so a late mouse-up cannot re-show preview / sequential panels.
        stackHiddenByUser = true
        stackDragStartOrigins = [:]
        [groupPanel, searchPanel, listPanel, cardPanel, previewPanel, sequentialPanel].forEach { $0?.cancelUserDrag() }
        groupPanel?.orderOut(nil)
        searchPanel?.orderOut(nil)
        listPanel?.orderOut(nil)
        cardPanel?.orderOut(nil)
        previewPanel?.orderOut(nil)
        sequentialPanel?.orderOut(nil)
        if restorePreviousApp, let prev = previousFrontmostApp, !prev.isTerminated {
            prev.activate()
        }
    }

    // MARK: - Dragging the whole clipboard stack

    /// True from `hideAll` until the next `show()`: a late mouse-up must not leave panels on screen in between.
    private var stackHiddenByUser = false

    private var stackPanels: [OribarFloatingPanel] {
        [groupPanel, searchPanel, listPanel, cardPanel, previewPanel, sequentialPanel]
            .compactMap { $0 }
            .filter(\.isVisible)
    }

    /// Any stack panel that hosts a `WindowDragRegion` drags every visible clipboard panel together.
    private func installStackDragHandlers(on panel: OribarFloatingPanel) {
        panel.onCancelledDragReleased = { [weak self] in
            // Hidden mid-drag and now released: make sure nothing the release brought back stays on screen.
            guard let self, self.stackHiddenByUser else { return }
            let hide = { [weak self] in
                guard let self, self.stackHiddenByUser else { return }
                // Every panel, not just the ones AppKit reports as visible: the pressed window can be on screen
                // (window server) while `isVisible` is already false.
                [self.groupPanel, self.searchPanel, self.listPanel, self.cardPanel, self.previewPanel, self.sequentialPanel]
                    .forEach { $0?.orderOut(nil) }
            }
            hide()
            for delay in [0.0, 0.05, 0.15, 0.4, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: hide)
            }
        }
        panel.onUserDragBegan = { [weak self] in
            guard let self else { return }
            self.stackDragStartOrigins = Dictionary(
                uniqueKeysWithValues: self.stackPanels.map { (ObjectIdentifier($0), $0.frame.origin) }
            )
        }
        panel.onUserDragMoved = { [weak self, weak panel] origin in
            guard let self, let panel,
                  let sourceStart = self.stackDragStartOrigins[ObjectIdentifier(panel)] else { return }
            let dx = origin.x - sourceStart.x
            let dy = origin.y - sourceStart.y
            for other in self.stackPanels where other !== panel {
                guard let start = self.stackDragStartOrigins[ObjectIdentifier(other)] else { continue }
                other.setFrameOrigin(CGPoint(x: start.x + dx, y: start.y + dy))
            }
        }
        panel.onUserDragEnded = { [weak self] in
            guard let self else { return }
            self.stackDragStartOrigins = [:]
            guard self.isVisible else { return }
            if self.viewModel.viewMode == .card {
                if let cardPanel = self.cardPanel { self.rememberedCardOrigin = cardPanel.frame.origin }
            } else if let listPanel = self.listPanel {
                self.rememberedListOrigin = listPanel.frame.origin
            }
            // Re-evaluate which side the preview / sequential panels fit on at the new position.
            self.syncPreviewPanel()
            self.syncSequentialPanel()
        }
    }

    private func handlePanelResignKey() {
        guard !viewModel.isPinned else { return }
        // Keep clipboard panels open when focus transfers between stacked clipboard panels.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.viewModel.isPinned else { return }
            let ownPanels: [NSWindow?] = [self.groupPanel, self.searchPanel, self.listPanel, self.cardPanel, self.previewPanel, self.sequentialPanel]
            let keyWin = NSApp.keyWindow
            if !ownPanels.contains(where: { $0 != nil && $0 === keyWin }) {
                self.hideAll(restorePreviousApp: false)
            }
        }
    }

    private func syncPanelAppearances(isDark: Bool) {
        groupPanel?.syncAppearance(isDark: isDark)
        searchPanel?.syncAppearance(isDark: isDark)
        listPanel?.syncAppearance(isDark: isDark)
        cardPanel?.syncAppearance(isDark: isDark)
        previewPanel?.syncAppearance(isDark: isDark)
        sequentialPanel?.syncAppearance(isDark: isDark)
    }

    private func syncAuxiliaryPanels() {
        syncGroupPanel()
        syncPreviewPanel()
        syncSequentialPanel()
    }

    private func syncGroupPanel() {
        let isDark = themeManager.tokens.isDark
        if viewModel.viewMode != .card && viewModel.showGroupBar, let sp = searchPanel {
            let groupSize = ClipboardGeometry.groupPillSize
            let groupFrame = CGRect(
                x: sp.frame.minX,
                y: sp.frame.maxY + 6,
                width: groupSize.width,
                height: groupSize.height
            )
            let gp: OribarFloatingPanel
            if let existing = groupPanel {
                gp = existing
            } else {
                let panel = OribarFloatingPanel(contentRect: groupFrame, level: .popUpMenu)
                panel.becomesKeyOnlyIfNeeded = true
                panel.isMovableByWindowBackground = false
                panel.contentView = FirstMouseHostingView(rootView: LiveClipboardGroupBarHostView(
                    viewModel: viewModel,
                    themeManager: themeManager,
                    settingsStore: settingsStore
                ))
                groupPanel = panel
                gp = panel
            }
            gp.becomesKeyOnlyIfNeeded = true
            gp.isMovableByWindowBackground = false
            gp.syncAppearance(isDark: isDark)
            if gp.frame != groupFrame {
                gp.setFrame(groupFrame, display: true)
            }
            gp.onResignKeyCallback = { [weak self] in self?.handlePanelResignKey() }
            gp.onCancelOperation = { [weak self] in self?.hideAll(restorePreviousApp: true) }
            installStackDragHandlers(on: gp)
            gp.orderFront(nil)
        } else {
            groupPanel?.orderOut(nil)
        }
    }

    @discardableResult
    private func syncPreviewPanel() -> CGRect? {
        let screen = (viewModel.viewMode == .card ? cardPanel?.screen : listPanel?.screen) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        guard let anchorFrame = (viewModel.viewMode == .card ? cardPanel?.frame : listPanel?.frame),
              viewModel.isPreviewPopoverVisible,
              viewModel.focusedItem != nil else {
            previewPanel?.orderOut(nil)
            return nil
        }

        let pSize = ClipboardGeometry.previewPopoverSize
        let rightX = anchorFrame.maxX + 10
        let leftX = anchorFrame.minX - pSize.width - 10
        let px = (rightX + pSize.width <= visible.maxX - 8) ? rightX : max(visible.minX + 8, leftX)
        let py = max(visible.minY + 12, min(visible.maxY - pSize.height - 12, anchorFrame.maxY - pSize.height))
        let pFrame = CGRect(x: px, y: py, width: pSize.width, height: pSize.height)

        let pp: OribarFloatingPanel
        if let existing = previewPanel {
            pp = existing
        } else {
            let panel = OribarFloatingPanel(contentRect: pFrame, level: .popUpMenu)
            panel.becomesKeyOnlyIfNeeded = true
            panel.isMovableByWindowBackground = false
            panel.contentView = FirstMouseHostingView(rootView: LiveClipboardPreviewPopoverHostView(
                viewModel: viewModel,
                themeManager: themeManager,
                settingsStore: settingsStore
            ))
            previewPanel = panel
            pp = panel
        }
        pp.becomesKeyOnlyIfNeeded = true
        pp.isMovableByWindowBackground = false
        pp.syncAppearance(isDark: themeManager.tokens.isDark)
        if pp.frame != pFrame {
            pp.setFrame(pFrame, display: true)
        }
        pp.onResignKeyCallback = { [weak self] in self?.handlePanelResignKey() }
        pp.onCancelOperation = { [weak self] in self?.hideAll(restorePreviousApp: true) }
        installStackDragHandlers(on: pp)
        pp.orderFront(nil)
        return pFrame
    }

    private func syncSequentialPanel() {
        let screen = (viewModel.viewMode == .card ? cardPanel?.screen : listPanel?.screen) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        guard let anchorFrame = (viewModel.viewMode == .card ? cardPanel?.frame : listPanel?.frame),
              viewModel.isSequentialModeActive else {
            sequentialPanel?.orderOut(nil)
            return
        }

        let previewFrameUsed: CGRect? = (previewPanel?.isVisible == true) ? previewPanel?.frame : nil
        let sSize = CGSize(width: 340, height: 480)
        // Place it beside the whole list+preview group: the preview can sit on EITHER side of the list (it flips left
        // once the stack is dragged toward the right edge), so "right of the preview" could land on the list (BUG-O33).
        let groupMinX = min(anchorFrame.minX, previewFrameUsed?.minX ?? anchorFrame.minX)
        let groupMaxX = max(anchorFrame.maxX, previewFrameUsed?.maxX ?? anchorFrame.maxX)
        let sx: CGFloat
        if groupMaxX + 12 + sSize.width <= visible.maxX - 8 {
            sx = groupMaxX + 12
        } else {
            sx = max(visible.minX + 8, groupMinX - sSize.width - 12)
        }
        let sy = max(visible.minY + 12, min(visible.maxY - sSize.height - 12, anchorFrame.maxY - sSize.height))
        let sFrame = CGRect(x: sx, y: sy, width: sSize.width, height: sSize.height)

        let seqP: OribarFloatingPanel
        if let existing = sequentialPanel {
            seqP = existing
        } else {
            let panel = OribarFloatingPanel(contentRect: sFrame, level: .popUpMenu)
            panel.becomesKeyOnlyIfNeeded = true
            panel.isMovableByWindowBackground = false
            panel.contentView = FirstMouseHostingView(rootView: LiveSequentialPasteboardHostView(
                viewModel: viewModel,
                themeManager: themeManager,
                settingsStore: settingsStore
            ))
            sequentialPanel = panel
            seqP = panel
        }
        seqP.becomesKeyOnlyIfNeeded = true
        seqP.isMovableByWindowBackground = false
        seqP.syncAppearance(isDark: themeManager.tokens.isDark)
        if seqP.frame != sFrame {
            seqP.setFrame(sFrame, display: true)
        }
        seqP.onResignKeyCallback = { [weak self] in self?.handlePanelResignKey() }
        seqP.onCancelOperation = { [weak self] in self?.hideAll(restorePreviousApp: true) }
        installStackDragHandlers(on: seqP)
        seqP.orderFront(nil)
    }

    /// `true` when the search field (or its field editor) is first responder and holds query text.
    private var isEditingSearchQuery: Bool {
        guard !viewModel.query.isEmpty else { return false }
        let activeSearchPanel: OribarFloatingPanel? = (viewModel.viewMode == .card) ? cardPanel : searchPanel
        guard let responder = activeSearchPanel?.firstResponder else { return false }
        return (responder is NSTextView) || (responder is NSTextField)
    }

    internal var isSearchTextFieldFocusedForTesting: Bool {
        guard let sp = searchPanel, let responder = sp.firstResponder else { return false }
        return (responder is NSTextField) || (responder is NSTextView)
    }

    internal var searchHostingViewIdentityForTesting: ObjectIdentifier? {
        searchPanel?.contentView.map { ObjectIdentifier($0) }
    }

    // MARK: - Keyboard Navigation & Shortcuts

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

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Pending "Clear Unpinned" confirmation: only a fresh Return confirms, Esc cancels.
        if viewModel.pendingClearUnpinnedCount != nil {
            if event.keyCode == 53 || (mods == .command && chars == "w") {
                viewModel.cancelClearUnpinned()
                return true
            }
            if (event.keyCode == 36 || event.keyCode == 76) && mods.isEmpty {
                if !event.isARepeat {
                    viewModel.confirmClearUnpinned()
                }
                return true
            }
            if mods.contains(.command) && event.keyCode == 51 {
                return true
            }
            viewModel.cancelClearUnpinned()
        }

        // Escape / CMD+W
        if event.keyCode == 53 || (mods == .command && chars == "w") {
            if viewModel.editingItem != nil {
                viewModel.editingItem = nil
            } else if viewModel.isCardFilterMenuVisible {
                // First Esc closes only the card filter menu; the next one closes the clipboard (BUG-O34).
                viewModel.isCardFilterMenuVisible = false
            } else if viewModel.isPreviewPopoverVisible {
                viewModel.isPreviewPopoverVisible = false
            } else {
                hideAll(restorePreviousApp: true)
            }
            return true
        }

        // Allow inline text editing without hijacking typing shortcuts
        if viewModel.editingItem != nil {
            return false
        }

        // Up / Down arrows (or Ctrl+P / Ctrl+N)
        if event.keyCode == 126 || (mods == .control && chars == "p") {
            viewModel.moveSelection(delta: -1)
            return true
        }
        if event.keyCode == 125 || (mods == .control && chars == "n") {
            viewModel.moveSelection(delta: 1)
            return true
        }
        // Card mode Left / Right arrows
        if viewModel.viewMode == .card && mods.isEmpty {
            if event.keyCode == 123 { viewModel.moveSelection(delta: -1); return true }
            if event.keyCode == 124 { viewModel.moveSelection(delta: 1); return true }
        }

        // CMD+C -> Copy focused clipboard item (unless search text is actively selected)
        if mods == .command && chars == "c" {
            let activeSearchPanel: OribarFloatingPanel? = (viewModel.viewMode == .card) ? cardPanel : searchPanel
            if activeSearchPanel?.isKeyWindow == true,
               let tv = activeSearchPanel?.firstResponder as? NSTextView,
               tv.selectedRange().length > 0 {
                return false
            }
            viewModel.copyFocused()
            return true
        }

        // CMD+V -> Paste focused clipboard item (or let search field paste when user hasn't selected an item)
        if mods == .command && chars == "v" {
            let activeSearchPanel: OribarFloatingPanel? = (viewModel.viewMode == .card) ? cardPanel : searchPanel
            let isTypingInSearchField = (activeSearchPanel?.isKeyWindow == true)
                && ((activeSearchPanel?.firstResponder is NSTextView) || (activeSearchPanel?.firstResponder is NSTextField))
            let hasTextOnSystemPasteboard = !(NSPasteboard.general.string(forType: .string)?.isEmpty ?? true)
            let shouldPasteFocusedItem = !isTypingInSearchField
                || viewModel.hasExplicitSelectionInSession
                || (viewModel.focusedItem?.kind == .image)
                || !hasTextOnSystemPasteboard
            if shouldPasteFocusedItem {
                viewModel.pasteFocused(plainText: nil)
                return true
            }
            return false
        }

        // Return (automatic/configured) / CMD+Return (plain text) / Option+V (plain text)
        if event.keyCode == 36 && (mods.isEmpty || mods == .command) {
            viewModel.pasteFocused(plainText: mods == .command ? true : nil)
            return true
        }
        if mods == .option && chars == "v" {
            viewModel.pasteFocused(plainText: true)
            return true
        }

        // Option+P or Space (when search query is empty) -> Toggle Preview Popover
        if (mods == .option && chars == "p") || (event.keyCode == 49 && mods.isEmpty && viewModel.query.isEmpty) {
            viewModel.isPreviewPopoverVisible.toggle()
            return true
        }

        // CMD+T -> Toggle Sequential Pasteboard
        if mods == .command && chars == "t" {
            viewModel.isSequentialModeActive.toggle()
            return true
        }

        // Option+CMD+P -> Toggle Pin Window
        if mods == [.command, .option] && chars == "p" {
            viewModel.isPinned.toggle()
            return true
        }

        // CMD+P -> Toggle Pin Focused Item
        if mods == .command && chars == "p" {
            viewModel.togglePinFocused()
            return true
        }

        // CMD+E -> Inline Edit Focused Item (text-like rows only; images/files are not text-editable)
        if mods == .command && chars == "e" {
            viewModel.beginInlineEditFocused()
            return true
        }

        // While the user is editing a non-empty search query, CMD+Delete / Shift+CMD+Delete are
        // standard text editing (delete to line start) and must never delete clipboard history.
        if (mods == .command || mods == [.command, .shift]) && event.keyCode == 51 && isEditingSearchQuery {
            return false
        }

        // Shift+CMD+Delete -> Ask to Clear Unpinned (two-step confirmation; never deletes immediately)
        if mods == [.command, .shift] && event.keyCode == 51 {
            if !event.isARepeat {
                viewModel.requestClearUnpinned()
            }
            return true
        }

        // CMD+Delete -> Delete Focused Item (ignore auto-repeat so holding ⌘⌫ in search never deletes rows)
        if mods == .command && event.keyCode == 51 {
            if !event.isARepeat {
                viewModel.deleteFocused()
            }
            return true
        }

        // CMD+1..9 -> Quick Select & Paste Row N
        if mods == .command, let num = Int(chars), (1...9).contains(num) {
            viewModel.selectAndPaste(oneBasedIndex: num)
            return true
        }

        // Option+1..6 -> Quick Filter Category
        if mods == .option, let num = Int(chars), (1...6).contains(num) {
            viewModel.selectKindFilter(oneBasedIndex: num)
            return true
        }

        return false
    }
}

// MARK: - Snippets Manager Window (4-Category + 8 Dynamic Placeholders)

public struct SnippetsManagerView: View {
    @ObservedObject public var viewModel: SnippetsViewModel
    public let tokens: ThemeTokens
    public let language: String
    public var forceShowPlaceholderMenu: Bool
    public var onClose: (() -> Void)?

    @UIState private var previewOutput: String?

    /// Open state lives in the view model so the window controller can close it on Esc / hide (BUG-O34).
    private var showPlaceholderPopover: Bool { viewModel.isPlaceholderMenuVisible }

    public init(
        viewModel: SnippetsViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        forceShowPlaceholderMenu: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.forceShowPlaceholderMenu = forceShowPlaceholderMenu
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(OribarL10n.pick(en: "Oribar Snippets", zh: "Oribar 文本片段", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                Spacer()

                HeaderCircleIconButton(
                    systemName: viewModel.isPinned ? "pin.fill" : "pin",
                    isActive: viewModel.isPinned,
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Pin Window", zh: "置顶窗口", language: language)
                ) {
                    viewModel.isPinned.toggle()
                }

                HeaderCircleIconButton(
                    systemName: "xmark",
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Close (Esc)", zh: "关闭 (Esc)", language: language)
                ) {
                    onClose?()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack(spacing: 0) {
                foldersSidebar
                Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)
                snippetsListColumn
                Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)
                snippetEditorPane
            }
        }
        .frame(width: 780, height: 520)
        .oribarSurface(tokens: tokens)
        .overlay(alignment: .topTrailing) {
            if showPlaceholderPopover || forceShowPlaceholderMenu {
                ZStack(alignment: .topTrailing) {
                    OverlayPopoverDismissBackdrop { viewModel.isPlaceholderMenuVisible = false }
                    SnippetPlaceholderMenuPopover(tokens: tokens, language: language) { token in
                        viewModel.isPlaceholderMenuVisible = false
                        viewModel.insertDynamicToken(token)
                    }
                    .offset(x: -18, y: 124)
                }
                .zIndex(15)
            }
        }
        .overlay {
            if let promptSnippet = viewModel.activePlaceholderPromptSnippet {
                snippetPlaceholderPromptOverlay(for: promptSnippet)
                    .zIndex(30)
            }
        }
    }

    private var foldersSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(OribarL10n.pick(en: "Groups", zh: "片段分组", language: language))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                Button {
                    viewModel.createNewGroup(
                        name: OribarL10n.pick(en: "Custom", zh: "自定义分组", language: language),
                        colorHex: tokens.accent.hexString
                    )
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            ForEach(viewModel.groups) { grp in
                let active = viewModel.selectedGroupID == grp.id || (viewModel.selectedGroupID == nil && grp.id == "all")
                let groupTitle = (grp.id == "all")
                    ? OribarL10n.pick(en: "All Snippets", zh: "全部片段", language: language)
                    : grp.name
                Button {
                    viewModel.selectedGroupID = grp.id
                    viewModel.reload()
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Color(hex: grp.colorHex)).frame(width: 8, height: 8)
                        Text(groupTitle)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? tokens.activeSelectionText.swiftUIColor : tokens.primaryText.swiftUIColor)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(active ? tokens.activeSelectionBackground.swiftUIColor : Color.clear)
                    )
                    .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if grp.id != "all" {
                        Button(role: .destructive) {
                            viewModel.deleteGroup(id: grp.id)
                        } label: {
                            Label(OribarL10n.pick(en: "Delete Group", zh: "删除分组", language: language), systemImage: "trash")
                        }
                    }
                }
            }
            Spacer()

            HStack(spacing: 8) {
                OribarPillButton(OribarL10n.pick(en: "Import", zh: "导入", language: language)) {
                    viewModel.presentImportOrisnpPanel()
                }
                OribarPillButton(OribarL10n.pick(en: "Export", zh: "导出", language: language)) {
                    viewModel.presentExportOrisnpPanel()
                }
            }
            .padding(10)
        }
        .frame(width: 174)
        .background(tokens.leftListBackground.swiftUIColor.opacity(0.65))
    }

    private var snippetsListColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                OribarTextField(OribarL10n.pick(en: "Search snippets…", zh: "搜索片段…", language: language), text: $viewModel.searchQuery, font: .system(size: 12.5), foregroundColor: tokens.primaryText.swiftUIColor)
                    .onChange(of: viewModel.searchQuery) { _, _ in
                        viewModel.reload()
                    }
                Button {
                    viewModel.createNewSnippet()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(tokens.accent.swiftUIColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: 40)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            if viewModel.snippets.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "text.badge.plus")
                        .font(.system(size: 22))
                        .foregroundColor(tokens.secondaryText.swiftUIColor.opacity(0.65))
                    Text(OribarL10n.pick(en: "No snippets yet", zh: "暂无文本片段", language: language))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Text(OribarL10n.pick(en: "Click + to create one", zh: "点击 + 新建片段", language: language))
                        .font(.system(size: 11))
                        .foregroundColor(tokens.secondaryText.swiftUIColor.opacity(0.75))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OribarScrollArea {
                    OribarLazyVStack(spacing: 3) {
                        ForEach(Array(viewModel.snippets.enumerated()), id: \.element.id) { idx, snip in
                            let isSelected = (viewModel.selectedSnippet?.id == snip.id)
                            Button {
                                viewModel.selectedSnippetID = snip.id
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(snip.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(isSelected ? .white : tokens.primaryText.swiftUIColor)
                                            .lineLimit(1)
                                        Spacer()
                                        if idx < 9 {
                                            Text("⌘\(idx + 1)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundColor(isSelected ? .white.opacity(0.8) : tokens.secondaryText.swiftUIColor)
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Text(snip.category.localizedTitle(language: language))
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4)
                                                    .fill(isSelected ? Color.white.opacity(0.22) : tokens.accent.swiftUIColor.opacity(0.14))
                                            )
                                        if !snip.keyword.isEmpty {
                                            Text(snip.keyword)
                                                .font(.system(size: 10.5, design: .monospaced))
                                        }
                                        if !snip.isEnabled {
                                            Text(OribarL10n.pick(en: "Disabled", zh: "已禁用", language: language))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundColor(Color(hex: "#FF3B30"))
                                        }
                                    }
                                    .foregroundColor(isSelected ? .white.opacity(0.9) : tokens.secondaryText.swiftUIColor)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? tokens.activeSelectionBackground.swiftUIColor : Color.clear)
                                )
                                .padding(.horizontal, 6)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    viewModel.selectedSnippetID = snip.id
                                    viewModel.requestDeleteSnippet(id: snip.id)
                                } label: {
                                    Label(OribarL10n.pick(en: "Delete", zh: "删除", language: language), systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(width: 224)
    }

    @ViewBuilder
    private var snippetEditorPane: some View {
        if let selected = viewModel.selectedSnippet,
           let idx = viewModel.snippets.firstIndex(where: { $0.id == selected.id }) {
            let activeSnippetID = selected.id
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    OribarTextField(
                        OribarL10n.pick(en: "Title", zh: "标题", language: language),
                        text: $viewModel.snippets[idx].title,
                        font: .system(size: 13.5, weight: .semibold),
                        foregroundColor: tokens.primaryText.swiftUIColor,
                        isRoundedBorder: true
                    )
                    .onChange(of: viewModel.snippets[idx].title) { _, _ in
                        viewModel.persistSnippet(id: activeSnippetID)
                    }
                    OribarTextField(
                        OribarL10n.pick(en: "Keyword (;sig)", zh: "关键词 (;sig)", language: language),
                        text: $viewModel.snippets[idx].keyword,
                        font: .system(size: 12, design: .monospaced),
                        foregroundColor: tokens.primaryText.swiftUIColor,
                        isRoundedBorder: true
                    )
                    .onChange(of: viewModel.snippets[idx].keyword) { _, _ in
                        viewModel.persistSnippet(id: activeSnippetID)
                    }
                    .frame(width: 115)
                }

                HStack(spacing: 8) {
                    let groupTitle: (SnippetGroupDTO) -> String = { grp in
                        grp.id == "all"
                            ? OribarL10n.pick(en: "All Snippets", zh: "全部片段", language: language)
                            : grp.name
                    }
                    let currentGroup = viewModel.groups.first(where: { $0.id == viewModel.snippets[idx].groupID })
                        ?? viewModel.groups.first(where: { $0.id == "all" })
                    let currentGroupTitle = currentGroup.map(groupTitle)
                        ?? OribarL10n.pick(en: "All Snippets", zh: "全部片段", language: language)

                    OribarDropdownPill(
                        selectedTitle: viewModel.snippets[idx].category.localizedTitle(language: language),
                        options: SnippetCategoryKind.allCases.map { $0.localizedTitle(language: language) },
                        tokens: tokens
                    ) { picked in
                        if let match = SnippetCategoryKind.allCases.first(where: { $0.localizedTitle(language: language) == picked }) {
                            viewModel.snippets[idx].category = match
                            viewModel.persistSnippet(id: activeSnippetID)
                        }
                    }
                    .frame(width: 96)

                    if viewModel.snippets[idx].category == .script {
                        OribarDropdownPill(
                            selectedTitle: viewModel.snippets[idx].scriptLanguage.rawValue,
                            options: SnippetScriptLanguage.allCases.map(\.rawValue),
                            tokens: tokens
                        ) { picked in
                            if let match = SnippetScriptLanguage(rawValue: picked) {
                                viewModel.snippets[idx].scriptLanguage = match
                                viewModel.persistSnippet(id: activeSnippetID)
                            }
                        }
                        .frame(width: 96)
                    }

                    OribarDropdownPill(
                        selectedTitle: viewModel.snippets[idx].outputMode.localizedTitle(language: language),
                        options: SnippetOutputMode.allCases.map { $0.localizedTitle(language: language) },
                        tokens: tokens
                    ) { picked in
                        if let match = SnippetOutputMode.allCases.first(where: { $0.localizedTitle(language: language) == picked }) {
                            viewModel.snippets[idx].outputMode = match
                            viewModel.persistSnippet(id: activeSnippetID)
                        }
                    }
                    .frame(width: 88)

                    if !viewModel.groups.isEmpty {
                        OribarDropdownPill(
                            selectedTitle: currentGroupTitle,
                            options: viewModel.groups.map(groupTitle),
                            tokens: tokens
                        ) { picked in
                            if let matchedGroup = viewModel.groups.first(where: { groupTitle($0) == picked }) {
                                viewModel.assignSnippet(id: activeSnippetID, toGroupID: matchedGroup.id)
                            }
                        }
                        .frame(width: 112)
                    }

                    Spacer()

                    Button {
                        viewModel.isPlaceholderMenuVisible.toggle()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)
                    .help(OribarL10n.pick(en: "Insert Dynamic Placeholder", zh: "插入动态占位符", language: language))
                }

                OribarTextEditor(
                    text: $viewModel.snippets[idx].content,
                    font: .system(size: 12.5, design: viewModel.snippets[idx].category == .text ? .default : .monospaced),
                    foregroundColor: tokens.primaryText.swiftUIColor
                )
                .onChange(of: viewModel.snippets[idx].content) { _, _ in
                    viewModel.persistSnippet(id: activeSnippetID)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tokens.cardBackground.swiftUIColor.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75)
                )

                if let errMsg = viewModel.validationErrorMessage, !errMsg.isEmpty {
                    Text(errMsg)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color(hex: "#FF3B30"))
                }

                if let output = viewModel.lastRunOutput ?? previewOutput {
                    Text(output)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tokens.accent.swiftUIColor.opacity(0.08)))
                }

                HStack {
                    if viewModel.snippets[idx].category == .script || !viewModel.snippets[idx].isEnabled {
                        HStack(spacing: 6) {
                            Text(OribarL10n.pick(en: "Enabled", zh: "启用脚本", language: language))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(viewModel.snippets[idx].isEnabled ? tokens.secondaryText.swiftUIColor : Color(hex: "#FF3B30"))
                            OribarSwitchToggle(
                                isOn: Binding(
                                    get: { viewModel.snippets[idx].isEnabled },
                                    set: { newValue in
                                        viewModel.snippets[idx].isEnabled = newValue
                                        viewModel.persistSnippet(id: activeSnippetID)
                                    }
                                ),
                                tint: tokens.accent.swiftUIColor,
                                isMini: true
                            )
                        }
                    }
                    if viewModel.pendingDeleteSnippetID == activeSnippetID {
                        Text(OribarL10n.pick(en: "Delete this snippet?", zh: "删除此片段？", language: language))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Color(hex: "#FF3B30"))
                        OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                            viewModel.cancelDeleteSnippet()
                        }
                        OribarPillButton(OribarL10n.pick(en: "Confirm Delete", zh: "确认删除", language: language), isProminent: true, isDestructive: true) {
                            viewModel.confirmDeleteSnippet()
                            previewOutput = nil
                        }
                    } else {
                        OribarPillButton(OribarL10n.pick(en: "Delete", zh: "删除", language: language), isDestructive: true) {
                            viewModel.requestDeleteSnippet(id: activeSnippetID)
                        }
                    }
                    Spacer()
                    OribarPillButton(OribarL10n.pick(en: "Copy", zh: "拷贝", language: language)) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.snippets[idx].content, forType: .string)
                    }
                    OribarPillButton(OribarL10n.pick(en: "Run & Insert", zh: "执行并插入", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) {
                        let snip = viewModel.snippets[idx]
                        previewOutput = nil
                        viewModel.requestRunSnippet(snip)
                    }
                }
            }
            .padding(14)
        } else {
            Text(OribarL10n.pick(en: "Select or create a snippet", zh: "选择或新建文本片段", language: language))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func snippetPlaceholderPromptOverlay(for snippet: SnippetEntryDTO) -> some View {
        let fields = SnippetsViewModel.parseInteractivePlaceholders(in: snippet.content)
        ZStack {
            Color.black.opacity(0.32)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "text.badge.plus")
                        .foregroundColor(tokens.accent.swiftUIColor)
                    Text(snippet.title.isEmpty ? OribarL10n.pick(en: "Fill Placeholders", zh: "填写动态参数", language: language) : snippet.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Spacer()
                }

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(fields) { field in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(field.label)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                                switch field.kind {
                                case .input:
                                    OribarTextField(
                                        field.label,
                                        text: Binding(
                                            get: { viewModel.placeholderDraftValues[field.key] ?? "" },
                                            set: { viewModel.placeholderDraftValues[field.key] = $0 }
                                        ),
                                        foregroundColor: tokens.primaryText.swiftUIColor,
                                        isRoundedBorder: true
                                    )
                                case .multiline:
                                    OribarTextEditor(
                                        text: Binding(
                                            get: { viewModel.placeholderDraftValues[field.key] ?? "" },
                                            set: { viewModel.placeholderDraftValues[field.key] = $0 }
                                        ),
                                        font: .system(size: 12),
                                        foregroundColor: tokens.primaryText.swiftUIColor
                                    )
                                    .frame(height: 68)
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.leftListBackground.swiftUIColor))
                                case .dropdown(let options):
                                    let current = viewModel.placeholderDraftValues[field.key] ?? options.first ?? ""
                                    OribarDropdownPill(selectedTitle: current, options: options, tokens: tokens) { picked in
                                        viewModel.placeholderDraftValues[field.key] = picked
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                case .checkbox:
                                    HStack {
                                        OribarSwitchToggle(
                                            isOn: Binding(
                                                get: {
                                                    let v = (viewModel.placeholderDraftValues[field.key] ?? "").lowercased()
                                                    return v == "true" || v == "1" || v == "yes"
                                                },
                                                set: { viewModel.placeholderDraftValues[field.key] = $0 ? "true" : "false" }
                                            ),
                                            tint: tokens.accent.swiftUIColor
                                        )
                                        Text(field.label)
                                            .font(.system(size: 12))
                                            .foregroundColor(tokens.primaryText.swiftUIColor)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 240)

                HStack {
                    Spacer()
                    OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                        viewModel.cancelPlaceholderPrompt()
                    }
                    OribarPillButton(
                        OribarL10n.pick(en: "Run & Insert", zh: "确认并插入", language: language),
                        isProminent: true,
                        tint: tokens.accent.swiftUIColor
                    ) {
                        Task {
                            previewOutput = await viewModel.confirmPlaceholderPrompt()
                        }
                    }
                }
            }
            .padding(16)
            .frame(width: 380)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tokens.cardBackground.swiftUIColor))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.28), radius: 20, y: 10)
        }
    }
}

/// Exact 8-component dynamic placeholder menu.
public struct SnippetPlaceholderMenuPopover: View {
    public let tokens: ThemeTokens
    public let language: String
    public let onSelectToken: (String) -> Void

    public init(tokens: ThemeTokens, language: String, onSelectToken: @escaping (String) -> Void) {
        self.tokens = tokens
        self.language = language
        self.onSelectToken = onSelectToken
    }

    public var body: some View {
        let interactive: [(String, String, String, Bool)] = [
            ("rectangle.and.pencil.and.ellipsis", OribarL10n.pick(en: "Single-line Input", zh: "单行输入", language: language), "{input:Name}", true),
            ("square.and.pencil", OribarL10n.pick(en: "Multi-line Input", zh: "多行输入", language: language), "{multiline:Details}", false),
            ("list.bullet.rectangle", OribarL10n.pick(en: "Dropdown Menu", zh: "弹出菜单", language: language), "{dropdown:Option A|Option B}", false),
            ("checkmark.square", OribarL10n.pick(en: "Checkbox", zh: "复选框", language: language), "{checkbox:Include Signature}", false)
        ]
        let autoTokens: [(String, String, String)] = [
            ("character.cursor.ibeam", OribarL10n.pick(en: "Cursor Position", zh: "光标位置", language: language), "{cursor}"),
            ("doc.on.clipboard", OribarL10n.pick(en: "Clipboard", zh: "剪切板", language: language), "{clipboard}"),
            ("calendar", OribarL10n.pick(en: "Current Date", zh: "当前日期", language: language), "{date:yyyy-MM-dd}"),
            ("clock", OribarL10n.pick(en: "Current Time", zh: "当前时间", language: language), "{time:HH:mm}")
        ]

        VStack(alignment: .leading, spacing: 2) {
            ForEach(interactive, id: \.2) { icon, label, token, highlighted in
                Button { onSelectToken(token) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .font(.system(size: 13))
                            .frame(width: 18)
                        Text(label)
                            .font(.system(size: 13, weight: highlighted ? .semibold : .regular))
                        Spacer()
                    }
                    .foregroundColor(highlighted ? .white : tokens.primaryText.swiftUIColor)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(highlighted ? tokens.accent.swiftUIColor : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }

            Divider().padding(.vertical, 4)

            ForEach(autoTokens, id: \.2) { icon, label, token in
                Button { onSelectToken(token) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .font(.system(size: 13))
                            .frame(width: 18)
                        Text(label)
                            .font(.system(size: 13))
                        Spacer()
                    }
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .frame(width: 196)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tokens.cardBackground.swiftUIColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 14, x: 0, y: 8)
    }
}

@MainActor
public final class SnippetsWindowController {
    public let viewModel: SnippetsViewModel
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?

    public init(viewModel: SnippetsViewModel, themeManager: ThemeManager = .shared) {
        self.viewModel = viewModel
        self.themeManager = themeManager
    }

    public func show() {
        viewModel.isPlaceholderMenuVisible = false
        viewModel.reload()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 780, height: 520)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = panel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.setFrame(frame, display: true)
        p.onCancelOperation = { [weak self] in
            guard let self else { return }
            if self.viewModel.activePlaceholderPromptSnippet != nil {
                self.viewModel.cancelPlaceholderPrompt()
            } else if self.viewModel.isPlaceholderMenuVisible {
                // First Esc closes only the placeholder menu; the next one closes the Snippets Manager (BUG-O34).
                self.viewModel.isPlaceholderMenuVisible = false
            } else {
                self.hide()
            }
        }
        p.onResignKeyCallback = { [weak self] in
            guard let self else { return }
            if !self.viewModel.isPinned && !self.viewModel.isPresentingFilePanel && NSApp.modalWindow == nil {
                self.hide()
            }
        }
        p.contentView = NSHostingView(
            rootView: SnippetsManagerView(
                viewModel: viewModel,
                tokens: themeManager.tokens,
                onClose: { [weak self] in self?.hide() }
            )
        )
        panel = p
        p.makeKeyAndOrderFront(nil)
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func hide() {
        viewModel.isPlaceholderMenuVisible = false
        panel?.orderOut(nil)
    }
}
