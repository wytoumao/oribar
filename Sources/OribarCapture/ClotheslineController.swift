import AppKit
import CoreGraphics
import Foundation
import OribarCore

// MARK: - Clothesline Mode Models (晾衣架)

public struct ClotheslineItem: Identifiable, @unchecked Sendable {
    public let id: UUID
    public var title: String
    public let image: CGImage
    public let pngData: Data
    public var fileURL: URL?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        image: CGImage,
        pngData: Data,
        fileURL: URL? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.image = image
        self.pngData = pngData
        self.fileURL = fileURL
        self.createdAt = createdAt
    }
}

@MainActor
public final class ClotheslineManager: ObservableObject {
    @Published public private(set) var items: [ClotheslineItem] = []
    @Published public var ropeStyle: DragShelfRopeStyle
    @Published public var isHoverRevealed: Bool = false
    @Published public var isVisible: Bool = true
    @Published public var maxItems: Int = 8

    public let stagingDirectory: URL

    public init(
        ropeStyle: DragShelfRopeStyle = .classic,
        stagingDirectory: URL? = nil
    ) {
        self.ropeStyle = ropeStyle
        self.stagingDirectory = stagingDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarClothesline", isDirectory: true)
    }

    @discardableResult
    public func hangImage(
        _ image: CGImage,
        title: String = "Screenshot"
    ) throws -> ClotheslineItem {
        let encoded = try ScreenshotExporter.encode(image, format: .png)
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let id = UUID()
        let fileName = "\(ScreenshotExporter.formatFilename(template: "Oribar_{date}_{time}"))_\(id.uuidString.prefix(6)).png"
        let fileURL = stagingDirectory.appendingPathComponent(fileName)
        try encoded.data.write(to: fileURL, options: .atomic)

        let item = ClotheslineItem(
            id: id,
            title: title,
            image: image,
            pngData: encoded.data,
            fileURL: fileURL
        )
        items.append(item)
        if items.count > maxItems {
            let dropped = items.removeFirst()
            if let oldURL = dropped.fileURL {
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
        return item
    }

    public func remove(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            let item = items.remove(at: idx)
            if let url = item.fileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    public func clear() {
        for item in items {
            if let url = item.fileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
        items.removeAll()
    }

    public func moveItem(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              items.indices.contains(sourceIndex),
              destinationIndex >= 0,
              destinationIndex <= items.count else {
            return
        }
        let item = items.remove(at: sourceIndex)
        let target = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
        items.insert(item, at: min(target, items.count))
    }

    public func copyToPasteboard(id: UUID, pasteboard: NSPasteboard = .general) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        pasteboard.clearContents()
        pasteboard.setData(item.pngData, forType: .png)
        if let url = item.fileURL {
            pasteboard.writeObjects([url as NSURL])
        }
        return true
    }

    public func prepareDragFileURL(for id: UUID) -> URL? {
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        if let existing = item.fileURL, FileManager.default.fileExists(atPath: existing.path) {
            return existing
        }
        try? FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let url = stagingDirectory.appendingPathComponent("Clothesline_\(id.uuidString.prefix(8)).png")
        try? item.pngData.write(to: url, options: .atomic)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].fileURL = url
        }
        return url
    }
}

// MARK: - ClotheslinePanelController (Top-Edge Borderless NSPanel)

@MainActor
public final class ClotheslinePanelController {
    public let manager: ClotheslineManager
    private var panel: NSPanel?

    public init(manager: ClotheslineManager? = nil) {
        self.manager = manager ?? ClotheslineManager()
    }

    @discardableResult
    public func show(on screen: NSScreen? = NSScreen.main) -> NSPanel {
        let targetScreen = screen ?? NSScreen.main
        let visible = targetScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 870)
        let height: CGFloat = 156
        let rect = CGRect(
            x: visible.minX,
            y: visible.maxY - height,
            width: visible.width,
            height: height
        )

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
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false

        let view = ClotheslineRopeCanvasView(manager: manager, frame: CGRect(origin: .zero, size: rect.size))
        newPanel.contentView = view
        self.panel = newPanel
        newPanel.orderFrontRegardless()
        return newPanel
    }

    public func refresh() {
        panel?.contentView?.needsDisplay = true
        if !manager.isVisible || manager.items.isEmpty {
            panel?.orderOut(nil)
        } else {
            panel?.orderFrontRegardless()
        }
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}

@MainActor
private final class ClotheslineRopeCanvasView: NSView, NSDraggingSource {
    private weak var manager: ClotheslineManager?
    private var itemRects: [(id: UUID, rect: CGRect)] = []

    init(manager: ClotheslineManager, frame: NSRect) {
        self.manager = manager
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : .generic
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let manager, !manager.items.isEmpty else { return }

        // Draw curved clothesline rope along top
        let ropeStart = CGPoint(x: 0, y: bounds.height - 14)
        let ropeEnd = CGPoint(x: bounds.width, y: bounds.height - 14)
        let ropeCtrl = CGPoint(x: bounds.midX, y: bounds.height - 32)
        let ropePath = NSBezierPath()
        ropePath.move(to: ropeStart)
        ropePath.curve(to: ropeEnd, controlPoint1: ropeCtrl, controlPoint2: ropeCtrl)

        switch manager.ropeStyle {
        case .classic:
            NSColor(white: 0.78, alpha: 0.92).setStroke()
            ropePath.lineWidth = 2.0
            ropePath.stroke()
        case .candyCane:
            NSColor.white.setStroke()
            ropePath.lineWidth = 3.5
            ropePath.stroke()
            NSColor.systemRed.setStroke()
            ropePath.setLineDash([8, 8], count: 2, phase: 0)
            ropePath.stroke()
        case .christmasLights:
            NSColor(white: 0.35, alpha: 0.9).setStroke()
            ropePath.lineWidth = 2.0
            ropePath.stroke()
            let bulbColors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue]
            let count = max(8, Int(bounds.width / 48))
            for i in 1..<count {
                let t = CGFloat(i) / CGFloat(count)
                let pt = quadPoint(t: t, p0: ropeStart, c: ropeCtrl, p1: ropeEnd)
                bulbColors[i % bulbColors.count].setFill()
                NSBezierPath(ovalIn: CGRect(x: pt.x - 3.5, y: pt.y - 7, width: 7, height: 9)).fill()
            }
        case .snow:
            NSColor(srgbRed: 0.85, green: 0.93, blue: 1.0, alpha: 0.95).setStroke()
            ropePath.lineWidth = 3.0
            ropePath.stroke()
        }

        // Layout hanging clipped thumbnails
        let cardW: CGFloat = 138
        let cardH: CGFloat = 92
        let spacing: CGFloat = 26
        let count = manager.items.count
        let totalW = CGFloat(count) * cardW + CGFloat(max(0, count - 1)) * spacing
        var startX = max(24, (bounds.width - totalW) / 2)

        itemRects.removeAll()
        for item in manager.items {
            let t = min(0.95, max(0.05, (startX + cardW / 2) / max(1, bounds.width)))
            let ropePt = quadPoint(t: t, p0: ropeStart, c: ropeCtrl, p1: ropeEnd)
            let cardRect = CGRect(x: startX, y: ropePt.y - cardH - 12, width: cardW, height: cardH)
            itemRects.append((item.id, cardRect))

            // Thumbnail card with shadow
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 10
            shadow.shadowOffset = CGSize(width: 0, height: -3)
            shadow.set()

            let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 12, yRadius: 12)
            NSColor.white.setFill()
            cardPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            cardPath.addClip()
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.draw(item.image, in: cardRect)
            }
            NSGraphicsContext.restoreGraphicsState()

            // Metallic clothespin clipping top center of card to rope
            let pinRect = CGRect(x: ropePt.x - 4.5, y: cardRect.maxY - 12, width: 9, height: 26)
            let pinPath = NSBezierPath(roundedRect: pinRect, xRadius: 3, yRadius: 3)
            NSColor(white: 0.86, alpha: 1.0).setFill()
            pinPath.fill()
            NSColor(white: 0.55, alpha: 0.9).setStroke()
            pinPath.lineWidth = 1.0
            pinPath.stroke()

            startX += cardW + spacing
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        guard let hit = itemRects.first(where: { $0.rect.contains(loc) }),
              let fileURL = manager?.prepareDragFileURL(for: hit.id) else {
            return
        }
        let draggingItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        draggingItem.setDraggingFrame(hit.rect, contents: nil)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    private func quadPoint(t: CGFloat, p0: CGPoint, c: CGPoint, p1: CGPoint) -> CGPoint {
        let mt = 1 - t
        return CGPoint(
            x: mt * mt * p0.x + 2 * mt * t * c.x + t * t * p1.x,
            y: mt * mt * p0.y + 2 * mt * t * c.y + t * t * p1.y
        )
    }
}
