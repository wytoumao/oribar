import AppKit
import Combine
import Foundation
import OribarCore
import SwiftUI

// MARK: - Aggregated Translate Window (560 pt fixed width, dynamic height)

public struct TranslateWindowView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: TranslateViewModel
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var copiedCardID: String?

    private let languageOptions: [(code: String, en: String, zh: String)] = [
        ("Auto Detect", "Auto Detect", "自动检测"),
        ("English", "English", "英语"),
        ("Simplified Chinese", "Simplified Chinese", "简体中文"),
        ("Traditional Chinese", "Traditional Chinese", "繁体中文"),
        ("Japanese", "Japanese", "日语"),
        ("Korean", "Korean", "韩语"),
        ("French", "French", "法语"),
        ("German", "German", "德语"),
        ("Spanish", "Spanish", "西班牙语"),
        ("Russian", "Russian", "俄语")
    ]

    private func localizedLanguageName(_ canonical: String) -> String {
        if let entry = languageOptions.first(where: { $0.code == canonical }) {
            return OribarL10n.pick(en: entry.en, zh: entry.zh, language: language)
        }
        return canonical
    }

    public init(
        viewModel: TranslateViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header (36 pt)
            HStack(spacing: 8) {
                Text(OribarL10n.pick(en: "Oribar Translate", zh: "Oribar 速译", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                if viewModel.isTranslating {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                }

                Spacer()

                HeaderCircleIconButton(
                    systemName: "clock.arrow.circlepath",
                    isActive: viewModel.showHistoryPopover,
                    tokens: tokens,
                    tooltip: "History (↑ / ↓)"
                ) {
                    viewModel.showHistoryPopover.toggle()
                }
                .popover(isPresented: $viewModel.showHistoryPopover) {
                    historyPopover
                }

                HeaderCircleIconButton(systemName: "gearshape", tokens: tokens, tooltip: "Translate Settings") {
                    viewModel.onOpenSettings?()
                }

                HeaderCircleIconButton(
                    systemName: viewModel.isPinned ? "pin.fill" : "pin",
                    isActive: viewModel.isPinned,
                    tokens: tokens,
                    tooltip: "Pin Window"
                ) {
                    viewModel.isPinned.toggle()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 36)

            // Source Input Box
            VStack(spacing: 6) {
                OribarTextEditor(
                    text: $viewModel.sourceText,
                    placeholder: OribarL10n.pick(en: "Type or paste text to translate…", zh: "输入或粘贴要翻译的文字…", language: language),
                    font: .system(size: 13.5),
                    foregroundColor: tokens.primaryText.swiftUIColor
                )
                .frame(minHeight: 62, maxHeight: 92)

                HStack(spacing: 10) {
                    Text("\(viewModel.sourceText.count)/150")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)

                    Spacer()

                    Button { viewModel.sourceText = ""; viewModel.results = [] } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)

                    Button { viewModel.service?.speak(text: viewModel.sourceText, language: viewModel.sourceLanguage) } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 11.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.sourceText, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)

                    OribarPillButton(OribarL10n.pick(en: "Translate", zh: "翻译", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) {
                        viewModel.performTranslate()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            // Language Bar (36 pt)
            HStack(spacing: 10) {
                let sourceTitles = languageOptions.map { OribarL10n.pick(en: $0.en, zh: $0.zh, language: language) }
                let targetEntries = languageOptions.filter { $0.code != "Auto Detect" }
                let targetTitles = targetEntries.map { OribarL10n.pick(en: $0.en, zh: $0.zh, language: language) }

                OribarDropdownPill(
                    selectedTitle: localizedLanguageName(viewModel.sourceLanguage),
                    options: sourceTitles,
                    tokens: tokens
                ) { picked in
                    if let match = languageOptions.first(where: { OribarL10n.pick(en: $0.en, zh: $0.zh, language: language) == picked }) {
                        viewModel.sourceLanguage = match.code
                    }
                }
                .frame(maxWidth: .infinity)

                Button {
                    viewModel.swapLanguages()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.plain)

                OribarDropdownPill(
                    selectedTitle: localizedLanguageName(viewModel.targetLanguage),
                    options: targetTitles,
                    tokens: tokens
                ) { picked in
                    if let match = targetEntries.first(where: { OribarL10n.pick(en: $0.en, zh: $0.zh, language: language) == picked }) {
                        viewModel.targetLanguage = match.code
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)

            // Parallel Engine Cards
            OribarScrollArea {
                OribarLazyVStack(spacing: 0) {
                    ForEach(Array(viewModel.results.enumerated()), id: \.element.id) { idx, card in
                        engineCardView(card, index: idx)
                    }
                }
            }
            .frame(minHeight: 160, idealHeight: Self.estimatedScrollHeight(for: viewModel.results), maxHeight: 460)
        }
        .frame(width: TranslateGeometry.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .oribarSurface(tokens: tokens)
    }

    /// Fixed chrome above the result cards: header (36) + editor (≤92) + 6 spacing + controls row (~28)
    /// + 10 bottom padding + language bar (36). Must be ≥ the real intrinsic height so the header never
    /// overflows above the panel's top edge.
    public static let headerAndInputHeight: CGFloat = 208

    public static func estimatedScrollHeight(for results: [TranslateResultCardDTO]) -> CGFloat {
        guard !results.isEmpty else { return 160 }
        let cardsHeight = results.reduce(CGFloat(0)) { total, card in
            guard !card.isCollapsed else { return total + 40 }
            let wrappedLines = card.markdownOrText
                .components(separatedBy: .newlines)
                .reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 48.0))) }
            return total + min(240, 62 + CGFloat(max(1, wrappedLines)) * 20)
        }
        return min(460, max(214, cardsHeight + 16))
    }

    public static func preferredPanelHeight(for results: [TranslateResultCardDTO], maxHeight: CGFloat) -> CGFloat {
        let total = headerAndInputHeight + estimatedScrollHeight(for: results)
        return min(maxHeight, max(TranslateGeometry.initialHeight, total))
    }

    @ViewBuilder
    private func engineCardView(_ card: TranslateResultCardDTO, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(tokens.divider.swiftUIColor)
                .frame(height: 1)

            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(hex: card.accentHex))
                    Image(systemName: card.iconSymbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                }
                .frame(width: 16, height: 16)

                Text(card.engineName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        viewModel.service?.speak(text: card.markdownOrText, language: viewModel.targetLanguage)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 11.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)
                    .help("Read Aloud (⌥\(index + 1))")

                    Button {
                        copyText(card.markdownOrText, cardID: card.id)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: copiedCardID == card.id ? "checkmark" : "doc.on.doc")
                            Text(copiedCardID == card.id
                                 ? OribarL10n.pick(en: "Copied", zh: "已复制", language: language)
                                 : OribarL10n.pick(en: "Copy", zh: "复制", language: language))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(copiedCardID == card.id ? .green : tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)
                    .help("Copy (⌘\(index + 1))")

                    if isOffscreenSnapshot {
                        HStack(spacing: 2) {
                            Text(OribarL10n.pick(en: "Case", zh: "命名", language: language))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8))
                        }
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 40)
                    } else {
                        Menu {
                            ForEach(TranslateViewModel.IdentifierCaseStyle.allCases, id: \.self) { style in
                                Button(style.rawValue) {
                                    let formatted = TranslateViewModel.formatIdentifier(card.markdownOrText, style: style)
                                    copyText(formatted, cardID: card.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 2) {
                                Text(OribarL10n.pick(en: "Case", zh: "命名", language: language))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8))
                            }
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 40)
                    }

                    Button {
                        if let i = viewModel.results.firstIndex(where: { $0.id == card.id }) {
                            viewModel.results[i].isCollapsed.toggle()
                        }
                    } label: {
                        Image(systemName: card.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !card.isCollapsed {
                if card.isLoading {
                    ProgressView().controlSize(.small)
                } else if let err = card.errorMessage {
                    Text(OribarL10n.localizedTranslateError(err, language: language))
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                } else {
                    OribarMarkdownView(markdown: card.markdownOrText, tokens: tokens, baseFontSize: 13)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func copyText(_ text: String, cardID: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedCardID = cardID
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if copiedCardID == cardID { copiedCardID = nil }
        }
    }

    private var historyPopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(OribarL10n.pick(en: "Recent Translations", zh: "翻译历史", language: language))
                .font(.system(size: 12.5, weight: .semibold))
            if viewModel.history.isEmpty {
                Text(OribarL10n.pick(en: "No history yet", zh: "暂无翻译历史", language: language))
                    .font(.system(size: 12))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(viewModel.history) { entry in
                            Button {
                                viewModel.sourceText = entry.sourceText
                                viewModel.performTranslate()
                                viewModel.showHistoryPopover = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.sourceText)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                    Text("\(entry.sourceLang) → \(entry.targetLang)")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}

@MainActor
public final class TranslateWindowController {
    public let viewModel: TranslateViewModel
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?
    private var resizeCancellable: AnyCancellable?

    public init(viewModel: TranslateViewModel, themeManager: ThemeManager = .shared) {
        self.viewModel = viewModel
        self.themeManager = themeManager
    }

    public func show(query: String? = nil) {
        if let query, !query.isEmpty {
            viewModel.sourceText = query
            viewModel.performTranslate()
        }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let targetHeight = TranslateWindowView.preferredPanelHeight(
            for: viewModel.results,
            maxHeight: visible.height * TranslateGeometry.maxHeightRatio
        )
        let size = CGSize(width: TranslateGeometry.width, height: targetHeight)
        let frame = CGRect(
            x: visible.midX - size.width / 2,
            y: visible.maxY - size.height - Self.topMarginBelowMenuBar,
            width: size.width,
            height: size.height
        )
        let p = panel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.setFrame(frame, display: true)
        p.onResignKeyCallback = { [weak self] in
            if self?.viewModel.isPinned == false { self?.hide() }
        }
        p.onCancelOperation = { [weak self] in
            self?.hide()
        }
        p.contentView = FirstMouseHostingView(rootView: TranslateWindowView(viewModel: viewModel, tokens: themeManager.tokens))
        panel = p

        resizeCancellable = Publishers.MergeMany(
            viewModel.$results.map { _ in () }.eraseToAnyPublisher(),
            viewModel.$isTranslating.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.updatePanelHeight()
            }
        }

        p.makeKeyAndOrderFront(nil)
        updatePanelHeight()
        p.focusFirstEditableTextField()
    }

    /// Gap between the menu bar (visible frame top) and the panel's top edge.
    public static let topMarginBelowMenuBar: CGFloat = 12

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private func updatePanelHeight() {
        guard let panel else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let maxHeight = visible.height * TranslateGeometry.maxHeightRatio
        let targetHeight = TranslateWindowView.preferredPanelHeight(for: viewModel.results, maxHeight: maxHeight)
        guard abs(panel.frame.height - targetHeight) > 1.0 else { return }
        let topY = min(panel.frame.maxY, visible.maxY - Self.topMarginBelowMenuBar)
        let newFrame = CGRect(
            x: panel.frame.origin.x,
            y: topY - targetHeight,
            width: TranslateGeometry.width,
            height: targetHeight
        )
        panel.setFrame(newFrame, display: true, animate: false)
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}

// MARK: - GPT AI / DeepSeek Chat Window (680 × 520 pt)

public struct AIChatWindowView: View {
    @ObservedObject public var viewModel: AIChatViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: AIChatViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        HStack(spacing: 0) {
            rolesSidebar
            Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)
            chatColumn
        }
        // While the provider sheet is up, the chat underneath is inert for VoiceOver / AX clients.
        .accessibilityHidden(viewModel.showAPIKeySetupSheet)
        .allowsHitTesting(!viewModel.showAPIKeySetupSheet)
        .frame(width: SecondaryPanelGeometry.aiChatSize.width, height: SecondaryPanelGeometry.aiChatSize.height)
        .oribarSurface(tokens: tokens)
        .overlay {
            if viewModel.showAPIKeySetupSheet {
                ZStack {
                    Color.black.opacity(0.45)
                        .onTapGesture { viewModel.showAPIKeySetupSheet = false }
                        .accessibilityHidden(true)
                    AIProviderSetupSheet(viewModel: viewModel, tokens: tokens, language: language)
                        .background(
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(tokens.isDark ? Color(hex: "#1E1E22") : Color.white)
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(tokens.cardBackground.swiftUIColor)
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.28), radius: 20, y: 10)
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                }
                .zIndex(40)
            }
        }
    }

    private var rolesSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(OribarL10n.pick(en: "AI Roles", zh: "AI 角色", language: language))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                Button {
                    let role = AIRoleDTO(name: "New Role", systemPrompt: "Be helpful.")
                    viewModel.roles.append(role)
                    viewModel.selectedRoleID = role.id
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            OribarScrollArea {
                VStack(spacing: 4) {
                    ForEach(Array(viewModel.roles.enumerated()), id: \.element.id) { idx, role in
                        let selected = role.id == viewModel.selectedRoleID
                        Button {
                            viewModel.selectRole(id: role.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: role.iconName)
                                    .font(.system(size: 12))
                                    .foregroundColor(selected ? .white : tokens.accent.swiftUIColor)
                                Text(OribarL10n.localizedAIRoleName(role.name, language: language))
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                                    .foregroundColor(selected ? .white : tokens.primaryText.swiftUIColor)
                                    .lineLimit(1)
                                Spacer()
                                if idx < 9 {
                                    Text("⌘\(idx + 1)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(selected ? .white.opacity(0.8) : tokens.secondaryText.swiftUIColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? tokens.activeSelectionBackground.swiftUIColor : Color.clear)
                            )
                            .padding(.horizontal, 8)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            Spacer()

            Button {
                viewModel.showAPIKeySetupSheet = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.needsAPIKeySetup ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(viewModel.needsAPIKeySetup
                         ? OribarL10n.pick(en: "Set API Key", zh: "配置 API 密钥", language: language)
                         : viewModel.providerConfig.providerName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Spacer()
                    Image(systemName: "key")
                        .font(.system(size: 11))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tokens.cardBackground.swiftUIColor.opacity(0.7))
                )
            }
            .buttonStyle(.plain)
            .padding(10)
        }
        .frame(width: 232)
        .background(tokens.leftListBackground.swiftUIColor.opacity(0.65))
    }

    private var chatColumn: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text(OribarL10n.localizedAIRoleName(viewModel.selectedRole.name, language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                OribarDropdownPill(
                    selectedTitle: viewModel.providerConfig.selectedModel,
                    options: viewModel.providerConfig.availableModels,
                    tokens: tokens
                ) { picked in
                    viewModel.selectModel(picked)
                }
                .frame(width: 192)

                Spacer()

                HeaderCircleIconButton(systemName: "square.and.arrow.up", tokens: tokens, tooltip: OribarL10n.pick(en: "Export Markdown", zh: "导出 Markdown", language: language)) {
                    let md = viewModel.messages.map { "**\($0.role.rawValue.capitalized):**\n\($0.content)" }.joined(separator: "\n\n---\n\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                }

                HeaderCircleIconButton(systemName: "trash", tokens: tokens, tooltip: OribarL10n.pick(en: "Clear Chat", zh: "清空对话", language: language)) {
                    viewModel.messages.removeAll()
                }

                HeaderCircleIconButton(systemName: viewModel.isPinned ? "pin.fill" : "pin", isActive: viewModel.isPinned, tokens: tokens) {
                    viewModel.isPinned.toggle()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            if viewModel.needsAPIKeySetup && viewModel.messages.isEmpty {
                apiKeyPromptCard
            } else {
                OribarScrollArea {
                    OribarLazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(viewModel.messages) { msg in
                            chatBubble(msg)
                        }
                    }
                    .padding(12)
                }
            }

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            // Composer
            VStack(spacing: 6) {
                OribarTextEditor(
                    text: $viewModel.draftPrompt,
                    placeholder: OribarL10n.pick(en: "Ask anything… (↩ Send, ⌘↩ New Line)", zh: "输入问题… (↩ 发送，⌘↩ 换行)", language: language),
                    font: .system(size: 13),
                    foregroundColor: tokens.primaryText.swiftUIColor,
                    nsFontSize: 13,
                    onSubmit: {
                        viewModel.sendOrStopOrPaste()
                    }
                )
                .frame(height: 52)

                HStack {
                    Text(dynamicEnterHint)
                        .font(.system(size: 10.5))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Spacer()
                    let hasAssistantReply = viewModel.messages.contains(where: { $0.role == .assistant })
                    let isDraftEmpty = viewModel.draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let canPasteReply = !viewModel.isStreaming && isDraftEmpty && hasAssistantReply
                    let btnTitle: String = {
                        if viewModel.isStreaming {
                            return OribarL10n.pick(en: "Stop", zh: "停止", language: language)
                        }
                        if canPasteReply {
                            return OribarL10n.pick(en: "Paste Reply", zh: "粘贴回复", language: language)
                        }
                        return OribarL10n.pick(en: "Send", zh: "发送", language: language)
                    }()
                    let isSendDisabled = !viewModel.isStreaming && isDraftEmpty && !hasAssistantReply
                    OribarPillButton(
                        btnTitle,
                        systemImage: viewModel.isStreaming ? "stop.fill" : (canPasteReply ? "doc.on.clipboard" : "paperplane.fill"),
                        isProminent: true,
                        tint: tokens.accent.swiftUIColor
                    ) {
                        viewModel.sendOrStopOrPaste()
                    }
                    .disabled(isSendDisabled)
                    .opacity(isSendDisabled ? 0.55 : 1.0)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tokens.dockBackground.swiftUIColor.opacity(0.6))
        }
    }

    private var dynamicEnterHint: String {
        if viewModel.isStreaming {
            return OribarL10n.pick(en: "↩ Stop Streaming", zh: "↩ 停止输出", language: language)
        }
        let isDraftEmpty = viewModel.draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isDraftEmpty && viewModel.messages.contains(where: { $0.role == .assistant }) {
            return OribarL10n.pick(en: "↩ Paste Last Reply · ⌘↩ New Line", zh: "↩ 粘贴上次回复 · ⌘↩ 换行", language: language)
        }
        return OribarL10n.pick(en: "↩ Send Message · ⌘↩ New Line", zh: "↩ 发送消息 · ⌘↩ 换行", language: language)
    }

    private var apiKeyPromptCard: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "key.viewfinder")
                .font(.system(size: 36))
                .foregroundColor(tokens.accent.swiftUIColor)
            Text(OribarL10n.pick(en: "Configure AI Provider Key", zh: "配置 AI 模型密钥", language: language))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(tokens.primaryText.swiftUIColor)
            Text(OribarL10n.pick(
                en: "Supports OpenAI, DeepSeek (api.deepseek.com), Gemini, Claude, and custom OpenAI-compatible proxies.",
                zh: "支持 OpenAI、DeepSeek (api.deepseek.com)、Gemini、Claude 及兼容 OpenAI 格式的自定义代理。",
                language: language
            ))
                .font(.system(size: 12))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            OribarPillButton(OribarL10n.pick(en: "Configure API Key", zh: "配置 API 密钥", language: language), isProminent: true, tint: tokens.accent.swiftUIColor, isCompact: false) {
                viewModel.showAPIKeySetupSheet = true
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func chatBubble(_ msg: AIChatMessageDTO) -> some View {
        let isUser = (msg.role == .user)
        VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            if let reasoning = msg.reasoningContent, !reasoning.isEmpty {
                let expanded = viewModel.expandedReasoningIDs.contains(msg.id)
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expanded },
                        set: { val in
                            if val { viewModel.expandedReasoningIDs.insert(msg.id) }
                            else { viewModel.expandedReasoningIDs.remove(msg.id) }
                        }
                    )
                ) {
                    Text(reasoning)
                        .font(.system(size: 11.5))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .padding(.top, 4)
                } label: {
                    Label(OribarL10n.pick(en: "Thinking Process", zh: "思考过程", language: language), systemImage: "brain.head.profile")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(tokens.accent.swiftUIColor)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(tokens.cardBackground.swiftUIColor.opacity(0.6)))
            }

            HStack {
                if isUser { Spacer(minLength: 60) }
                Group {
                    if isUser {
                        Text(msg.content)
                            .font(.system(size: 13))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tokens.activeSelectionBackground.swiftUIColor))
                    } else {
                        OribarMarkdownView(markdown: msg.content, tokens: tokens, baseFontSize: 12.5, uiLanguage: language)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tokens.cardBackground.swiftUIColor.opacity(0.88)))
                    }
                }
                if !isUser { Spacer(minLength: 24) }
            }
        }
    }

}

/// AI provider setup sheet editing a local draft copy: presets and typing never touch the live
/// `providerConfig`; only **Save** commits (Cancel / Esc / click-outside discard the draft).
struct AIProviderSetupSheet: View {
    @ObservedObject var viewModel: AIChatViewModel
    let tokens: ThemeTokens
    let language: String
    @UIState private var draft: AIProviderConfigDTO

    init(viewModel: AIChatViewModel, tokens: ThemeTokens, language: String) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self._draft = UIState(initialValue: viewModel.providerConfig)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(OribarL10n.pick(en: "AI Provider Setup", zh: "AI 服务配置", language: language))
                .font(.system(size: 15, weight: .semibold))
            OribarTextField(OribarL10n.pick(en: "Provider Name", zh: "提供商名称", language: language), text: $draft.providerName, foregroundColor: tokens.primaryText.swiftUIColor, isRoundedBorder: true)
            OribarTextField(OribarL10n.pick(en: "Base URL", zh: "接口地址", language: language), text: $draft.baseURL, foregroundColor: tokens.primaryText.swiftUIColor, isRoundedBorder: true)
            OribarSecureField(OribarL10n.pick(en: "API Key", zh: "API 密钥", language: language), text: $draft.apiKey, foregroundColor: tokens.primaryText.swiftUIColor)
            HStack {
                OribarPillButton(OribarL10n.pick(en: "Use DeepSeek Preset", zh: "使用 DeepSeek 预设", language: language)) {
                    draft.providerName = "DeepSeek"
                    draft.baseURL = "https://api.deepseek.com/v1"
                    draft.selectedModel = "deepseek-reasoner"
                    if !draft.availableModels.contains("deepseek-reasoner") {
                        draft.availableModels.append("deepseek-reasoner")
                    }
                }
                Spacer()
                OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                    viewModel.showAPIKeySetupSheet = false
                }
                OribarPillButton(OribarL10n.pick(en: "Save", zh: "保存", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) {
                    viewModel.commitProviderConfig(draft)
                }
            }
        }
        .padding(18)
        .frame(width: 400)
    }
}

@MainActor
public final class AIChatWindowController {
    public let viewModel: AIChatViewModel
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?
    private var keyMonitor: Any?
    private var sheetCancellable: AnyCancellable?

    public init(viewModel: AIChatViewModel, themeManager: ThemeManager = .shared) {
        self.viewModel = viewModel
        self.themeManager = themeManager
    }

    public func show(initialPrompt: String? = nil) {
        if let initialPrompt, !initialPrompt.isEmpty {
            viewModel.draftPrompt = initialPrompt
        }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = SecondaryPanelGeometry.aiChatSize
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = panel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.setFrame(frame, display: true)
        p.onResignKeyCallback = { [weak self] in
            if self?.viewModel.isPinned == false { self?.hide() }
        }
        p.onCancelOperation = { [weak self] in
            guard let self else { return }
            if self.viewModel.showAPIKeySetupSheet {
                self.viewModel.showAPIKeySetupSheet = false
            } else {
                self.hide()
            }
        }
        p.contentView = NSHostingView(rootView: AIChatWindowView(viewModel: viewModel, tokens: themeManager.tokens))
        panel = p
        installKeyMonitor()
        observeSetupSheet()
        p.makeKeyAndOrderFront(nil)
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func hide() {
        viewModel.showAPIKeySetupSheet = false
        removeKeyMonitor()
        sheetCancellable = nil
        panel?.orderOut(nil)
    }

    /// Moves keyboard focus out of the composer into the sheet while it is open, and back afterwards,
    /// so typing can never leak into the (visually covered) chat composer.
    private func observeSetupSheet() {
        sheetCancellable = viewModel.$showAPIKeySetupSheet
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isShowing in
                guard let panel = self?.panel, panel.isVisible else { return }
                panel.makeFirstResponder(nil)
                panel.focusFirstEditableTextField(preferTextView: !isShowing)
            }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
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
        guard let panel, panel.isVisible, event.window === panel || panel.isKeyWindow else { return false }
        guard !viewModel.showAPIKeySetupSheet else { return false }
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers ?? ""
        // ⌘1…⌘9 -> switch AI role (as advertised in the sidebar)
        if mods == .command, let num = Int(chars), (1...9).contains(num) {
            return viewModel.selectRole(oneBasedIndex: num)
        }
        return false
    }
}

// MARK: - Oribar Notes Window (480 × 360 pt)

public struct NotesWindowView: View {
    @ObservedObject public var viewModel: NotesViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: NotesViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Compact Header
            HStack(spacing: 8) {
                HeaderCircleIconButton(systemName: "sidebar.left", isActive: viewModel.showSidebar, tokens: tokens) {
                    viewModel.showSidebar.toggle()
                }
                Text(OribarL10n.pick(en: "Oribar Notes", zh: "Oribar 笔记", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    OribarTextField(
                        OribarL10n.pick(en: "Search", zh: "搜索", language: language),
                        text: $viewModel.searchQuery,
                        font: .system(size: 12),
                        foregroundColor: tokens.primaryText.swiftUIColor,
                        placeholderColor: tokens.secondaryText.swiftUIColor.opacity(0.65),
                        showCaretInSnapshot: false
                    )
                    .frame(width: 90)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor.opacity(0.6)))

                HeaderCircleIconButton(systemName: "plus", tokens: tokens, tooltip: OribarL10n.pick(en: "New Note", zh: "新建笔记", language: language)) {
                    viewModel.createNewNote()
                }
                HeaderCircleIconButton(
                    systemName: viewModel.showMarkdownPreview ? "eye.fill" : "eye",
                    isActive: viewModel.showMarkdownPreview,
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Preview Markdown", zh: "预览 Markdown", language: language)
                ) {
                    viewModel.showMarkdownPreview.toggle()
                }
                HeaderCircleIconButton(
                    systemName: viewModel.isPinned ? "pin.fill" : "pin",
                    isActive: viewModel.isPinned,
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Pin Window", zh: "置顶窗口", language: language)
                ) {
                    viewModel.isPinned.toggle()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack(spacing: 0) {
                if viewModel.showSidebar {
                    recentsSidebar
                    Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)
                }
                noteEditorArea
            }
        }
        .frame(width: SecondaryPanelGeometry.notesSize.width, height: SecondaryPanelGeometry.notesSize.height)
        .oribarSurface(tokens: tokens)
    }

    private var recentsSidebar: some View {
        let filtered = viewModel.notes.filter {
            viewModel.searchQuery.isEmpty ||
                $0.title.localizedCaseInsensitiveContains(viewModel.searchQuery) ||
                $0.markdownBody.localizedCaseInsensitiveContains(viewModel.searchQuery)
        }
        return OribarScrollArea {
            OribarLazyVStack(spacing: 3) {
                ForEach(filtered) { note in
                    let isSelected = (viewModel.selectedNote?.id == note.id)
                    Button {
                        viewModel.selectedNoteID = note.id
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                if note.isPinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9))
                                        .foregroundColor(isSelected ? .white : tokens.accent.swiftUIColor)
                                }
                                Text(note.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(isSelected ? .white : tokens.primaryText.swiftUIColor)
                                    .lineLimit(1)
                            }
                            Text(DateFormatter.localizedString(from: note.updatedAt, dateStyle: .short, timeStyle: .short))
                                .font(.system(size: 10))
                                .foregroundColor(isSelected ? .white.opacity(0.8) : tokens.secondaryText.swiftUIColor)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? tokens.activeSelectionBackground.swiftUIColor : Color.clear)
                        )
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            viewModel.togglePinNote(id: note.id)
                        } label: {
                            Label(
                                note.isPinned
                                    ? OribarL10n.pick(en: "Unpin Note", zh: "取消置顶", language: language)
                                    : OribarL10n.pick(en: "Pin Note", zh: "置顶笔记", language: language),
                                systemImage: note.isPinned ? "pin.slash" : "pin.fill"
                            )
                        }
                        Button(role: .destructive) {
                            viewModel.selectedNoteID = note.id
                            viewModel.requestDeleteNote(id: note.id)
                        } label: {
                            Label(OribarL10n.pick(en: "Delete", zh: "删除", language: language), systemImage: "trash")
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 150)
        .background(tokens.leftListBackground.swiftUIColor.opacity(0.55))
    }

    @ViewBuilder
    private var noteEditorArea: some View {
        if let note = viewModel.selectedNote {
            VStack(spacing: 0) {
                if viewModel.showMarkdownPreview {
                    OribarScrollArea {
                        OribarMarkdownView(markdown: note.markdownBody, tokens: tokens, baseFontSize: 12.5)
                            .padding(12)
                    }
                } else {
                    OribarTextEditor(
                        text: Binding(
                            get: { note.markdownBody },
                            set: { viewModel.updateBody($0) }
                        ),
                        font: .system(size: 12.5),
                        foregroundColor: tokens.primaryText.swiftUIColor
                    )
                    .padding(10)
                }

                Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

                HStack(spacing: 6) {
                    Text(OribarL10n.isChinese(language) ? "\(note.markdownBody.count) 字符" : "\(note.markdownBody.count) chars")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .lineLimit(1)
                    Spacer()
                    OribarPillButton(
                        note.isPinned
                            ? OribarL10n.pick(en: "Unpin", zh: "取消置顶", language: language)
                            : OribarL10n.pick(en: "Pin Note", zh: "置顶笔记", language: language),
                        systemImage: note.isPinned ? "pin.slash" : "pin.fill",
                        tint: tokens.accent.swiftUIColor
                    ) {
                        viewModel.togglePinNote(id: note.id)
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    OribarPillButton(OribarL10n.pick(en: "Copy MD", zh: "拷贝 MD", language: language)) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(note.markdownBody, forType: .string)
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    OribarPillButton(OribarL10n.pick(en: "Delete", zh: "删除", language: language), isDestructive: true) {
                        viewModel.requestDeleteNote(id: note.id)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)

                if viewModel.pendingDeleteNoteID == note.id {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "#FF9500"))
                        Text(OribarL10n.pick(en: "Delete “\(note.title)”? This cannot be undone.", zh: "删除“\(note.title)”？此操作无法撤销。", language: language))
                            .font(.system(size: 11))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                            viewModel.cancelDeleteNote()
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        OribarPillButton(OribarL10n.pick(en: "Confirm Delete", zh: "确认删除", language: language), isProminent: true, isDestructive: true) {
                            viewModel.confirmDeleteNote()
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(tokens.cardBackground.swiftUIColor.opacity(0.9))
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                }
            }
        } else {
            VStack(spacing: 8) {
                Text(OribarL10n.pick(en: "No Note Selected", zh: "未选择笔记", language: language))
                    .font(.system(size: 13))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                OribarPillButton(OribarL10n.pick(en: "New Note", zh: "新建笔记", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) { viewModel.createNewNote() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

@MainActor
public final class NotesWindowController {
    public let viewModel: NotesViewModel
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?

    public init(viewModel: NotesViewModel, themeManager: ThemeManager = .shared) {
        self.viewModel = viewModel
        self.themeManager = themeManager
    }

    public func show() {
        viewModel.reload()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = SecondaryPanelGeometry.notesSize
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = panel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.setFrame(frame, display: true)
        p.onResignKeyCallback = { [weak self] in
            if self?.viewModel.isPinned == false { self?.hide() }
        }
        p.onCancelOperation = { [weak self] in
            self?.hide()
        }
        p.contentView = FirstMouseHostingView(rootView: NotesWindowView(viewModel: viewModel, tokens: themeManager.tokens))
        panel = p
        p.makeKeyAndOrderFront(nil)
        // Typing must land in the note body immediately (falls back to the search field when no note exists).
        p.focusFirstEditableTextField(preferTextView: true)
        // Notes load asynchronously; once the body editor exists, move focus into it unless the user
        // has already started typing a search query.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak p] in
            guard let self, let p, p.isVisible, self.viewModel.searchQuery.isEmpty else { return }
            p.focusFirstEditableTextField(retryAsync: false, preferTextView: true)
        }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}
