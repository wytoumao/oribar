import AVFoundation
import AppKit
import Foundation
import OribarCore
import PDFKit
import SwiftUI

// MARK: - Main Right Preview Pane (319 pt wide)

public struct LauncherPreviewPane: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let item: SearchItem?
    @Binding public var isMetadataMode: Bool
    public let tokens: ThemeTokens
    public let language: String
    public var onAction: ((ActionKind) -> Void)?
    public var onOpenExtensionSettings: ((String) -> Void)?
    public var onCopyText: ((String) -> Void)?

    public init(
        item: SearchItem?,
        isMetadataMode: Binding<Bool>,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        onAction: ((ActionKind) -> Void)? = nil,
        onOpenExtensionSettings: ((String) -> Void)? = nil,
        onCopyText: ((String) -> Void)? = nil
    ) {
        self.item = item
        self._isMetadataMode = isMetadataMode
        self.tokens = tokens
        self.language = language
        self.onAction = onAction
        self.onOpenExtensionSettings = onOpenExtensionSettings
        self.onCopyText = onCopyText
    }

    public var body: some View {
        ZStack {
            tokens.rightPreviewBackground.swiftUIColor
                .opacity(tokens.style == .glass ? 0.35 : 0.85)

            if let item {
                VStack(spacing: 0) {
                    previewHeader(for: item)
                    Rectangle()
                        .fill(tokens.divider.swiftUIColor)
                        .frame(height: 1)
                    previewBody(for: item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 8) {
                    Text(OribarL10n.pick(en: "No Preview", zh: "无预览", language: language))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: LauncherGeometry.rightPreviewWidth)
    }

    @ViewBuilder
    private func previewHeader(for item: SearchItem) -> some View {
        HStack(spacing: 10) {
            ItemIconView(item: item, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.82)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.88)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            HeaderCircleIconButton(
                systemName: isMetadataMode
                    ? "arrow.up.left.and.arrow.down.right"
                    : "arrow.down.right.and.arrow.up.left",
                isActive: isMetadataMode,
                tokens: tokens,
                tooltip: OribarL10n.pick(en: "Toggle Info / Preview (⌘L)", zh: "切换预览 / 简介 (⌘L)", language: language)
            ) {
                isMetadataMode.toggle()
            }

            if isOffscreenSnapshot {
                HeaderCircleIconButton(systemName: "gearshape", tokens: tokens) {}
            } else {
                Menu {
                    Button(OribarL10n.pick(en: "Toggle Metadata View (⌘L)", zh: "切换简介视图 (⌘L)", language: language)) {
                        isMetadataMode.toggle()
                    }
                    if let path = item.filePath {
                        Button(OribarL10n.pick(en: "Copy Path", zh: "拷贝路径", language: language)) {
                            onCopyText?(path)
                        }
                        Button(OribarL10n.pick(en: "Show in Finder", zh: "在访达中显示", language: language)) {
                            onAction?(.showInFinder)
                        }
                    }
                    Divider()
                    Button(OribarL10n.pick(en: "Extension Settings…", zh: "扩展设置…", language: language)) {
                        onOpenExtensionSettings?(item.category.rawValue)
                    }
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24, height: 24)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: LauncherGeometry.previewHeaderHeight)
    }

    @ViewBuilder
    private func previewBody(for item: SearchItem) -> some View {
        if isMetadataMode {
            MetadataTablePreviewView(item: item, tokens: tokens, language: language, onAction: onAction)
        } else {
            switch item.preview {
            case .none:
                MetadataTablePreviewView(item: item, tokens: tokens, language: language, onAction: onAction)
            case .metadata(let title, let subtitle, _, let rows):
                AppAndMetadataHeroPreviewView(
                    item: item,
                    title: title,
                    subtitle: subtitle,
                    rows: rows,
                    tokens: tokens,
                    language: language,
                    onAction: onAction
                )
            case .text(_, let body, let languageName):
                SyntaxHighlightedCodeView(code: body, language: languageName, tokens: tokens, showCopyButton: true)
                    .padding(10)
            case .markdown(_, let md):
                OribarScrollArea {
                    OribarMarkdownView(markdown: md, tokens: tokens, baseFontSize: 12.5)
                        .padding(12)
                }
            case .image(let path, let dimensions):
                ImageFilePreviewView(path: path, dimensions: dimensions, tokens: tokens)
            case .pdf(let path):
                PDFFilePreviewView(path: path, tokens: tokens)
            case .audio(let path, let duration):
                MediaPlayerPreviewView(path: path, isVideo: false, duration: duration, tokens: tokens)
            case .video(let path, let duration):
                MediaPlayerPreviewView(path: path, isVideo: true, duration: duration, tokens: tokens)
            case .archiveTree(let path, let nodes):
                OutlineTreePreviewView(rootPath: path, nodes: nodes, isArchive: true, tokens: tokens, language: language)
            case .folderTree(let path, let nodes):
                OutlineTreePreviewView(rootPath: path, nodes: nodes, isArchive: false, tokens: tokens, language: language)
            case .hotList(let source, let entries, let isLive):
                HotListPreviewView(source: source, entries: entries, isLive: isLive, tokens: tokens, language: language)
            case .systemCommand(let keyword, let needsConfirm, let lastExecuted):
                SystemCommandPreviewView(
                    item: item,
                    keyword: keyword,
                    needsConfirm: needsConfirm,
                    lastExecuted: lastExecuted,
                    tokens: tokens,
                    language: language
                )
            case .calculator(let expression, let result, let uppercase):
                CalculatorPreviewView(
                    expression: expression,
                    result: result,
                    uppercaseChinese: uppercase,
                    tokens: tokens,
                    language: language,
                    onCopy: { text in onCopyText?(text) }
                )
            case .json(let raw, let formatted):
                JSONFormatterPreviewView(raw: raw, formatted: formatted, tokens: tokens, onCopy: { onCopyText?($0) })
            }
        }
    }
}

// MARK: - App & Metadata Table Preview (42 pt pitch)

public struct AppAndMetadataHeroPreviewView: View {
    public let item: SearchItem
    public let title: String
    public let subtitle: String?
    public let rows: [MetadataRow]
    public let tokens: ThemeTokens
    public let language: String
    public var onAction: ((ActionKind) -> Void)?

    public init(
        item: SearchItem,
        title: String,
        subtitle: String?,
        rows: [MetadataRow],
        tokens: ThemeTokens,
        language: String,
        onAction: ((ActionKind) -> Void)?
    ) {
        self.item = item
        self.title = title
        self.subtitle = subtitle
        self.rows = rows
        self.tokens = tokens
        self.language = language
        self.onAction = onAction
    }

    public var body: some View {
        OribarScrollArea {
            VStack(spacing: 0) {
                let lowerTitle = item.title.lowercased()
                if item.id == "app-oribar" || item.id == "app-oribar" || lowerTitle == "oribar" || lowerTitle == "oribar" {
                    oribarSelfActionsSection
                } else {
                    VStack(spacing: 8) {
                        if let swatchHex = item.metadata["colorHex"], !swatchHex.isEmpty {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(hex: swatchHex))
                                .frame(width: 72, height: 72)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1)
                                )
                                .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
                                .padding(.top, 18)
                        } else {
                            ItemIconView(item: item, size: 78)
                                .padding(.top, 18)
                        }
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11.5))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                        }
                    }
                    .padding(.bottom, 16)

                    if item.category == .windowLayout {
                        WindowLayoutDiagramPreview(item: item, tokens: tokens)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                    }

                    metadataRowsList(rows)
                }
            }
        }
    }

    private var oribarSelfActionsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(OribarL10n.pick(en: "Actions", zh: "动作", language: language))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 6)

            let selfActions: [(String, String, Color, ActionKind)] = [
                (OribarL10n.pick(en: "Open Settings", zh: "打开设置", language: language), "gearshape.fill", Color(hex: "#8E8E93"), .custom("openSettings")),
                (OribarL10n.pick(en: "Check Update 1.0.0", zh: "检查更新 1.0.0", language: language), "arrow.triangle.2.circlepath.circle.fill", Color(hex: "#0284C7"), .custom("checkUpdate")),
                (OribarL10n.pick(en: "Quit Oribar", zh: "退出 Oribar", language: language), "power.circle.fill", Color(hex: "#FF3B30"), .quitApp),
                (OribarL10n.pick(en: "Restart Oribar", zh: "重启 Oribar", language: language), "arrow.clockwise.circle.fill", Color(hex: "#34C759"), .restartApp),
                (OribarL10n.pick(en: "What's New", zh: "最新功能", language: language), "sparkles.square.filled.on.square", Color(hex: "#06B6D4"), .openLink)
            ]

            ForEach(Array(selfActions.enumerated()), id: \.offset) { _, row in
                Button {
                    onAction?(row.3)
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(row.2)
                            Image(systemName: row.1)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                        }
                        .frame(width: 22, height: 22)

                        Text(row.0)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func metadataRowsList(_ rows: [MetadataRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                if idx > 0 {
                    Rectangle()
                        .fill(tokens.divider.swiftUIColor)
                        .frame(height: 1)
                        .padding(.horizontal, 14)
                }
                HStack(spacing: 10) {
                    Text(OribarL10n.localizedMetadataLabel(row.label, language: language))
                        .font(.system(size: 12))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Spacer(minLength: 8)
                    Text(OribarL10n.localizedMetadataValue(row.value, language: language))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 14)
                .frame(height: LauncherGeometry.metadataRowHeight)
            }
        }
    }
}

public struct MetadataTablePreviewView: View {
    public let item: SearchItem
    public let tokens: ThemeTokens
    public let language: String
    public var onAction: ((ActionKind) -> Void)?

    public init(item: SearchItem, tokens: ThemeTokens, language: String, onAction: ((ActionKind) -> Void)?) {
        self.item = item
        self.tokens = tokens
        self.language = language
        self.onAction = onAction
    }

    public var body: some View {
        let rows: [MetadataRow] = {
            if case .metadata(_, _, _, let explicitRows) = item.preview, !explicitRows.isEmpty {
                return explicitRows
            }
            var built: [MetadataRow] = [
                MetadataRow(label: OribarL10n.pick(en: "Category", zh: "类别", language: language), value: item.category.rawValue)
            ]
            if let path = item.filePath {
                built.append(MetadataRow(label: OribarL10n.pick(en: "Path", zh: "路径", language: language), value: (path as NSString).abbreviatingWithTildeInPath))
            }
            if let url = item.urlString {
                built.append(MetadataRow(label: "URL", value: url))
            }
            if let bundleID = item.bundleIdentifier {
                built.append(MetadataRow(label: "Bundle ID", value: bundleID))
            }
            for (k, v) in item.metadata.sorted(by: { $0.key < $1.key }) {
                built.append(MetadataRow(label: k, value: v))
            }
            return built
        }()

        AppAndMetadataHeroPreviewView(
            item: item,
            title: item.title,
            subtitle: item.subtitle,
            rows: rows,
            tokens: tokens,
            language: language,
            onAction: onAction
        )
    }
}

// MARK: - Image & PDF Previews

public struct ImageFilePreviewView: View {
    public let path: String
    public let dimensions: String?
    public let tokens: ThemeTokens

    public init(path: String, dimensions: String?, tokens: ThemeTokens) {
        self.path = path
        self.dimensions = dimensions
        self.tokens = tokens
    }

    public var body: some View {
        let nsImage = NSImage(contentsOfFile: path)
        VStack(spacing: 10) {
            if let nsImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
                    .padding(14)

                let dimLabel = dimensions ?? "\(Int(nsImage.size.width)) × \(Int(nsImage.size.height)) pt"
                Text(dimLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tokens.cardBackground.swiftUIColor.opacity(0.75)))
                    .padding(.bottom, 10)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 42))
                        .foregroundColor(tokens.accent.swiftUIColor)
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    if let dimensions {
                        Text(dimensions)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PDFKitRepresentable: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.document = PDFDocument(url: url)
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document?.documentURL != url {
            nsView.document = PDFDocument(url: url)
        }
    }
}

public struct PDFFilePreviewView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let path: String
    public let tokens: ThemeTokens

    public init(path: String, tokens: ThemeTokens) {
        self.path = path
        self.tokens = tokens
    }

    public var body: some View {
        let url = URL(fileURLWithPath: path)
        if !isOffscreenSnapshot && FileManager.default.fileExists(atPath: path) {
            PDFKitRepresentable(url: url)
                .padding(8)
        } else {
            let doc = PDFDocument(url: url)
            VStack(spacing: 10) {
                if let page = doc?.page(at: 0) {
                    let thumb = page.thumbnail(of: CGSize(width: 260, height: 340), for: .cropBox)
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(radius: 3)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 200, height: 260)
                        .overlay(
                            VStack(spacing: 8) {
                                Image(systemName: "doc.richtext.fill")
                                    .font(.system(size: 36))
                                    .foregroundColor(.red)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.black)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 12)
                            }
                        )
                        .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
                }
                Text(doc.map { "\($0.pageCount) pages" } ?? "PDF Document")
                    .font(.system(size: 11))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
            }
            .padding(14)
        }
    }
}

// MARK: - Audio & Video Player Preview

public struct MediaPlayerPreviewView: View {
    public let path: String
    public let isVideo: Bool
    public let duration: TimeInterval?
    public let tokens: ThemeTokens

    @UIState private var isPlaying = false
    @UIState private var isMuted = false
    @UIState private var progress: Double = 0.25
    @UIState private var player: AVPlayer?

    public init(path: String, isVideo: Bool, duration: TimeInterval?, tokens: ThemeTokens) {
        self.path = path
        self.isVideo = isVideo
        self.duration = duration
        self.tokens = tokens
    }

    public var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: isVideo
                                ? [Color(hex: "#1C1C1E"), Color(hex: "#2C2C2E")]
                                : [Color(hex: "#F24965"), Color(hex: "#FA2D48")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: isVideo ? 260 : 120, height: isVideo ? 160 : 120)
                    .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)

                Image(systemName: isVideo ? "film.fill" : "music.note")
                    .font(.system(size: isVideo ? 38 : 48, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
            }

            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(tokens.primaryText.swiftUIColor)
                .lineLimit(1)
                .padding(.top, 14)
                .padding(.horizontal, 16)

            Spacer()

            // Inline scrubber bar
            HStack(spacing: 8) {
                Button {
                    isMuted.toggle()
                    player?.isMuted = isMuted
                } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                .buttonStyle(.plain)

                Button {
                    togglePlayback()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                }
                .buttonStyle(.plain)

                OribarSlider(value: $progress, in: 0...1, accentColor: tokens.accent.swiftUIColor)

                Text(formattedTime((duration ?? 185) * progress))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(tokens.cardBackground.swiftUIColor.opacity(0.45))
            .overlay(Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1), alignment: .top)
        }
    }

    private func togglePlayback() {
        if player == nil && FileManager.default.fileExists(atPath: path) {
            player = AVPlayer(url: URL(fileURLWithPath: path))
        }
        isPlaying.toggle()
        if isPlaying {
            player?.play()
        } else {
            player?.pause()
        }
    }

    private func formattedTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

// MARK: - Expandable Folder & Archive Outline Tree

public struct OutlineTreePreviewView: View {
    public let rootPath: String
    public let nodes: [PreviewTreeNode]
    public let isArchive: Bool
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var expandedIDs: Set<String> = []
    @UIState private var lazyNodes: [PreviewTreeNode]?
    @UIState private var lazyTimedOut = false

    public init(rootPath: String, nodes: [PreviewTreeNode], isArchive: Bool, tokens: ThemeTokens, language: String) {
        self.rootPath = rootPath
        self.nodes = nodes
        self.isArchive = isArchive
        self.tokens = tokens
        self.language = language
    }

    private struct FlattenedNode: Identifiable {
        let id: String
        let node: PreviewTreeNode
        let depth: Int
        let rowIndex: Int
    }

    private var effectiveNodes: [PreviewTreeNode] {
        nodes.isEmpty ? (lazyNodes ?? []) : nodes
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(OribarL10n.pick(en: "Name", zh: "名称", language: language))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                Text(isArchive
                    ? OribarL10n.pick(en: "Size", zh: "大小", language: language)
                    : OribarL10n.pick(en: "Modified", zh: "修改日期", language: language))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(tokens.cardBackground.swiftUIColor.opacity(0.35))

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            if lazyTimedOut && effectiveNodes.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "lock.shield")
                        .font(.system(size: 22))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Text(OribarL10n.pick(
                        en: "Folder preview unavailable (permission required or timed out)",
                        zh: "目录预览暂不可用（需要系统权限或读取超时）",
                        language: language
                    ))
                    .font(.system(size: 11.5))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OribarScrollArea {
                    OribarLazyVStack(spacing: 0) {
                        ForEach(flattenedRows) { row in
                            HStack(spacing: 6) {
                                if row.node.isDirectory || !row.node.children.isEmpty {
                                    Button {
                                        if expandedIDs.contains(row.id) {
                                            expandedIDs.remove(row.id)
                                        } else {
                                            expandedIDs.insert(row.id)
                                        }
                                    } label: {
                                        Image(systemName: expandedIDs.contains(row.id) ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                                            .frame(width: 14, height: 14)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Spacer().frame(width: 14)
                                }

                                Image(systemName: row.node.isDirectory ? "folder.fill" : "doc.text")
                                    .font(.system(size: 12))
                                    .foregroundColor(row.node.isDirectory ? Color(hex: "#3DA5F4") : tokens.secondaryText.swiftUIColor)

                                Text(row.node.name)
                                    .font(.system(size: 12))
                                    .foregroundColor(tokens.primaryText.swiftUIColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                Spacer()

                                Text(trailingLabel(for: row.node))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                            }
                            .padding(.leading, CGFloat(10 + row.depth * 14))
                            .padding(.trailing, 12)
                            .frame(height: 26)
                            .background(row.rowIndex.isMultiple(of: 2) ? Color.clear : tokens.primaryText.swiftUIColor.opacity(0.03))
                        }
                    }
                }
            }
        }
        .onAppear {
            if expandedIDs.isEmpty {
                for node in effectiveNodes.prefix(2) where !node.children.isEmpty {
                    expandedIDs.insert(node.id)
                }
            }
        }
        .task(id: rootPath) {
            lazyNodes = nil
            lazyTimedOut = false
            guard !isArchive, nodes.isEmpty, !rootPath.isEmpty else { return }
            let targetPath = rootPath
            let (loaded, timedOut) = await Self.loadImmediateChildrenWithTimeout(at: targetPath, timeoutSeconds: 1.0)
            if !Task.isCancelled {
                lazyNodes = loaded
                lazyTimedOut = timedOut
            }
        }
    }

    private var flattenedRows: [FlattenedNode] {
        var result: [FlattenedNode] = []
        func walk(_ list: [PreviewTreeNode], depth: Int) {
            for node in list {
                let idx = result.count
                result.append(FlattenedNode(id: node.id, node: node, depth: depth, rowIndex: idx))
                if expandedIDs.contains(node.id) && !node.children.isEmpty {
                    walk(node.children, depth: depth + 1)
                }
            }
        }
        walk(effectiveNodes, depth: 0)
        return result
    }

    private static func loadImmediateChildrenWithTimeout(
        at path: String,
        timeoutSeconds: TimeInterval
    ) async -> ([PreviewTreeNode], Bool) {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var finished = false
            func complete(_ nodes: [PreviewTreeNode], timedOut: Bool) {
                lock.lock()
                let shouldResume = !finished
                finished = true
                lock.unlock()
                if shouldResume {
                    continuation.resume(returning: (nodes, timedOut))
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                complete([], timedOut: true)
            }

            DispatchQueue.global(qos: .utility).async {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
                guard let contents = try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles]
                ) else {
                    complete([], timedOut: false)
                    return
                }
                let sorted = contents.sorted { lhs, rhs in
                    let lDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    let rDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if lDir != rDir { return lDir && !rDir }
                    return lhs.lastPathComponent.localizedCaseInsensitiveCompare(rhs.lastPathComponent) == .orderedAscending
                }
                let mapped = sorted.prefix(60).map { child -> PreviewTreeNode in
                    let rv = try? child.resourceValues(forKeys: Set(keys))
                    let isDirectory = (rv?.isDirectory ?? false) && !(rv?.isPackage ?? false)
                    return PreviewTreeNode(
                        id: child.path,
                        name: child.lastPathComponent,
                        isDirectory: isDirectory,
                        sizeBytes: isDirectory ? nil : rv?.fileSize.map { Int64($0) },
                        modifiedAt: rv?.contentModificationDate
                    )
                }
                complete(mapped, timedOut: false)
            }
        }
    }

    private func trailingLabel(for node: PreviewTreeNode) -> String {
        if let bytes = node.sizeBytes, !node.isDirectory {
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
        if let date = node.modifiedAt {
            let df = DateFormatter()
            df.dateFormat = "MM/dd HH:mm"
            return df.string(from: date)
        }
        return "--"
    }
}

// MARK: - Direct Link Hotlist, System Command, Calculator, JSON, Window Diagram

public struct HotListPreviewView: View {
    public let source: String
    public let entries: [HotListEntry]
    public let isLive: Bool
    public let tokens: ThemeTokens
    public let language: String

    public init(
        source: String,
        entries: [HotListEntry],
        isLive: Bool = false,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.source = source
        self.entries = entries
        self.isLive = isLive
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        OribarScrollArea {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(source)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Spacer()
                    if isLive {
                        Text("LIVE")
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color(hex: "#FF3B30")))
                    } else {
                        Text(OribarL10n.pick(en: "OFFLINE", zh: "离线示例", language: language))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tokens.secondaryText.swiftUIColor.opacity(0.16)))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                ForEach(entries) { entry in
                    Button {
                        if let urlStr = entry.urlString, let url = URL(string: urlStr) {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("\(entry.rank)")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundColor(rankColor(entry.rank))
                                .frame(width: 20, alignment: .trailing)

                            Text(entry.title)
                                .font(.system(size: 12.5))
                                .foregroundColor(tokens.primaryText.swiftUIColor)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer(minLength: 4)

                            if let tag = entry.tag, !tag.isEmpty {
                                Text(tag)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(tag == "热" || tag == "HOT" ? Color(hex: "#FF9500") : Color(hex: "#FF3B30"))
                                    )
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func rankColor(_ rank: Int) -> Color {
        switch rank {
        case 1: return Color(hex: "#FF3B30")
        case 2: return Color(hex: "#FF7A00")
        case 3: return Color(hex: "#FFAA00")
        default: return tokens.secondaryText.swiftUIColor
        }
    }
}

public struct SystemCommandPreviewView: View {
    public let item: SearchItem
    public let keyword: String
    @UIState private var needsConfirm: Bool
    public let lastExecuted: Date?
    public let tokens: ThemeTokens
    public let language: String

    public init(
        item: SearchItem,
        keyword: String,
        needsConfirm: Bool,
        lastExecuted: Date?,
        tokens: ThemeTokens,
        language: String
    ) {
        self.item = item
        self.keyword = keyword
        self._needsConfirm = UIState(initialValue: needsConfirm)
        self.lastExecuted = lastExecuted
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                ItemIconView(item: item, size: 78)
                    .padding(.top, 24)
                Text(item.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }
            .padding(.bottom, 22)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1).padding(.horizontal, 14)
            HStack {
                Text(OribarL10n.pick(en: "System Command", zh: "系统命令", language: language))
                    .font(.system(size: 12))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                Text(keyword)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(tokens.cardBackground.swiftUIColor))
            }
            .padding(.horizontal, 14)
            .frame(height: LauncherGeometry.metadataRowHeight)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1).padding(.horizontal, 14)
            HStack {
                Text(OribarL10n.pick(en: "Confirmation", zh: "二次确认", language: language))
                    .font(.system(size: 12))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                OribarSwitchToggle(isOn: $needsConfirm, tint: tokens.accent.swiftUIColor, isMini: true)
            }
            .padding(.horizontal, 14)
            .frame(height: LauncherGeometry.metadataRowHeight)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1).padding(.horizontal, 14)
            HStack {
                Text(OribarL10n.pick(en: "Last Opened", zh: "上次打开时间", language: language))
                    .font(.system(size: 12))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                Text(lastExecuted.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? "—")
                    .font(.system(size: 12))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }
            .padding(.horizontal, 14)
            .frame(height: LauncherGeometry.metadataRowHeight)
            Spacer()
        }
    }
}

public struct CalculatorPreviewView: View {
    public let expression: String
    public let result: String
    public let uppercaseChinese: String?
    public let tokens: ThemeTokens
    public let language: String
    public var onCopy: ((String) -> Void)?

    public init(
        expression: String,
        result: String,
        uppercaseChinese: String?,
        tokens: ThemeTokens,
        language: String,
        onCopy: ((String) -> Void)? = nil
    ) {
        self.expression = expression
        self.result = result
        self.uppercaseChinese = uppercaseChinese
        self.tokens = tokens
        self.language = language
        self.onCopy = onCopy
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(expression)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Text(result)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                    .fill(tokens.cardBackground.swiftUIColor.opacity(0.85))
            )

            if let uppercaseChinese, !uppercaseChinese.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(OribarL10n.pick(en: "Uppercase Numeral", zh: "大写金额", language: language))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    HStack {
                        Text(uppercaseChinese)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        Spacer()
                        OribarPillButton(OribarL10n.pick(en: "Copy", zh: "复制", language: language)) {
                            onCopy?(uppercaseChinese)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.cardBackground.swiftUIColor.opacity(0.6))
                    )
                }
            }

            HStack(spacing: 8) {
                OribarPillButton(OribarL10n.pick(en: "Copy Result", zh: "复制结果", language: language), isProminent: true, tint: tokens.accent.swiftUIColor) {
                    onCopy?(result)
                }
                OribarPillButton(OribarL10n.pick(en: "Copy Expression", zh: "复制算式", language: language)) {
                    onCopy?(expression)
                }
            }

            Spacer()
        }
        .padding(14)
    }
}

public struct JSONFormatterPreviewView: View {
    public let raw: String
    @UIState private var formattedText: String
    @UIState private var isValid = true
    @UIState private var statusText = "Valid JSON"
    public let tokens: ThemeTokens
    public var onCopy: ((String) -> Void)?

    public init(raw: String, formatted: String, tokens: ThemeTokens, onCopy: ((String) -> Void)? = nil) {
        self.raw = raw
        self._formattedText = UIState(initialValue: formatted)
        self.tokens = tokens
        self.onCopy = onCopy
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(statusText, systemImage: isValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isValid ? .green : .orange)
                Spacer()
                OribarPillButton("Format") { transformJSON(pretty: true, sortKeys: false) }
                OribarPillButton("Sort") { transformJSON(pretty: true, sortKeys: true) }
                OribarPillButton("Minify") { transformJSON(pretty: false, sortKeys: false) }
            }

            SyntaxHighlightedCodeView(code: formattedText, language: "json", tokens: tokens, showCopyButton: true)
        }
        .padding(10)
    }

    private func transformJSON(pretty: Bool, sortKeys: Bool) {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            isValid = false
            statusText = "Invalid JSON"
            return
        }
        var opts: JSONSerialization.WritingOptions = []
        if pretty { opts.insert(.prettyPrinted) }
        if sortKeys { opts.insert(.sortedKeys) }
        if let out = try? JSONSerialization.data(withJSONObject: obj, options: opts),
           let str = String(data: out, encoding: .utf8) {
            formattedText = str
            isValid = true
            statusText = pretty ? (sortKeys ? "Sorted" : "Formatted") : "Minified"
        }
    }
}

public struct WindowLayoutDiagramPreview: View {
    public let item: SearchItem
    public let tokens: ThemeTokens

    public init(item: SearchItem, tokens: ThemeTokens) {
        self.item = item
        self.tokens = tokens
    }

    public var body: some View {
        let preset = WindowLayoutPreset.allCases.first(where: { item.id.contains($0.rawValue) || item.title == $0.displayName })
        let screenRect = CGRect(x: 0, y: 0, width: 160, height: 100)
        let targetRect = preset?.targetFrame(
            current: CGRect(x: 30, y: 20, width: 80, height: 60),
            visibleFrame: screenRect
        ) ?? CGRect(x: 0, y: 0, width: 80, height: 100)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1)
                )
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(tokens.accent.swiftUIColor.opacity(0.32))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(tokens.accent.swiftUIColor, lineWidth: 1.5)
                )
                .frame(width: max(16, targetRect.width - 6), height: max(16, targetRect.height - 6))
                .offset(x: targetRect.minX + 3, y: targetRect.minY + 3)
        }
        .frame(width: screenRect.width, height: screenRect.height)
    }
}
