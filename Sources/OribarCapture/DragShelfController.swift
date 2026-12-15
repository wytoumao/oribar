import AppKit
import CoreGraphics
import Foundation
import OribarCore

// MARK: - Drag-and-Drop Shelf Models (拖放架)

public enum ShelfItemKind: String, Codable, Hashable, Sendable {
    case image
    case file
    case text
}

public struct ShelfItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let kind: ShelfItemKind
    public var title: String
    public var fileURL: URL?
    public var imageData: Data?
    public var textContent: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: ShelfItemKind,
        title: String,
        fileURL: URL? = nil,
        imageData: Data? = nil,
        textContent: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.fileURL = fileURL
        self.imageData = imageData
        self.textContent = textContent
        self.createdAt = createdAt
    }
}

@MainActor
public final class DragShelfManager: ObservableObject {
    @Published public var mode: DragShelfMode
    @Published public private(set) var items: [ShelfItem] = []
    @Published public var isExpanded: Bool

    public let stagingDirectory: URL

    public init(
        mode: DragShelfMode = .regular,
        stagingDirectory: URL? = nil
    ) {
        self.mode = mode
        self.isExpanded = (mode == .regular)
        self.stagingDirectory = stagingDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarDragShelf", isDirectory: true)
    }

    @discardableResult
    public func addImage(_ image: CGImage, title: String = "Screenshot") throws -> ShelfItem {
        let encoded = try ScreenshotExporter.encode(image, format: .png)
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let id = UUID()
        let filename = "\(ScreenshotExporter.formatFilename(template: "Shelf_{date}_{time}"))_\(id.uuidString.prefix(6)).png"
        let url = stagingDirectory.appendingPathComponent(filename)
        try encoded.data.write(to: url, options: .atomic)

        let item = ShelfItem(
            id: id,
            kind: .image,
            title: title,
            fileURL: url,
            imageData: encoded.data
        )
        items.append(item)
        return item
    }

    @discardableResult
    public func addFileURL(_ url: URL) -> ShelfItem {
        let item = ShelfItem(
            kind: .file,
            title: url.lastPathComponent,
            fileURL: url
        )
        items.append(item)
        return item
    }

    @discardableResult
    public func addText(_ text: String, title: String? = nil) throws -> ShelfItem {
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let id = UUID()
        let url = stagingDirectory.appendingPathComponent("Snippet_\(id.uuidString.prefix(6)).txt")
        try text.data(using: .utf8)?.write(to: url, options: .atomic)

        let resolvedTitle = title ?? String(text.prefix(32))
        let item = ShelfItem(
            id: id,
            kind: .text,
            title: resolvedTitle,
            fileURL: url,
            textContent: text
        )
        items.append(item)
        return item
    }

    public func remove(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            let removed = items.remove(at: idx)
            if removed.kind != .file, let url = removed.fileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    public func clear() {
        for item in items where item.kind != .file {
            if let url = item.fileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
        items.removeAll()
    }

    public func setMode(_ newMode: DragShelfMode) {
        mode = newMode
        switch newMode {
        case .regular: isExpanded = true
        case .mini, .hanging, .off: isExpanded = false
        }
    }

    public func toggleMiniExpansion() {
        guard mode == .mini else { return }
        isExpanded.toggle()
    }

    @discardableResult
    public func acceptDrop(from pasteboard: NSPasteboard) -> Int {
        var added = 0
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            for url in urls {
                addFileURL(url)
                added += 1
            }
            return added
        }

        if let pngData = pasteboard.data(forType: .png),
           let nsImage = NSImage(data: pngData),
           let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            if (try? addImage(cg, title: "Dropped Image")) != nil {
                added += 1
            }
            return added
        }

        if let str = pasteboard.string(forType: .string), !str.isEmpty {
            if (try? addText(str)) != nil {
                added += 1
            }
        }
        return added
    }

    public func pasteboardWriters() -> [NSPasteboardWriting] {
        items.compactMap { item -> NSPasteboardWriting? in
            if let url = item.fileURL {
                return url as NSURL
            }
            if let text = item.textContent {
                return text as NSString
            }
            return nil
        }
    }
}

// MARK: - DragShelfPanelController (Edge Overlay NSPanel)

@MainActor
public final class DragShelfPanelController {
    public static let fullShelfSize = CGSize(width: 220, height: 160)
    public static let miniTabSize = CGSize(width: 20, height: 64)

    public let manager: DragShelfManager
    private var panel: NSPanel?

    public init(manager: DragShelfManager? = nil) {
        self.manager = manager ?? DragShelfManager()
    }

    public func resolvedPanelSize() -> CGSize {
        switch manager.mode {
        case .off, .hanging:
            return .zero
        case .regular:
            return Self.fullShelfSize
        case .mini:
            return manager.isExpanded ? Self.fullShelfSize : Self.miniTabSize
        }
    }

    @discardableResult
    public func show(on screen: NSScreen? = NSScreen.main) -> NSPanel? {
        let size = resolvedPanelSize()
        guard size.width > 0, size.height > 0 else {
            hide()
            return nil
        }

        let visible = (screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(
            x: visible.maxX - size.width - (manager.mode == .mini && !manager.isExpanded ? 0 : 12),
            y: visible.midY - size.height / 2
        )
        let rect = CGRect(origin: origin, size: size)

        if let panel {
            panel.setFrame(rect, display: true)
            panel.contentView?.needsDisplay = true
            panel.orderFrontRegardless()
            return panel
        }

        let newPanel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true

        let shelfView = DragShelfCanvasView(manager: manager, controller: self)
        newPanel.contentView = shelfView
        self.panel = newPanel
        newPanel.orderFrontRegardless()
        return newPanel
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}

@MainActor
private final class DragShelfCanvasView: NSView, NSDraggingSource {
    private weak var manager: DragShelfManager?
    private weak var controller: DragShelfPanelController?

    init(manager: DragShelfManager, controller: DragShelfPanelController) {
        self.manager = manager
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .png, .tiff, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : .generic
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let manager else { return false }
        let added = manager.acceptDrop(from: sender.draggingPasteboard)
        if added > 0 {
            needsDisplay = true
            return true
        }
        return false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let manager else { return }
        let radius: CGFloat = 14
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor.windowBackgroundColor.withAlphaComponent(0.88).setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()

        if manager.mode == .mini && !manager.isExpanded {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 16, weight: .bold),
                .foregroundColor: NSColor.labelColor
            ]
            NSString(string: "‹").draw(at: CGPoint(x: 6, y: bounds.midY - 10), withAttributes: attrs)
            return
        }

        let title = manager.items.isEmpty ? "Drop files or screenshots" : "\(manager.items.count) item(s) ready"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        NSString(string: title).draw(in: bounds.insetBy(dx: 14, dy: 14), withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        guard let manager else { return }
        if manager.mode == .mini && !manager.isExpanded {
            manager.toggleMiniExpansion()
            _ = controller?.show()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let manager else { return }
        let writers = manager.pasteboardWriters()
        guard !writers.isEmpty else { return }
        let items = writers.map { writer -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: writer)
            item.setDraggingFrame(bounds.insetBy(dx: 24, dy: 24), contents: nil)
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }
}
