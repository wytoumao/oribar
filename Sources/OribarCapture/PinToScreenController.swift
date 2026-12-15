import AppKit
import CoreGraphics
import Foundation
import OribarCore

// MARK: - Pin Models

public enum PinnedContent: @unchecked Sendable {
    case image(image: CGImage, pngData: Data)
    case text(String)
}

public enum PinSnapAxis: String, Codable, Hashable, Sendable {
    case vertical
    case horizontal
}

public struct PinSnapGuide: Hashable, Sendable {
    public let axis: PinSnapAxis
    public let position: CGFloat

    public init(axis: PinSnapAxis, position: CGFloat) {
        self.axis = axis
        self.position = position
    }
}

public struct PinnedItem: Identifiable, @unchecked Sendable {
    public let id: UUID
    public var content: PinnedContent
    public var baseSize: CGSize
    public var frame: CGRect
    public var zoomScale: CGFloat
    public var opacity: Double
    public var isThumbnailMode: Bool
    public var preThumbnailFrame: CGRect?
    public var rotationQuarterTurns: Int
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var showBorder: Bool
    public var showShadow: Bool
    public var isHidden: Bool
    public var ocrResult: OCRAnalysisResult?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        content: PinnedContent,
        baseSize: CGSize,
        frame: CGRect,
        zoomScale: CGFloat = 1.0,
        opacity: Double = 1.0,
        isThumbnailMode: Bool = false,
        preThumbnailFrame: CGRect? = nil,
        rotationQuarterTurns: Int = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        showBorder: Bool = true,
        showShadow: Bool = true,
        isHidden: Bool = false,
        ocrResult: OCRAnalysisResult? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.baseSize = baseSize
        self.frame = frame
        self.zoomScale = zoomScale
        self.opacity = opacity
        self.isThumbnailMode = isThumbnailMode
        self.preThumbnailFrame = preThumbnailFrame
        self.rotationQuarterTurns = rotationQuarterTurns % 4
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.showBorder = showBorder
        self.showShadow = showShadow
        self.isHidden = isHidden
        self.ocrResult = ocrResult
        self.createdAt = createdAt
    }
}

// MARK: - PinManager

@MainActor
public final class PinManager: ObservableObject {
    @Published public private(set) var items: [PinnedItem] = []
    @Published public private(set) var activeSnapGuides: [PinSnapGuide] = []
    @Published public private(set) var allPinsHidden: Bool = false

    public let ocrService: VisionOCRService
    public var thumbnailSize: CGSize = CGSize(width: 96, height: 96)

    public init(ocrService: VisionOCRService = VisionOCRService()) {
        self.ocrService = ocrService
    }

    @discardableResult
    public func pinImage(
        _ image: CGImage,
        at origin: CGPoint = CGPoint(x: 120, y: 120),
        scaleFactor: CGFloat = 2.0
    ) -> PinnedItem {
        let logicalSize = CGSize(
            width: max(40, CGFloat(image.width) / max(1, scaleFactor)),
            height: max(40, CGFloat(image.height) / max(1, scaleFactor))
        )
        let pngData = (try? ScreenshotExporter.encode(image, format: .png).data) ?? Data()
        let item = PinnedItem(
            content: .image(image: image, pngData: pngData),
            baseSize: logicalSize,
            frame: CGRect(origin: origin, size: logicalSize)
        )
        items.append(item)
        return item
    }

    @discardableResult
    public func pinText(
        _ text: String,
        at origin: CGPoint = CGPoint(x: 160, y: 160),
        maxWidth: CGFloat = 340
    ) -> PinnedItem {
        let measured = NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: 13.5)]
        ).boundingRect(
            with: CGSize(width: maxWidth - 24, height: 600),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let size = CGSize(
            width: max(140, min(maxWidth, ceil(measured.width) + 28)),
            height: max(56, min(480, ceil(measured.height) + 24))
        )
        let item = PinnedItem(
            content: .text(text),
            baseSize: size,
            frame: CGRect(origin: origin, size: size)
        )
        items.append(item)
        return item
    }

    public func item(for id: UUID) -> PinnedItem? {
        items.first { $0.id == id }
    }

    public func unpin(id: UUID) {
        items.removeAll { $0.id == id }
    }

    public func closeAll() {
        items.removeAll()
        activeSnapGuides.removeAll()
    }

    public func hideAll() {
        allPinsHidden = true
        for idx in items.indices {
            items[idx].isHidden = true
        }
    }

    public func showAll() {
        allPinsHidden = false
        for idx in items.indices {
            items[idx].isHidden = false
        }
    }

    public func toggleHideAll() {
        if allPinsHidden {
            showAll()
        } else {
            hideAll()
        }
    }

    public func setZoom(id: UUID, scale: CGFloat) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(8.0, max(0.15, scale))
        let oldFrame = items[idx].frame
        let center = CGPoint(x: oldFrame.midX, y: oldFrame.midY)
        items[idx].zoomScale = clamped
        items[idx].isThumbnailMode = false

        let rotated = items[idx].rotationQuarterTurns % 2 == 1
        let baseW = rotated ? items[idx].baseSize.height : items[idx].baseSize.width
        let baseH = rotated ? items[idx].baseSize.width : items[idx].baseSize.height
        let newW = max(32, baseW * clamped)
        let newH = max(32, baseH * clamped)
        items[idx].frame = CGRect(x: center.x - newW / 2, y: center.y - newH / 2, width: newW, height: newH)
    }

    public func zoomBy(id: UUID, delta: CGFloat) {
        guard let current = item(for: id) else { return }
        setZoom(id: id, scale: current.zoomScale + delta)
    }

    public func setOpacity(id: UUID, alpha: Double) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].opacity = min(1.0, max(0.15, alpha))
    }

    public func adjustOpacity(id: UUID, delta: Double) {
        guard let current = item(for: id) else { return }
        setOpacity(id: id, alpha: current.opacity + delta)
    }

    public func toggleThumbnailMode(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].isThumbnailMode {
            let restored = items[idx].preThumbnailFrame ?? CGRect(
                origin: items[idx].frame.origin,
                size: CGSize(
                    width: items[idx].baseSize.width * items[idx].zoomScale,
                    height: items[idx].baseSize.height * items[idx].zoomScale
                )
            )
            items[idx].frame = restored
            items[idx].preThumbnailFrame = nil
            items[idx].isThumbnailMode = false
        } else {
            let current = items[idx].frame
            items[idx].preThumbnailFrame = current
            items[idx].frame = CGRect(
                x: current.minX,
                y: current.minY,
                width: thumbnailSize.width,
                height: thumbnailSize.height
            )
            items[idx].isThumbnailMode = true
        }
    }

    public func rotateClockwise(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].rotationQuarterTurns = (items[idx].rotationQuarterTurns + 1) % 4
        let current = items[idx].frame
        let center = CGPoint(x: current.midX, y: current.midY)
        items[idx].frame = CGRect(
            x: center.x - current.height / 2,
            y: center.y - current.width / 2,
            width: current.height,
            height: current.width
        )
    }

    public func flip(id: UUID, horizontal: Bool = false, vertical: Bool = false) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if horizontal { items[idx].flipHorizontal.toggle() }
        if vertical { items[idx].flipVertical.toggle() }
    }

    public func setBorder(id: UUID, enabled: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].showBorder = enabled
    }

    public func setShadow(id: UUID, enabled: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].showShadow = enabled
    }

    public func move(id: UUID, toOrigin origin: CGPoint, screenBounds: CGRect? = nil, snapThreshold: CGFloat = 8) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let proposed = CGRect(origin: origin, size: items[idx].frame.size)
        let (snapped, guides) = snapProposedFrame(
            proposed,
            for: id,
            screenBounds: screenBounds,
            threshold: snapThreshold
        )
        items[idx].frame = snapped
        activeSnapGuides = guides
    }

    /// Computes edge-snapped frame aligning against other visible pins and optional screen bounds.
    public func snapProposedFrame(
        _ proposed: CGRect,
        for movingID: UUID,
        screenBounds: CGRect? = nil,
        threshold: CGFloat = 8
    ) -> (frame: CGRect, guides: [PinSnapGuide]) {
        var result = proposed
        var guides: [PinSnapGuide] = []

        var targetXs: [CGFloat] = []
        var targetYs: [CGFloat] = []

        for other in items where other.id != movingID && !other.isHidden {
            targetXs.append(contentsOf: [other.frame.minX, other.frame.maxX])
            targetYs.append(contentsOf: [other.frame.minY, other.frame.maxY])
        }
        if let screenBounds {
            targetXs.append(contentsOf: [screenBounds.minX, screenBounds.maxX])
            targetYs.append(contentsOf: [screenBounds.minY, screenBounds.maxY])
        }

        // X-axis snap (minX or maxX)
        var bestDX: CGFloat?
        var bestGuideX: CGFloat?
        for targetX in targetXs {
            let dMin = targetX - proposed.minX
            if abs(dMin) <= threshold, bestDX == nil || abs(dMin) < abs(bestDX!) {
                bestDX = dMin
                bestGuideX = targetX
            }
            let dMax = targetX - proposed.maxX
            if abs(dMax) <= threshold, bestDX == nil || abs(dMax) < abs(bestDX!) {
                bestDX = dMax
                bestGuideX = targetX
            }
        }
        if let dx = bestDX, let gx = bestGuideX {
            result.origin.x += dx
            guides.append(PinSnapGuide(axis: .vertical, position: gx))
        }

        // Y-axis snap (minY or maxY)
        var bestDY: CGFloat?
        var bestGuideY: CGFloat?
        for targetY in targetYs {
            let dMin = targetY - proposed.minY
            if abs(dMin) <= threshold, bestDY == nil || abs(dMin) < abs(bestDY!) {
                bestDY = dMin
                bestGuideY = targetY
            }
            let dMax = targetY - proposed.maxY
            if abs(dMax) <= threshold, bestDY == nil || abs(dMax) < abs(bestDY!) {
                bestDY = dMax
                bestGuideY = targetY
            }
        }
        if let dy = bestDY, let gy = bestGuideY {
            result.origin.y += dy
            guides.append(PinSnapGuide(axis: .horizontal, position: gy))
        }

        return (result, guides)
    }

    @discardableResult
    public func recognizeOCR(for id: UUID) async throws -> OCRAnalysisResult? {
        guard let item = item(for: id) else { return nil }
        switch item.content {
        case .image(let image, _):
            let analysis = try await ocrService.analyze(image: image)
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].ocrResult = analysis
            }
            return analysis
        case .text(let text):
            let block = OCRTextBlock(
                text: text,
                confidence: 1.0,
                normalizedBoundingBox: CGRect(x: 0, y: 0, width: 1, height: 1),
                pixelBoundingBox: CGRect(origin: .zero, size: item.baseSize)
            )
            let analysis = OCRAnalysisResult(
                textBlocks: [block],
                fullText: text,
                barcodes: [],
                imageSize: item.baseSize
            )
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].ocrResult = analysis
            }
            return analysis
        }
    }

    public func copyToPasteboard(id: UUID, pasteboard: NSPasteboard = .general) -> Bool {
        guard let item = item(for: id) else { return false }
        pasteboard.clearContents()
        switch item.content {
        case .image(let cgImage, let pngData):
            if !pngData.isEmpty {
                pasteboard.setData(pngData, forType: .png)
                return true
            }
            let nsImage = NSImage(cgImage: cgImage, size: item.baseSize)
            return pasteboard.writeObjects([nsImage])
        case .text(let str):
            return pasteboard.setString(str, forType: .string)
        }
    }
}

// MARK: - PinPanelController (Always-on-top Borderless NSPanel)

@MainActor
public final class PinPanelController {
    public let manager: PinManager
    private var panels: [UUID: NSPanel] = [:]

    public init(manager: PinManager? = nil) {
        self.manager = manager ?? PinManager()
    }

    @discardableResult
    public func presentPin(id: UUID) -> NSPanel? {
        guard let item = manager.item(for: id) else { return nil }
        if let existing = panels[id] {
            syncPanel(existing, with: item)
            existing.orderFrontRegardless()
            return existing
        }

        let panel = NSPanel(
            contentRect: item.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = item.showShadow
        panel.alphaValue = item.opacity

        let canvasView = PinPanelContentView(itemID: id, manager: manager, controller: self)
        panel.contentView = canvasView
        syncPanel(panel, with: item)
        panels[id] = panel
        panel.orderFrontRegardless()
        return panel
    }

    public func refreshPanel(id: UUID) {
        guard let panel = panels[id] else { return }
        guard let item = manager.item(for: id) else {
            closePanel(id: id)
            return
        }
        syncPanel(panel, with: item)
    }

    public func closePanel(id: UUID) {
        if let panel = panels.removeValue(forKey: id) {
            panel.orderOut(nil)
        }
        manager.unpin(id: id)
    }

    public func syncAllPanels() {
        let activeIDs = Set(manager.items.map(\.id))
        for existingID in Array(panels.keys) where !activeIDs.contains(existingID) {
            panels.removeValue(forKey: existingID)?.orderOut(nil)
        }
        for item in manager.items {
            if let panel = panels[item.id] {
                syncPanel(panel, with: item)
            }
        }
    }

    private func syncPanel(_ panel: NSPanel, with item: PinnedItem) {
        panel.setFrame(item.frame, display: true)
        panel.alphaValue = item.opacity
        panel.hasShadow = item.showShadow
        panel.contentView?.needsDisplay = true
        if item.isHidden {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }
}

@MainActor
private final class PinPanelContentView: NSView {
    private let itemID: UUID
    private weak var manager: PinManager?
    private weak var controller: PinPanelController?
    private var dragStartPoint: NSPoint?
    private var dragStartOrigin: CGPoint?

    init(itemID: UUID, manager: PinManager, controller: PinPanelController) {
        self.itemID = itemID
        self.manager = manager
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let item = manager?.item(for: itemID) else { return }
        let cornerRadius: CGFloat = item.isThumbnailMode ? 12 : 8
        let clipPath = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        clipPath.addClip()

        switch item.content {
        case .image(let cgImage, _):
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.translateBy(x: bounds.midX, y: bounds.midY)
                ctx.rotate(by: -CGFloat(item.rotationQuarterTurns) * (.pi / 2.0))
                ctx.scaleBy(x: item.flipHorizontal ? -1 : 1, y: item.flipVertical ? -1 : 1)
                let drawSize = (item.rotationQuarterTurns % 2 == 1)
                    ? CGSize(width: bounds.height, height: bounds.width)
                    : bounds.size
                ctx.draw(
                    cgImage,
                    in: CGRect(x: -drawSize.width / 2, y: -drawSize.height / 2, width: drawSize.width, height: drawSize.height)
                )
            }
            NSGraphicsContext.restoreGraphicsState()

        case .text(let text):
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13.5),
                .foregroundColor: NSColor.labelColor
            ]
            NSString(string: text).draw(in: bounds.insetBy(dx: 12, dy: 10), withAttributes: attrs)
        }

        if item.showBorder {
            NSColor.white.withAlphaComponent(0.65).setStroke()
            clipPath.lineWidth = 1.5
            clipPath.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            controller?.closePanel(id: itemID)
            return
        }
        dragStartPoint = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartPoint,
              let startOrigin = dragStartOrigin,
              let manager else {
            return
        }
        let currentMouse = NSEvent.mouseLocation
        let proposedOrigin = CGPoint(
            x: startOrigin.x + (currentMouse.x - startMouse.x),
            y: startOrigin.y + (currentMouse.y - startMouse.y)
        )
        manager.move(id: itemID, toOrigin: proposedOrigin, screenBounds: window?.screen?.visibleFrame)
        controller?.refreshPanel(id: itemID)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let manager else { return }
        if event.modifierFlags.contains(.command) {
            manager.adjustOpacity(id: itemID, delta: Double(event.scrollingDeltaY) * 0.015)
        } else {
            manager.zoomBy(id: itemID, delta: event.scrollingDeltaY * 0.015)
        }
        controller?.refreshPanel(id: itemID)
    }

    override func magnify(with event: NSEvent) {
        guard let manager else { return }
        manager.zoomBy(id: itemID, delta: event.magnification)
        controller?.refreshPanel(id: itemID)
    }

    override func keyDown(with event: NSEvent) {
        guard let manager else { return }
        if event.charactersIgnoringModifiers?.lowercased() == "s" {
            manager.toggleThumbnailMode(id: itemID)
            controller?.refreshPanel(id: itemID)
        } else if event.keyCode == 53 {
            controller?.closePanel(id: itemID)
        } else {
            super.keyDown(with: event)
        }
    }
}
