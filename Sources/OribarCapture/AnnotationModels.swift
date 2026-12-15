import CoreGraphics
import Foundation
import OribarCore

// MARK: - Tool & Style Enums

public enum AnnotationToolKind: String, Codable, Hashable, Sendable, CaseIterable {
    case select
    case rectangle
    case ellipse
    case line
    case arrow
    case pen
    case highlighter
    case mosaic
    case text
    case remark
    case stepNumber
    case spotlight
    case magnifier
    case watermark
    case eraser
    case eyedropper
}

public enum StrokeDashStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case solid
    case dashed
}

public enum ArrowStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case straight
    case curved
    case polyline
    case sCurve
    case lineArrow
}

public enum HighlighterStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case flatTranslucent
    case roundedMarker
    case underline
    case markerBarWithDots
}

public enum MosaicShape: String, Codable, Hashable, Sendable, CaseIterable {
    case rectangle
    case ellipse
}

public enum MosaicStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case pixelate
    case gaussianBlur
    case colorfulBlocks
    case colorfulDots
    case colorfulHearts
    case colorfulFlags
}

public enum BeautifierPreset: String, Codable, Hashable, Sendable, CaseIterable {
    case sequoiaSunset
    case oceanBlue
    case mintBreeze
    case lavenderMist
    case studioLight
    case studioDark

    public var gradientColors: [ColorRGBA] {
        switch self {
        case .sequoiaSunset:
            return [ColorRGBA(hex: "#F7797D"), ColorRGBA(hex: "#FBD786"), ColorRGBA(hex: "#C6FFDD")]
        case .oceanBlue:
            return [ColorRGBA(hex: "#1A2980"), ColorRGBA(hex: "#26D0CE")]
        case .mintBreeze:
            return [ColorRGBA(hex: "#2DA4A1"), ColorRGBA(hex: "#3B4E79")]
        case .lavenderMist:
            return [ColorRGBA(hex: "#667EEA"), ColorRGBA(hex: "#764BA2")]
        case .studioLight:
            return [ColorRGBA(hex: "#F5F7FA"), ColorRGBA(hex: "#E4E8EF")]
        case .studioDark:
            return [ColorRGBA(hex: "#232526"), ColorRGBA(hex: "#414345")]
        }
    }
}

public enum BeautifierBackground: Hashable, @unchecked Sendable {
    case solid(ColorRGBA)
    case linearGradient(colors: [ColorRGBA], angleDegrees: Double)
    case preset(BeautifierPreset)
    case wallpaper(CGImage)
}

public struct BeautifierEdgeInsets: Codable, Hashable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public static let zero = BeautifierEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

    public init(uniform: CGFloat) {
        self.top = uniform
        self.left = uniform
        self.bottom = uniform
        self.right = uniform
    }

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }
}

public struct BeautifierConfig: Hashable, @unchecked Sendable {
    public var isEnabled: Bool
    public var padding: BeautifierEdgeInsets
    public var innerCornerRadius: CGFloat
    public var outerCornerRadius: CGFloat
    public var innerBorderWidth: CGFloat
    public var innerBorderColor: ColorRGBA
    public var shadowRadius: CGFloat
    public var shadowOpacity: Double
    public var shadowOffset: CGSize
    public var background: BeautifierBackground
    public var addOnePixelCaptureBorder: Bool

    public static let `default` = BeautifierConfig()

    public init(
        isEnabled: Bool = false,
        padding: BeautifierEdgeInsets = BeautifierEdgeInsets(uniform: 48),
        innerCornerRadius: CGFloat = 12,
        outerCornerRadius: CGFloat = 16,
        innerBorderWidth: CGFloat = 0,
        innerBorderColor: ColorRGBA = ColorRGBA(hex: "#FFFFFF", alpha: 0.45),
        shadowRadius: CGFloat = 24,
        shadowOpacity: Double = 0.28,
        shadowOffset: CGSize = CGSize(width: 0, height: 10),
        background: BeautifierBackground = .preset(.oceanBlue),
        addOnePixelCaptureBorder: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.padding = padding
        self.innerCornerRadius = max(0, innerCornerRadius)
        self.outerCornerRadius = max(0, outerCornerRadius)
        self.innerBorderWidth = max(0, innerBorderWidth)
        self.innerBorderColor = innerBorderColor
        self.shadowRadius = max(0, shadowRadius)
        self.shadowOpacity = min(1, max(0, shadowOpacity))
        self.shadowOffset = shadowOffset
        self.background = background
        self.addOnePixelCaptureBorder = addOnePixelCaptureBorder
    }
}

public struct WatermarkConfig: Codable, Hashable, Sendable {
    public var text: String
    public var isHidden: Bool
    public var opacity: Double
    public var fontSize: CGFloat
    public var angleDegrees: Double
    public var spacing: CGFloat
    public var color: ColorRGBA

    public static let `default` = WatermarkConfig()

    public init(
        text: String = "",
        isHidden: Bool = false,
        opacity: Double = 0.18,
        fontSize: CGFloat = 18,
        angleDegrees: Double = -28,
        spacing: CGFloat = 140,
        color: ColorRGBA = ColorRGBA(hex: "#1D1D1F")
    ) {
        self.text = text
        self.isHidden = isHidden
        self.opacity = min(1, max(0, opacity))
        self.fontSize = max(8, fontSize)
        self.angleDegrees = angleDegrees
        self.spacing = max(40, spacing)
        self.color = color
    }
}

/// Customizable toolbar button entry for the capture settings.
public struct AnnotationToolbarItemConfig: Identifiable, Codable, Hashable, Sendable {
    public var id: String { tool.rawValue }
    public var tool: AnnotationToolKind
    public var groupIndex: Int
    public var shortcutKey: String?
    public var isInToolbar: Bool

    public init(
        tool: AnnotationToolKind,
        groupIndex: Int,
        shortcutKey: String? = nil,
        isInToolbar: Bool = true
    ) {
        self.tool = tool
        self.groupIndex = groupIndex
        self.shortcutKey = shortcutKey
        self.isInToolbar = isInToolbar
    }

    public static let defaultLayout: [AnnotationToolbarItemConfig] = [
        AnnotationToolbarItemConfig(tool: .rectangle, groupIndex: 0, shortcutKey: "R"),
        AnnotationToolbarItemConfig(tool: .ellipse, groupIndex: 0, shortcutKey: "O"),
        AnnotationToolbarItemConfig(tool: .line, groupIndex: 0, shortcutKey: "L"),
        AnnotationToolbarItemConfig(tool: .arrow, groupIndex: 0, shortcutKey: "A"),
        AnnotationToolbarItemConfig(tool: .pen, groupIndex: 0, shortcutKey: "P"),
        AnnotationToolbarItemConfig(tool: .highlighter, groupIndex: 1, shortcutKey: "H"),
        AnnotationToolbarItemConfig(tool: .mosaic, groupIndex: 1, shortcutKey: "M"),
        AnnotationToolbarItemConfig(tool: .text, groupIndex: 1, shortcutKey: "T"),
        AnnotationToolbarItemConfig(tool: .remark, groupIndex: 1, shortcutKey: "K"),
        AnnotationToolbarItemConfig(tool: .stepNumber, groupIndex: 1, shortcutKey: "N"),
        AnnotationToolbarItemConfig(tool: .spotlight, groupIndex: 2, shortcutKey: "S", isInToolbar: false),
        AnnotationToolbarItemConfig(tool: .magnifier, groupIndex: 2, shortcutKey: "Z", isInToolbar: false),
        AnnotationToolbarItemConfig(tool: .eraser, groupIndex: 2, shortcutKey: "E")
    ]
}

// MARK: - Annotation Element Model

public struct AnnotationElement: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var kind: AnnotationToolKind

    // Geometry in top-left image coordinates
    public var rect: CGRect
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    public var controlPoints: [CGPoint]
    public var points: [CGPoint]
    public var rotationRadians: CGFloat

    // Appearance
    public var strokeColor: ColorRGBA
    public var fillColor: ColorRGBA?
    public var lineWidth: CGFloat
    public var opacity: Double
    public var dashStyle: StrokeDashStyle
    public var cornerRadius: CGFloat

    // Tool-specific attributes
    public var arrowStyle: ArrowStyle
    public var highlighterStyle: HighlighterStyle
    public var mosaicShape: MosaicShape
    public var mosaicStyle: MosaicStyle
    public var mosaicBlockSize: CGFloat
    public var mosaicPalette: [ColorRGBA]?
    public var blurRadius: CGFloat
    public var text: String
    public var remarkTextColor: ColorRGBA
    public var fontName: String
    public var fontSize: CGFloat
    public var stepNumber: Int
    public var zoomFactor: CGFloat
    public var spotlightScrimOpacity: Double

    public init(
        id: UUID = UUID(),
        kind: AnnotationToolKind,
        rect: CGRect = .zero,
        startPoint: CGPoint = .zero,
        endPoint: CGPoint = .zero,
        controlPoints: [CGPoint] = [],
        points: [CGPoint] = [],
        rotationRadians: CGFloat = 0,
        strokeColor: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        fillColor: ColorRGBA? = nil,
        lineWidth: CGFloat = 3.0,
        opacity: Double = 1.0,
        dashStyle: StrokeDashStyle = .solid,
        cornerRadius: CGFloat = 4.0,
        arrowStyle: ArrowStyle = .straight,
        highlighterStyle: HighlighterStyle = .roundedMarker,
        mosaicShape: MosaicShape = .rectangle,
        mosaicStyle: MosaicStyle = .pixelate,
        mosaicBlockSize: CGFloat = 14.0,
        mosaicPalette: [ColorRGBA]? = nil,
        blurRadius: CGFloat = 12.0,
        text: String = "",
        remarkTextColor: ColorRGBA = ColorRGBA(hex: "#1D1D1F"),
        fontName: String = "HelveticaNeue-Medium",
        fontSize: CGFloat = 16.0,
        stepNumber: Int = 1,
        zoomFactor: CGFloat = 2.0,
        spotlightScrimOpacity: Double = 0.55
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.controlPoints = controlPoints
        self.points = points
        self.rotationRadians = rotationRadians
        self.strokeColor = strokeColor
        self.fillColor = fillColor
        self.lineWidth = max(0.5, lineWidth)
        self.opacity = min(1.0, max(0.0, opacity))
        self.dashStyle = dashStyle
        self.cornerRadius = max(0, cornerRadius)
        self.arrowStyle = arrowStyle
        self.highlighterStyle = highlighterStyle
        self.mosaicShape = mosaicShape
        self.mosaicStyle = mosaicStyle
        self.mosaicBlockSize = max(2.0, mosaicBlockSize)
        self.mosaicPalette = mosaicPalette
        self.blurRadius = max(1.0, blurRadius)
        self.text = text
        self.remarkTextColor = remarkTextColor
        self.fontName = fontName
        self.fontSize = max(8.0, fontSize)
        self.stepNumber = stepNumber
        self.zoomFactor = max(1.1, zoomFactor)
        self.spotlightScrimOpacity = min(0.95, max(0.05, spotlightScrimOpacity))
    }

    // MARK: Convenience Builders

    public static func rectangle(
        rect: CGRect,
        strokeColor: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        fillColor: ColorRGBA? = nil,
        lineWidth: CGFloat = 3,
        dashStyle: StrokeDashStyle = .solid,
        cornerRadius: CGFloat = 4
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .rectangle,
            rect: rect.standardized,
            strokeColor: strokeColor,
            fillColor: fillColor,
            lineWidth: lineWidth,
            dashStyle: dashStyle,
            cornerRadius: cornerRadius
        )
    }

    public static func ellipse(
        rect: CGRect,
        strokeColor: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        fillColor: ColorRGBA? = nil,
        lineWidth: CGFloat = 3,
        dashStyle: StrokeDashStyle = .solid
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .ellipse,
            rect: rect.standardized,
            strokeColor: strokeColor,
            fillColor: fillColor,
            lineWidth: lineWidth,
            dashStyle: dashStyle
        )
    }

    public static func line(
        from start: CGPoint,
        to end: CGPoint,
        color: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        lineWidth: CGFloat = 3,
        dashStyle: StrokeDashStyle = .solid
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .line,
            rect: CGRect.enclosing(points: [start, end]),
            startPoint: start,
            endPoint: end,
            strokeColor: color,
            lineWidth: lineWidth,
            dashStyle: dashStyle
        )
    }

    public static func arrow(
        from start: CGPoint,
        to end: CGPoint,
        style: ArrowStyle = .straight,
        controlPoints: [CGPoint] = [],
        color: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        lineWidth: CGFloat = 3.5
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .arrow,
            rect: CGRect.enclosing(points: [start, end] + controlPoints),
            startPoint: start,
            endPoint: end,
            controlPoints: controlPoints,
            strokeColor: color,
            lineWidth: lineWidth,
            arrowStyle: style
        )
    }

    public static func pen(
        points: [CGPoint],
        color: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        lineWidth: CGFloat = 3.0,
        opacity: Double = 1.0
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .pen,
            rect: CGRect.enclosing(points: points),
            points: points,
            strokeColor: color,
            lineWidth: lineWidth,
            opacity: opacity
        )
    }

    public static func highlighter(
        rect: CGRect,
        style: HighlighterStyle = .markerBarWithDots,
        color: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        lineWidth: CGFloat = 4,
        opacity: Double = 0.36,
        points: [CGPoint] = []
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .highlighter,
            rect: rect.standardized,
            points: points,
            strokeColor: color,
            lineWidth: lineWidth,
            opacity: opacity,
            highlighterStyle: style
        )
    }

    public static func mosaic(
        rect: CGRect,
        shape: MosaicShape = .rectangle,
        style: MosaicStyle = .pixelate,
        blockSize: CGFloat = 14,
        blurRadius: CGFloat = 14,
        palette: [ColorRGBA]? = nil
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .mosaic,
            rect: rect.standardized,
            mosaicShape: shape,
            mosaicStyle: style,
            mosaicBlockSize: blockSize,
            mosaicPalette: palette,
            blurRadius: blurRadius
        )
    }

    public static func textLabel(
        rect: CGRect,
        text: String,
        color: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        backgroundColor: ColorRGBA? = nil,
        fontSize: CGFloat = 18
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .text,
            rect: rect.standardized,
            strokeColor: color,
            fillColor: backgroundColor,
            text: text,
            fontSize: fontSize
        )
    }

    public static func stepBadge(
        center: CGPoint,
        number: Int,
        radius: CGFloat = 14,
        fillColor: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        textColor: ColorRGBA = ColorRGBA(hex: "#FFFFFF")
    ) -> AnnotationElement {
        let rect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        return AnnotationElement(
            kind: .stepNumber,
            rect: rect,
            startPoint: center,
            strokeColor: textColor,
            fillColor: fillColor,
            fontSize: max(11, radius * 0.95),
            stepNumber: number
        )
    }

    public static func remark(
        anchor: CGPoint,
        bubbleRect: CGRect,
        text: String,
        dotColor: ColorRGBA = ColorRGBA(hex: "#0088FE"),
        bubbleColor: ColorRGBA = ColorRGBA(hex: "#FFF7D6"),
        textColor: ColorRGBA = ColorRGBA(hex: "#1D1D1F"),
        fontSize: CGFloat = 14
    ) -> AnnotationElement {
        return AnnotationElement(
            kind: .remark,
            rect: bubbleRect.standardized,
            startPoint: anchor,
            strokeColor: dotColor,
            fillColor: bubbleColor,
            text: text,
            remarkTextColor: textColor,
            fontSize: fontSize
        )
    }

    public static func spotlight(
        focusRect: CGRect,
        scrimOpacity: Double = 0.55,
        cornerRadius: CGFloat = 8
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .spotlight,
            rect: focusRect.standardized,
            cornerRadius: cornerRadius,
            spotlightScrimOpacity: scrimOpacity
        )
    }

    public static func magnifier(
        sourcePoint: CGPoint,
        displayRect: CGRect,
        zoomFactor: CGFloat = 2.0,
        borderColor: ColorRGBA = ColorRGBA(hex: "#FFFFFF"),
        lineWidth: CGFloat = 3
    ) -> AnnotationElement {
        AnnotationElement(
            kind: .magnifier,
            rect: displayRect.standardized,
            startPoint: sourcePoint,
            strokeColor: borderColor,
            lineWidth: lineWidth,
            zoomFactor: zoomFactor
        )
    }

    public var effectiveBoundingRect: CGRect {
        switch kind {
        case .pen, .eraser:
            let box = CGRect.enclosing(points: points)
            return box.isEmpty ? rect : box.insetBy(dx: -lineWidth, dy: -lineWidth)
        case .line:
            return CGRect.enclosing(points: [startPoint, endPoint]).insetBy(dx: -max(4, lineWidth), dy: -max(4, lineWidth))
        case .arrow:
            return CGRect.enclosing(points: [startPoint, endPoint] + controlPoints).insetBy(dx: -max(8, lineWidth * 2), dy: -max(8, lineWidth * 2))
        case .remark:
            let anchorBox = CGRect(x: startPoint.x - 6, y: startPoint.y - 6, width: 12, height: 12)
            return rect.union(anchorBox)
        default:
            return rect
        }
    }

    public mutating func translate(by delta: CGSize) {
        rect = rect.offsetBy(dx: delta.width, dy: delta.height)
        startPoint = CGPoint(x: startPoint.x + delta.width, y: startPoint.y + delta.height)
        endPoint = CGPoint(x: endPoint.x + delta.width, y: endPoint.y + delta.height)
        controlPoints = controlPoints.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        points = points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
    }
}

// MARK: - AnnotationDocument (Undo/Redo State Machine)

public final class AnnotationDocument: ObservableObject, @unchecked Sendable {
    private struct SnapshotState {
        let elements: [AnnotationElement]
        let beautifier: BeautifierConfig
        let watermark: WatermarkConfig
        let stepStartNumber: Int
        let nextStepNumber: Int
    }

    public let baseImage: CGImage
    public var canvasSize: CGSize {
        CGSize(width: baseImage.width, height: baseImage.height)
    }

    @Published public private(set) var elements: [AnnotationElement] = []
    @Published public var selectedElementID: UUID?
    @Published public var beautifier: BeautifierConfig
    @Published public var watermark: WatermarkConfig
    @Published public var stepStartNumber: Int
    @Published public private(set) var nextStepNumber: Int

    private var undoStack: [SnapshotState] = []
    private var redoStack: [SnapshotState] = []

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var hasRemarkElements: Bool { elements.contains { $0.kind == .remark } }

    public init(
        baseImage: CGImage,
        beautifier: BeautifierConfig = .default,
        watermark: WatermarkConfig = .default,
        stepStartNumber: Int = 1
    ) {
        self.baseImage = baseImage
        self.beautifier = beautifier
        self.watermark = watermark
        self.stepStartNumber = stepStartNumber
        self.nextStepNumber = stepStartNumber
    }

    // MARK: Mutations with Undo/Redo

    @discardableResult
    public func add(_ element: AnnotationElement) -> UUID {
        pushUndoSnapshot()
        var inserted = element
        if inserted.kind == .stepNumber {
            if element.stepNumber <= 0 {
                inserted.stepNumber = nextStepNumber
            }
            nextStepNumber = max(nextStepNumber + 1, inserted.stepNumber + 1)
        }
        elements.append(inserted)
        selectedElementID = inserted.id
        return inserted.id
    }

    @discardableResult
    public func addStepBadge(
        at center: CGPoint,
        radius: CGFloat = 14,
        fillColor: ColorRGBA = ColorRGBA(hex: "#FF3B30"),
        textColor: ColorRGBA = ColorRGBA(hex: "#FFFFFF")
    ) -> UUID {
        let badge = AnnotationElement.stepBadge(
            center: center,
            number: nextStepNumber,
            radius: radius,
            fillColor: fillColor,
            textColor: textColor
        )
        return add(badge)
    }

    public func update(_ element: AnnotationElement) {
        guard let idx = elements.firstIndex(where: { $0.id == element.id }) else { return }
        pushUndoSnapshot()
        elements[idx] = element
    }

    public func remove(id: UUID) {
        guard let idx = elements.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        elements.remove(at: idx)
        if selectedElementID == id {
            selectedElementID = nil
        }
    }

    public func move(id: UUID, by delta: CGSize) {
        guard let idx = elements.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        elements[idx].translate(by: delta)
    }

    public func nudgeSelected(dx: CGFloat, dy: CGFloat) {
        guard let id = selectedElementID else { return }
        move(id: id, by: CGSize(width: dx, height: dy))
    }

    public func rotate(id: UUID, toRadians radians: CGFloat, snap45Degrees: Bool = false) {
        guard let idx = elements.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        if snap45Degrees {
            let step = CGFloat.pi / 4.0
            elements[idx].rotationRadians = (radians / step).rounded() * step
        } else {
            elements[idx].rotationRadians = radians
        }
    }

    @discardableResult
    public func duplicateSelected(offset: CGSize = CGSize(width: 16, height: 16)) -> UUID? {
        guard let id = selectedElementID,
              let original = elements.first(where: { $0.id == id }) else {
            return nil
        }
        var copy = AnnotationElement(
            kind: original.kind,
            rect: original.rect,
            startPoint: original.startPoint,
            endPoint: original.endPoint,
            controlPoints: original.controlPoints,
            points: original.points,
            rotationRadians: original.rotationRadians,
            strokeColor: original.strokeColor,
            fillColor: original.fillColor,
            lineWidth: original.lineWidth,
            opacity: original.opacity,
            dashStyle: original.dashStyle,
            cornerRadius: original.cornerRadius,
            arrowStyle: original.arrowStyle,
            highlighterStyle: original.highlighterStyle,
            mosaicShape: original.mosaicShape,
            mosaicStyle: original.mosaicStyle,
            mosaicBlockSize: original.mosaicBlockSize,
            mosaicPalette: original.mosaicPalette,
            blurRadius: original.blurRadius,
            text: original.text,
            remarkTextColor: original.remarkTextColor,
            fontName: original.fontName,
            fontSize: original.fontSize,
            stepNumber: original.kind == .stepNumber ? nextStepNumber : original.stepNumber,
            zoomFactor: original.zoomFactor,
            spotlightScrimOpacity: original.spotlightScrimOpacity
        )
        copy.translate(by: offset)
        return add(copy)
    }

    @discardableResult
    public func eraseElements(intersecting path: [CGPoint], radius: CGFloat = 10) -> Int {
        guard !path.isEmpty else { return 0 }
        let matchedIDs = elements.filter { el in
            let box = el.effectiveBoundingRect.insetBy(dx: -radius, dy: -radius)
            return path.contains { box.contains($0) }
        }.map(\.id)

        guard !matchedIDs.isEmpty else { return 0 }
        pushUndoSnapshot()
        let removeSet = Set(matchedIDs)
        elements.removeAll { removeSet.contains($0.id) }
        if let sel = selectedElementID, removeSet.contains(sel) {
            selectedElementID = nil
        }
        return matchedIDs.count
    }

    public func updateBeautifier(_ transform: (inout BeautifierConfig) -> Void) {
        pushUndoSnapshot()
        transform(&beautifier)
    }

    public func updateWatermark(_ transform: (inout WatermarkConfig) -> Void) {
        pushUndoSnapshot()
        transform(&watermark)
    }

    public func clearAll() {
        guard !elements.isEmpty else { return }
        pushUndoSnapshot()
        elements.removeAll()
        selectedElementID = nil
        nextStepNumber = stepStartNumber
    }

    @discardableResult
    public func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(currentSnapshot())
        restore(previous)
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(currentSnapshot())
        restore(next)
        return true
    }

    // MARK: Hit-Testing & OCR Line Snapping

    public func hitTest(point: CGPoint, tolerance: CGFloat = 8) -> AnnotationElement? {
        for element in elements.reversed() {
            if element.effectiveBoundingRect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                return element
            }
        }
        return nil
    }

    /// Snaps a horizontal highlighter band height to the underlying OCR text block (Oribar).
    public func snappedHighlighterRect(
        horizontalSpan: ClosedRange<CGFloat>,
        aroundY y: CGFloat,
        textBlocks: [OCRTextBlock],
        verticalPadding: CGFloat = 2
    ) -> CGRect {
        let minX = horizontalSpan.lowerBound
        let width = max(8, horizontalSpan.upperBound - minX)

        if let matchingBlock = textBlocks.first(where: {
            y >= $0.pixelBoundingBox.minY - 6 &&
            y <= $0.pixelBoundingBox.maxY + 6 &&
            $0.pixelBoundingBox.maxX >= minX &&
            $0.pixelBoundingBox.minX <= horizontalSpan.upperBound
        }) {
            return CGRect(
                x: minX,
                y: matchingBlock.pixelBoundingBox.minY - verticalPadding,
                width: width,
                height: max(10, matchingBlock.pixelBoundingBox.height + verticalPadding * 2)
            )
        }
        return CGRect(x: minX, y: y - 10, width: width, height: 20)
    }

    private func currentSnapshot() -> SnapshotState {
        SnapshotState(
            elements: elements,
            beautifier: beautifier,
            watermark: watermark,
            stepStartNumber: stepStartNumber,
            nextStepNumber: nextStepNumber
        )
    }

    private func pushUndoSnapshot() {
        undoStack.append(currentSnapshot())
        redoStack.removeAll()
    }

    private func restore(_ snapshot: SnapshotState) {
        elements = snapshot.elements
        beautifier = snapshot.beautifier
        watermark = snapshot.watermark
        stepStartNumber = snapshot.stepStartNumber
        nextStepNumber = snapshot.nextStepNumber
        if let sel = selectedElementID, !elements.contains(where: { $0.id == sel }) {
            selectedElementID = nil
        }
    }
}

private extension CGRect {
    static func enclosing(points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for pt in points.dropFirst() {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }
}
