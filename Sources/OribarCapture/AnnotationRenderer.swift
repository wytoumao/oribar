import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import OribarCore

/// High-DPI CoreGraphics + CoreImage + CoreText renderer for `AnnotationDocument`,
/// supporting all Oribar annotation tools, Colorful Mosaic, Highlighter styles, and Beautifier framing.
public enum AnnotationRenderer {
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    private static let defaultColorfulPalette: [ColorRGBA] = [
        ColorRGBA(hex: "#FF6B6B"),
        ColorRGBA(hex: "#FFD93D"),
        ColorRGBA(hex: "#6BCB77"),
        ColorRGBA(hex: "#4D96FF"),
        ColorRGBA(hex: "#9B72CF"),
        ColorRGBA(hex: "#FF9F45")
    ]

    public static func render(
        document: AnnotationDocument,
        scale: CGFloat = 1.0
    ) -> CGImage? {
        let clampedScale = max(0.5, scale)
        guard let annotated = renderAnnotatedLayer(document: document, scale: clampedScale) else {
            return nil
        }

        if document.beautifier.isEnabled {
            return applyBeautifier(
                to: annotated,
                config: document.beautifier,
                disableInnerRounding: document.hasRemarkElements,
                scale: clampedScale
            )
        }
        return annotated
    }

    public static func renderPNG(
        document: AnnotationDocument,
        scale: CGFloat = 1.0
    ) -> Data? {
        guard let image = render(document: document, scale: scale) else { return nil }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    // MARK: - Annotated Canvas Pass

    private static func renderAnnotatedLayer(
        document: AnnotationDocument,
        scale: CGFloat
    ) -> CGImage? {
        let baseW = document.baseImage.width
        let baseH = document.baseImage.height
        let pixelW = max(1, Int((CGFloat(baseW) * scale).rounded()))
        let pixelH = max(1, Int((CGFloat(baseH) * scale).rounded()))

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Draw base image upright in CG bottom-left coordinates first
        ctx.draw(document.baseImage, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))

        // Switch into top-left coordinate system scaled to document logical dimensions
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scale, y: -scale)

        let logicalBounds = CGRect(x: 0, y: 0, width: CGFloat(baseW), height: CGFloat(baseH))

        for element in document.elements {
            switch element.kind {
            case .mosaic:
                if let snapshot = ctx.makeImage() {
                    drawMosaic(element, underlyingSnapshot: snapshot, scale: scale, into: ctx)
                }
            case .magnifier:
                if let snapshot = ctx.makeImage() {
                    drawMagnifier(element, underlyingSnapshot: snapshot, scale: scale, into: ctx)
                }
            case .spotlight:
                drawSpotlight(element, canvasBounds: logicalBounds, into: ctx)
            case .rectangle:
                drawRectangle(element, into: ctx)
            case .ellipse:
                drawEllipse(element, into: ctx)
            case .line:
                drawLine(element, into: ctx)
            case .arrow:
                drawArrow(element, into: ctx)
            case .pen:
                drawPen(element, into: ctx)
            case .highlighter:
                drawHighlighter(element, into: ctx)
            case .text:
                drawText(element, into: ctx)
            case .remark:
                drawRemark(element, into: ctx)
            case .stepNumber:
                drawStepNumber(element, into: ctx)
            case .eraser:
                // Restore underlying base image along eraser stroke
                drawEraserStroke(element, baseImage: document.baseImage, canvasBounds: logicalBounds, into: ctx)
            case .select, .watermark, .eyedropper:
                break
            }
        }

        if !document.watermark.isHidden, !document.watermark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawWatermark(document.watermark, canvasBounds: logicalBounds, into: ctx)
        }

        ctx.restoreGState()
        return ctx.makeImage()
    }

    // MARK: - Shapes, Lines, Arrows, Pen

    private static func applyRotationIfNeeded(_ element: AnnotationElement, around center: CGPoint, ctx: CGContext, body: () -> Void) {
        ctx.saveGState()
        ctx.setAlpha(element.opacity)
        if abs(element.rotationRadians) > 0.0001 {
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: element.rotationRadians)
            ctx.translateBy(x: -center.x, y: -center.y)
        }
        body()
        ctx.restoreGState()
    }

    private static func configureDashIfNeeded(_ style: StrokeDashStyle, lineWidth: CGFloat, ctx: CGContext) {
        if style == .dashed {
            let dash = max(6, lineWidth * 2.5)
            let gap = max(4, lineWidth * 1.6)
            ctx.setLineDash(phase: 0, lengths: [dash, gap])
        }
    }

    private static func drawRectangle(_ element: AnnotationElement, into ctx: CGContext) {
        let r = element.rect.standardized
        let center = CGPoint(x: r.midX, y: r.midY)
        applyRotationIfNeeded(element, around: center, ctx: ctx) {
            let path = CGPath(
                roundedRect: r,
                cornerWidth: min(element.cornerRadius, r.width / 2),
                cornerHeight: min(element.cornerRadius, r.height / 2),
                transform: nil
            )
            if let fill = element.fillColor {
                ctx.addPath(path)
                ctx.setFillColor(fill.nsColor.cgColor)
                ctx.fillPath()
            }
            ctx.addPath(path)
            ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
            ctx.setLineWidth(element.lineWidth)
            ctx.setLineJoin(.round)
            configureDashIfNeeded(element.dashStyle, lineWidth: element.lineWidth, ctx: ctx)
            ctx.strokePath()
        }
    }

    private static func drawEllipse(_ element: AnnotationElement, into ctx: CGContext) {
        let r = element.rect.standardized
        let center = CGPoint(x: r.midX, y: r.midY)
        applyRotationIfNeeded(element, around: center, ctx: ctx) {
            if let fill = element.fillColor {
                ctx.setFillColor(fill.nsColor.cgColor)
                ctx.fillEllipse(in: r)
            }
            ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
            ctx.setLineWidth(element.lineWidth)
            configureDashIfNeeded(element.dashStyle, lineWidth: element.lineWidth, ctx: ctx)
            ctx.strokeEllipse(in: r)
        }
    }

    private static func drawLine(_ element: AnnotationElement, into ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(element.opacity)
        ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
        ctx.setLineWidth(element.lineWidth)
        ctx.setLineCap(.round)
        configureDashIfNeeded(element.dashStyle, lineWidth: element.lineWidth, ctx: ctx)
        ctx.move(to: element.startPoint)
        ctx.addLine(to: element.endPoint)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawArrow(_ element: AnnotationElement, into ctx: CGContext) {
        let start = element.startPoint
        let end = element.endPoint
        let headLen = max(12, element.lineWidth * 4.2)
        let headWidth = headLen * 0.68

        ctx.saveGState()
        ctx.setAlpha(element.opacity)
        ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
        ctx.setFillColor(element.strokeColor.nsColor.cgColor)
        ctx.setLineWidth(element.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let tangentOrigin: CGPoint

        switch element.arrowStyle {
        case .straight, .lineArrow:
            tangentOrigin = start
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = hypot(dx, dy)
            let shaftEnd: CGPoint
            if element.arrowStyle == .straight && length > headLen {
                let ratio = (length - headLen * 0.72) / length
                shaftEnd = CGPoint(x: start.x + dx * ratio, y: start.y + dy * ratio)
            } else {
                shaftEnd = end
            }
            ctx.move(to: start)
            ctx.addLine(to: shaftEnd)
            ctx.strokePath()

        case .curved:
            let ctrl: CGPoint
            if let explicit = element.controlPoints.first {
                ctrl = explicit
            } else {
                let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                let dx = end.x - start.x
                let dy = end.y - start.y
                let len = max(1, hypot(dx, dy))
                ctrl = CGPoint(x: mid.x - dy * 0.22, y: mid.y + dx * 0.22 * (len > 0 ? 1 : 0))
            }
            tangentOrigin = ctrl
            ctx.move(to: start)
            ctx.addQuadCurve(to: end, control: ctrl)
            ctx.strokePath()

        case .polyline:
            let vertices = [start] + element.controlPoints + [end]
            tangentOrigin = vertices.count >= 2 ? vertices[vertices.count - 2] : start
            ctx.move(to: vertices[0])
            for pt in vertices.dropFirst() {
                ctx.addLine(to: pt)
            }
            ctx.strokePath()

        case .sCurve:
            let dx = end.x - start.x
            let dy = end.y - start.y
            let c1 = element.controlPoints.first ?? CGPoint(x: start.x + dx * 0.5, y: start.y)
            let c2 = element.controlPoints.dropFirst().first ?? CGPoint(x: start.x + dx * 0.5, y: end.y - dy * 0.05)
            tangentOrigin = c2
            ctx.move(to: start)
            ctx.addCurve(to: end, control1: c1, control2: c2)
            ctx.strokePath()
        }

        // Draw arrowhead
        let angle = atan2(end.y - tangentOrigin.y, end.x - tangentOrigin.x)
        let wingAngle: CGFloat = 0.46
        let p1 = CGPoint(
            x: end.x - headLen * cos(angle - wingAngle),
            y: end.y - headLen * sin(angle - wingAngle)
        )
        let p2 = CGPoint(
            x: end.x - headLen * cos(angle + wingAngle),
            y: end.y - headLen * sin(angle + wingAngle)
        )

        if element.arrowStyle == .lineArrow {
            ctx.move(to: p1)
            ctx.addLine(to: end)
            ctx.addLine(to: p2)
            ctx.strokePath()
        } else {
            let neck = CGPoint(
                x: end.x - (headLen * 0.72) * cos(angle),
                y: end.y - (headLen * 0.72) * sin(angle)
            )
            _ = headWidth
            ctx.move(to: end)
            ctx.addLine(to: p1)
            ctx.addLine(to: neck)
            ctx.addLine(to: p2)
            ctx.closePath()
            ctx.fillPath()
        }

        ctx.restoreGState()
    }

    private static func drawPen(_ element: AnnotationElement, into ctx: CGContext) {
        guard element.points.count >= 2 else { return }
        ctx.saveGState()
        ctx.setAlpha(element.opacity)
        ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
        ctx.setLineWidth(element.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        addSmoothedPath(element.points, into: ctx)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - Highlighter

    private static func drawHighlighter(_ element: AnnotationElement, into ctx: CGContext) {
        let r = element.rect.standardized
        let color = element.strokeColor.nsColor.cgColor

        ctx.saveGState()
        switch element.highlighterStyle {
        case .flatTranslucent:
            ctx.setAlpha(element.opacity)
            if element.points.count >= 2 {
                ctx.setStrokeColor(color)
                ctx.setLineWidth(max(10, element.lineWidth * 4))
                ctx.setLineCap(.butt)
                ctx.setLineJoin(.round)
                addSmoothedPath(element.points, into: ctx)
                ctx.strokePath()
            } else {
                ctx.setFillColor(color)
                ctx.fill(r)
            }

        case .roundedMarker:
            ctx.setAlpha(element.opacity)
            let radius = min(r.height / 2.0, max(4, element.cornerRadius))
            let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath()

        case .underline:
            ctx.setAlpha(min(1.0, max(0.75, element.opacity + 0.45)))
            let y = r.maxY - max(1.5, element.lineWidth / 2.0)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(max(2.5, element.lineWidth))
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: r.minX, y: y))
            ctx.addLine(to: CGPoint(x: r.maxX, y: y))
            ctx.strokePath()

        case .markerBarWithDots:
            // Oribar style: translucent bar + solid vertical left/right caps + endpoint dots
            ctx.saveGState()
            ctx.setAlpha(element.opacity)
            ctx.setFillColor(color)
            ctx.fill(r)
            ctx.restoreGState()

            let capLineWidth = max(2.0, element.lineWidth * 0.65)
            let dotRadius = max(3.5, capLineWidth * 1.45)

            ctx.setStrokeColor(color)
            ctx.setFillColor(color)
            ctx.setLineWidth(capLineWidth)
            ctx.setLineCap(.round)

            // Left vertical cap extending to top-left dot
            let leftTop = CGPoint(x: r.minX, y: r.minY - dotRadius)
            ctx.move(to: leftTop)
            ctx.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            ctx.strokePath()
            ctx.fillEllipse(in: CGRect(
                x: leftTop.x - dotRadius,
                y: leftTop.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            ))

            // Right vertical cap extending to bottom-right dot
            let rightBottom = CGPoint(x: r.maxX, y: r.maxY + dotRadius)
            ctx.move(to: CGPoint(x: r.maxX, y: r.minY))
            ctx.addLine(to: rightBottom)
            ctx.strokePath()
            ctx.fillEllipse(in: CGRect(
                x: rightBottom.x - dotRadius,
                y: rightBottom.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            ))
        }
        ctx.restoreGState()
    }

    // MARK: - Mosaic & Gaussian Blur

    private static func drawMosaic(
        _ element: AnnotationElement,
        underlyingSnapshot: CGImage,
        scale: CGFloat,
        into ctx: CGContext
    ) {
        let r = element.rect.standardized
        guard r.width >= 2, r.height >= 2 else { return }

        ctx.saveGState()
        let clipPath: CGPath = (element.mosaicShape == .ellipse)
            ? CGPath(ellipseIn: r, transform: nil)
            : CGPath(rect: r, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        let snapshotSize = CGSize(width: underlyingSnapshot.width, height: underlyingSnapshot.height)
        let pixelRect = CGRect(
            x: max(0, (r.minX * scale).rounded(.down)),
            y: max(0, (r.minY * scale).rounded(.down)),
            width: min(snapshotSize.width, (r.width * scale).rounded(.up)),
            height: min(snapshotSize.height, (r.height * scale).rounded(.up))
        )

        switch element.mosaicStyle {
        case .pixelate:
            if let filtered = applyCIPixellate(
                to: underlyingSnapshot,
                cropPixelRect: pixelRect,
                blockScale: max(4, element.mosaicBlockSize * scale)
            ) {
                drawCGImageUpright(filtered, inTopLeftRect: r, into: ctx)
            }

        case .gaussianBlur:
            if let filtered = applyCIGaussianBlur(
                to: underlyingSnapshot,
                cropPixelRect: pixelRect,
                radius: max(2, element.blurRadius * scale)
            ) {
                drawCGImageUpright(filtered, inTopLeftRect: r, into: ctx)
            }

        case .colorfulBlocks:
            drawColorfulBlocksMosaic(
                rect: r,
                cellSize: element.mosaicBlockSize,
                palette: element.mosaicPalette ?? defaultColorfulPalette,
                underlyingSnapshot: underlyingSnapshot,
                scale: scale,
                into: ctx
            )

        case .colorfulDots:
            drawPatternedMosaic(
                rect: r,
                cellSize: max(8, element.mosaicBlockSize),
                pattern: .dots,
                palette: element.mosaicPalette ?? defaultColorfulPalette,
                underlyingSnapshot: underlyingSnapshot,
                scale: scale,
                into: ctx
            )

        case .colorfulHearts:
            drawPatternedMosaic(
                rect: r,
                cellSize: max(10, element.mosaicBlockSize),
                pattern: .hearts,
                palette: element.mosaicPalette ?? [ColorRGBA(hex: "#F49AC2"), ColorRGBA(hex: "#F7A8B8"), ColorRGBA(hex: "#EF7B9E")],
                underlyingSnapshot: underlyingSnapshot,
                scale: scale,
                into: ctx
            )

        case .colorfulFlags:
            drawPatternedMosaic(
                rect: r,
                cellSize: max(10, element.mosaicBlockSize),
                pattern: .flags,
                palette: element.mosaicPalette ?? [ColorRGBA(hex: "#9B72CF"), ColorRGBA(hex: "#845EC2"), ColorRGBA(hex: "#B39CD0")],
                underlyingSnapshot: underlyingSnapshot,
                scale: scale,
                into: ctx
            )
        }

        ctx.restoreGState()
    }

    private static func applyCIPixellate(
        to snapshot: CGImage,
        cropPixelRect: CGRect,
        blockScale: CGFloat
    ) -> CGImage? {
        let ciImage = CIImage(cgImage: snapshot)
        let extent = ciImage.extent
        let clamped = ciImage.clampedToExtent()

        let filter = CIFilter.pixellate()
        filter.inputImage = clamped
        filter.scale = Float(blockScale)
        filter.center = CGPoint(x: cropPixelRect.midX, y: extent.height - cropPixelRect.midY)

        guard let output = filter.outputImage else { return nil }
        let ciCrop = CGRect(
            x: cropPixelRect.minX,
            y: extent.height - cropPixelRect.maxY,
            width: cropPixelRect.width,
            height: cropPixelRect.height
        ).intersection(extent)
        return sharedCIContext.createCGImage(output, from: ciCrop)
    }

    private static func applyCIGaussianBlur(
        to snapshot: CGImage,
        cropPixelRect: CGRect,
        radius: CGFloat
    ) -> CGImage? {
        let ciImage = CIImage(cgImage: snapshot)
        let extent = ciImage.extent
        let clamped = ciImage.clampedToExtent()

        let filter = CIFilter.gaussianBlur()
        filter.inputImage = clamped
        filter.radius = Float(radius)

        guard let output = filter.outputImage else { return nil }
        let ciCrop = CGRect(
            x: cropPixelRect.minX,
            y: extent.height - cropPixelRect.maxY,
            width: cropPixelRect.width,
            height: cropPixelRect.height
        ).intersection(extent)
        return sharedCIContext.createCGImage(output, from: ciCrop)
    }

    private static func drawColorfulBlocksMosaic(
        rect: CGRect,
        cellSize: CGFloat,
        palette: [ColorRGBA],
        underlyingSnapshot: CGImage,
        scale: CGFloat,
        into ctx: CGContext
    ) {
        let step = max(6, cellSize)
        let cols = max(1, Int(ceil(rect.width / step)))
        let rows = max(1, Int(ceil(rect.height / step)))
        let activePalette = palette.isEmpty ? defaultColorfulPalette : palette

        for row in 0..<rows {
            for col in 0..<cols {
                let cellRect = CGRect(
                    x: rect.minX + CGFloat(col) * step,
                    y: rect.minY + CGFloat(row) * step,
                    width: step + 0.5,
                    height: step + 0.5
                )
                let samplePoint = CGPoint(
                    x: min(CGFloat(underlyingSnapshot.width - 1), max(0, cellRect.midX * scale)),
                    y: min(CGFloat(underlyingSnapshot.height - 1), max(0, cellRect.midY * scale))
                )
                let sampled = PixelColorSampler.sample(in: underlyingSnapshot, at: samplePoint)
                let paletteColor = activePalette[(row * 7 + col * 13) % activePalette.count]

                let blended: ColorRGBA
                if let sampled {
                    // Blend underlying color with vibrant palette tint so mosaic remains faithful yet colorful
                    blended = ColorRGBA(
                        red: sampled.colorRGBA.red * 0.55 + paletteColor.red * 0.45,
                        green: sampled.colorRGBA.green * 0.55 + paletteColor.green * 0.45,
                        blue: sampled.colorRGBA.blue * 0.55 + paletteColor.blue * 0.45,
                        alpha: 1.0
                    )
                } else {
                    blended = paletteColor
                }
                ctx.setFillColor(blended.nsColor.cgColor)
                ctx.fill(cellRect)
            }
        }
    }

    private enum MosaicPatternMotif {
        case dots, hearts, flags
    }

    private static func drawPatternedMosaic(
        rect: CGRect,
        cellSize: CGFloat,
        pattern: MosaicPatternMotif,
        palette: [ColorRGBA],
        underlyingSnapshot: CGImage,
        scale: CGFloat,
        into ctx: CGContext
    ) {
        let activePalette = palette.isEmpty ? defaultColorfulPalette : palette
        let step = max(8, cellSize)
        let cols = max(1, Int(ceil(rect.width / step)))
        let rows = max(1, Int(ceil(rect.height / step)))

        switch pattern {
        case .dots:
            ctx.setFillColor(ColorRGBA(hex: "#FFFFFF").nsColor.cgColor)
            ctx.fill(rect)
            let dotPalette = [
                ColorRGBA(hex: "#4D96FF"),
                ColorRGBA(hex: "#FF8C42"),
                ColorRGBA(hex: "#A5C8FF"),
                ColorRGBA(hex: "#7FB3FF")
            ] + activePalette
            for row in 0..<rows {
                for col in 0..<cols {
                    let cx = rect.minX + (CGFloat(col) + 0.5) * step
                    let cy = rect.minY + (CGFloat(row) + 0.5) * step
                    let samplePt = CGPoint(
                        x: min(CGFloat(underlyingSnapshot.width - 1), max(0, cx * scale)),
                        y: min(CGFloat(underlyingSnapshot.height - 1), max(0, cy * scale))
                    )
                    let base = dotPalette[(row * 5 + col * 3) % dotPalette.count]
                    let color: ColorRGBA
                    if let s = PixelColorSampler.sample(in: underlyingSnapshot, at: samplePt) {
                        color = ColorRGBA(
                            red: s.colorRGBA.red * 0.35 + base.red * 0.65,
                            green: s.colorRGBA.green * 0.35 + base.green * 0.65,
                            blue: s.colorRGBA.blue * 0.35 + base.blue * 0.65,
                            alpha: 1.0
                        )
                    } else {
                        color = base
                    }
                    let r = step * 0.28
                    ctx.setFillColor(color.nsColor.cgColor)
                    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                }
            }

        case .hearts:
            ctx.setFillColor(activePalette[0].nsColor.cgColor)
            ctx.fill(rect)
            ctx.setFillColor(ColorRGBA(hex: "#FFFFFF").nsColor.cgColor)
            for row in 0..<rows {
                let xShift: CGFloat = (row % 2 == 1) ? step * 0.5 : 0
                for col in -1...cols {
                    let cx = rect.minX + (CGFloat(col) + 0.5) * step + xShift
                    let cy = rect.minY + (CGFloat(row) + 0.5) * step
                    let size = step * 0.55
                    drawHeart(center: CGPoint(x: cx, y: cy), size: size, into: ctx)
                }
            }

        case .flags:
            ctx.setFillColor(activePalette[0].nsColor.cgColor)
            ctx.fill(rect)
            ctx.setFillColor(ColorRGBA(hex: "#FFFFFF").nsColor.cgColor)
            ctx.setStrokeColor(ColorRGBA(hex: "#FFFFFF").nsColor.cgColor)
            for row in 0..<rows {
                let xShift: CGFloat = (row % 2 == 1) ? step * 0.45 : 0
                for col in -1...cols {
                    let cx = rect.minX + (CGFloat(col) + 0.5) * step + xShift
                    let cy = rect.minY + (CGFloat(row) + 0.5) * step
                    drawFlag(center: CGPoint(x: cx, y: cy), size: step * 0.56, into: ctx)
                }
            }
        }
    }

    private static func drawHeart(center: CGPoint, size: CGFloat, into ctx: CGContext) {
        let w = size
        let h = size * 0.9
        let topY = center.y - h * 0.15
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x, y: center.y + h * 0.45))
        path.addCurve(
            to: CGPoint(x: center.x - w * 0.5, y: topY),
            control1: CGPoint(x: center.x - w * 0.48, y: center.y + h * 0.2),
            control2: CGPoint(x: center.x - w * 0.52, y: topY + h * 0.18)
        )
        path.addArc(
            center: CGPoint(x: center.x - w * 0.25, y: topY),
            radius: w * 0.25,
            startAngle: .pi,
            endAngle: 0,
            clockwise: false
        )
        path.addArc(
            center: CGPoint(x: center.x + w * 0.25, y: topY),
            radius: w * 0.25,
            startAngle: .pi,
            endAngle: 0,
            clockwise: false
        )
        path.addCurve(
            to: CGPoint(x: center.x, y: center.y + h * 0.45),
            control1: CGPoint(x: center.x + w * 0.52, y: topY + h * 0.18),
            control2: CGPoint(x: center.x + w * 0.48, y: center.y + h * 0.2)
        )
        path.closeSubpath()
        ctx.addPath(path)
        ctx.fillPath()
    }

    private static func drawFlag(center: CGPoint, size: CGFloat, into ctx: CGContext) {
        let poleX = center.x - size * 0.3
        let topY = center.y - size * 0.42
        let bottomY = center.y + size * 0.42

        ctx.setLineWidth(max(1.2, size * 0.12))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: poleX, y: topY))
        ctx.addLine(to: CGPoint(x: poleX, y: bottomY))
        ctx.strokePath()

        let banner = CGMutablePath()
        banner.move(to: CGPoint(x: poleX, y: topY))
        banner.addLine(to: CGPoint(x: poleX + size * 0.72, y: topY + size * 0.14))
        banner.addLine(to: CGPoint(x: poleX + size * 0.62, y: topY + size * 0.48))
        banner.addLine(to: CGPoint(x: poleX, y: topY + size * 0.42))
        banner.closeSubpath()
        ctx.addPath(banner)
        ctx.fillPath()
    }

    // MARK: - Spotlight, Magnifier, Text, Remark, Step Badge, Watermark, Eraser

    private static func drawSpotlight(_ element: AnnotationElement, canvasBounds: CGRect, into ctx: CGContext) {
        let r = element.rect.standardized
        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(canvasBounds)
        path.addRoundedRect(
            in: r,
            cornerWidth: min(element.cornerRadius, r.width / 2),
            cornerHeight: min(element.cornerRadius, r.height / 2)
        )
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(element.spotlightScrimOpacity).cgColor)
        ctx.fillPath(using: .evenOdd)

        let focusPath = CGPath(
            roundedRect: r,
            cornerWidth: min(element.cornerRadius, r.width / 2),
            cornerHeight: min(element.cornerRadius, r.height / 2),
            transform: nil
        )
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(1.5)
        ctx.addPath(focusPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawMagnifier(
        _ element: AnnotationElement,
        underlyingSnapshot: CGImage,
        scale: CGFloat,
        into ctx: CGContext
    ) {
        let r = element.rect.standardized
        guard r.width >= 16, r.height >= 16 else { return }

        let srcW = (r.width / element.zoomFactor) * scale
        let srcH = (r.height / element.zoomFactor) * scale
        let centerPx = CGPoint(x: element.startPoint.x * scale, y: element.startPoint.y * scale)
        let cropRect = CGRect(
            x: max(0, centerPx.x - srcW / 2),
            y: max(0, centerPx.y - srcH / 2),
            width: max(4, srcW),
            height: max(4, srcH)
        ).intersection(CGRect(x: 0, y: 0, width: underlyingSnapshot.width, height: underlyingSnapshot.height))

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: r)
        ctx.restoreGState()

        if !cropRect.isEmpty, let cropped = underlyingSnapshot.cropping(to: cropRect) {
            ctx.saveGState()
            ctx.addEllipse(in: r)
            ctx.clip()
            drawCGImageUpright(cropped, inTopLeftRect: r, into: ctx)
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
        ctx.setLineWidth(element.lineWidth)
        ctx.strokeEllipse(in: r)
        ctx.restoreGState()
    }

    private static func drawText(_ element: AnnotationElement, into ctx: CGContext) {
        guard !element.text.isEmpty else { return }
        let r = element.rect.standardized
        let center = CGPoint(x: r.midX, y: r.midY)

        applyRotationIfNeeded(element, around: center, ctx: ctx) {
            if let bg = element.fillColor {
                let path = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(path)
                ctx.setFillColor(bg.nsColor.cgColor)
                ctx.fillPath()
            }

            let insetRect = r.insetBy(dx: 4, dy: 2)
            drawWrappedText(
                element.text,
                inTopLeftRect: insetRect,
                font: NSFont(name: element.fontName, size: element.fontSize) ?? .systemFont(ofSize: element.fontSize, weight: .medium),
                color: element.strokeColor.nsColor,
                alignment: .left,
                into: ctx
            )
        }
    }

    private static func drawRemark(_ element: AnnotationElement, into ctx: CGContext) {
        let anchor = element.startPoint
        let bubble = element.rect.standardized
        let bubbleCenter = CGPoint(x: bubble.midX, y: bubble.midY)

        ctx.saveGState()
        ctx.setAlpha(element.opacity)

        // Connector line
        ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
        ctx.setLineWidth(max(2.0, element.lineWidth * 0.75))
        ctx.move(to: anchor)
        ctx.addLine(to: bubbleCenter)
        ctx.strokePath()

        // Anchor dot
        let dotR: CGFloat = 5.5
        ctx.setFillColor(element.strokeColor.nsColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: anchor.x - dotR, y: anchor.y - dotR, width: dotR * 2, height: dotR * 2))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: anchor.x - dotR, y: anchor.y - dotR, width: dotR * 2, height: dotR * 2))

        // Bubble
        let bubblePath = CGPath(roundedRect: bubble, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(bubblePath)
        ctx.setFillColor((element.fillColor ?? ColorRGBA(hex: "#FFF7D6")).nsColor.cgColor)
        ctx.fillPath()
        ctx.addPath(bubblePath)
        ctx.setStrokeColor(element.strokeColor.nsColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        drawWrappedText(
            element.text,
            inTopLeftRect: bubble.insetBy(dx: 8, dy: 6),
            font: .systemFont(ofSize: element.fontSize, weight: .regular),
            color: element.remarkTextColor.nsColor,
            alignment: .left,
            into: ctx
        )
        ctx.restoreGState()
    }

    private static func drawStepNumber(_ element: AnnotationElement, into ctx: CGContext) {
        let r = element.rect.standardized
        let fill = (element.fillColor ?? ColorRGBA(hex: "#FF3B30")).nsColor
        let textColor = element.strokeColor.nsColor

        ctx.saveGState()
        ctx.setAlpha(element.opacity)
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 4, color: NSColor.black.withAlphaComponent(0.24).cgColor)
        ctx.setFillColor(fill.cgColor)
        ctx.fillEllipse(in: r)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setAlpha(element.opacity)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: r)

        drawWrappedText(
            "\(element.stepNumber)",
            inTopLeftRect: r,
            font: .systemFont(ofSize: element.fontSize, weight: .bold),
            color: textColor,
            alignment: .center,
            centerVertically: true,
            into: ctx
        )
        ctx.restoreGState()
    }

    private static func drawEraserStroke(
        _ element: AnnotationElement,
        baseImage: CGImage,
        canvasBounds: CGRect,
        into ctx: CGContext
    ) {
        guard element.points.count >= 2 else { return }
        ctx.saveGState()
        let path = CGMutablePath()
        addSmoothedPath(element.points, into: path)
        let stroked = path.copy(
            strokingWithWidth: max(8, element.lineWidth * 3),
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        )
        ctx.addPath(stroked)
        ctx.clip()
        drawCGImageUpright(baseImage, inTopLeftRect: canvasBounds, into: ctx)
        ctx.restoreGState()
    }

    private static func drawWatermark(_ watermark: WatermarkConfig, canvasBounds: CGRect, into ctx: CGContext) {
        let font = NSFont.systemFont(ofSize: watermark.fontSize, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: watermark.color.nsColor.withAlphaComponent(watermark.opacity)
        ]
        let attrStr = NSAttributedString(string: watermark.text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let stepX = max(watermark.spacing, bounds.width + 48)
        let stepY = max(watermark.spacing * 0.72, bounds.height + 44)
        let angleRad = CGFloat(watermark.angleDegrees) * .pi / 180.0

        ctx.saveGState()
        ctx.clip(to: canvasBounds)
        let diag = hypot(canvasBounds.width, canvasBounds.height)
        ctx.translateBy(x: canvasBounds.midX, y: canvasBounds.midY)
        ctx.rotate(by: angleRad)

        var y = -diag
        var rowIdx = 0
        while y <= diag {
            let xOffset: CGFloat = (rowIdx % 2 == 1) ? stepX * 0.5 : 0
            var x = -diag + xOffset
            while x <= diag {
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: 1, y: -1)
                ctx.textPosition = .zero
                CTLineDraw(line, ctx)
                ctx.restoreGState()
                x += stepX
            }
            y += stepY
            rowIdx += 1
        }
        ctx.restoreGState()
    }

    // MARK: - Beautifier Framing

    public static func applyBeautifier(
        to image: CGImage,
        config: BeautifierConfig,
        disableInnerRounding: Bool = false,
        scale: CGFloat = 1.0
    ) -> CGImage? {
        let padTop = config.padding.top * scale
        let padLeft = config.padding.left * scale
        let padBottom = config.padding.bottom * scale
        let padRight = config.padding.right * scale

        let innerW = CGFloat(image.width)
        let innerH = CGFloat(image.height)
        let totalW = max(1, Int((innerW + padLeft + padRight).rounded()))
        let totalH = max(1, Int((innerH + padTop + padBottom).rounded()))

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: totalW,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        let canvasRect = CGRect(x: 0, y: 0, width: CGFloat(totalW), height: CGFloat(totalH))
        let outerRadius = min(config.outerCornerRadius * scale, min(canvasRect.width, canvasRect.height) / 2.0)
        let outerPath = CGPath(roundedRect: canvasRect, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil)
        ctx.addPath(outerPath)
        ctx.clip()

        // 1. Background fill (solid / gradient / preset / wallpaper)
        drawBeautifierBackground(config.background, in: canvasRect, colorSpace: cs, ctx: ctx)

        // 2. Inner frame rectangle (in CG bottom-left coordinates)
        let innerRect = CGRect(
            x: padLeft,
            y: padBottom,
            width: innerW,
            height: innerH
        )
        let innerRadius = disableInnerRounding ? 0 : min(config.innerCornerRadius * scale, min(innerW, innerH) / 2.0)
        let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)

        // 3. Soft drop shadow beneath screenshot
        if config.shadowOpacity > 0 && config.shadowRadius > 0 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: config.shadowOffset.width * scale, height: -config.shadowOffset.height * scale),
                blur: config.shadowRadius * scale,
                color: NSColor.black.withAlphaComponent(config.shadowOpacity).cgColor
            )
            ctx.addPath(innerPath)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 4. Clipped inner screenshot
        ctx.saveGState()
        ctx.addPath(innerPath)
        ctx.clip()
        ctx.draw(image, in: innerRect)
        ctx.restoreGState()

        // 5. Optional inner border / 1px capture border
        let borderW = config.addOnePixelCaptureBorder ? max(1.0, config.innerBorderWidth * scale) : config.innerBorderWidth * scale
        if borderW > 0 {
            ctx.saveGState()
            ctx.addPath(innerPath)
            ctx.setStrokeColor(config.innerBorderColor.nsColor.cgColor)
            ctx.setLineWidth(borderW)
            ctx.strokePath()
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }

    private static func drawBeautifierBackground(
        _ background: BeautifierBackground,
        in rect: CGRect,
        colorSpace: CGColorSpace,
        ctx: CGContext
    ) {
        switch background {
        case .solid(let color):
            ctx.setFillColor(color.nsColor.cgColor)
            ctx.fill(rect)

        case .linearGradient(let colors, let angleDegrees):
            drawGradient(colors: colors, angleDegrees: angleDegrees, in: rect, colorSpace: colorSpace, ctx: ctx)

        case .preset(let preset):
            drawGradient(colors: preset.gradientColors, angleDegrees: 135, in: rect, colorSpace: colorSpace, ctx: ctx)

        case .wallpaper(let wallpaperImage):
            // Aspect-fill crop
            let imgW = CGFloat(wallpaperImage.width)
            let imgH = CGFloat(wallpaperImage.height)
            let scaleFactor = max(rect.width / max(1, imgW), rect.height / max(1, imgH))
            let drawW = imgW * scaleFactor
            let drawH = imgH * scaleFactor
            let drawRect = CGRect(
                x: rect.midX - drawW / 2,
                y: rect.midY - drawH / 2,
                width: drawW,
                height: drawH
            )
            ctx.draw(wallpaperImage, in: drawRect)
        }
    }

    private static func drawGradient(
        colors: [ColorRGBA],
        angleDegrees: Double,
        in rect: CGRect,
        colorSpace: CGColorSpace,
        ctx: CGContext
    ) {
        let stops = colors.isEmpty ? [ColorRGBA(hex: "#1A2980"), ColorRGBA(hex: "#26D0CE")] : colors
        if stops.count == 1 {
            ctx.setFillColor(stops[0].nsColor.cgColor)
            ctx.fill(rect)
            return
        }
        let cgColors = stops.map { $0.nsColor.cgColor } as CFArray
        let locations = (0..<stops.count).map { CGFloat($0) / CGFloat(stops.count - 1) }
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: locations) else {
            return
        }
        let rad = CGFloat(angleDegrees) * .pi / 180.0
        let dx = cos(rad) * rect.width * 0.5
        let dy = sin(rad) * rect.height * 0.5
        let start = CGPoint(x: rect.midX - dx, y: rect.midY - dy)
        let end = CGPoint(x: rect.midX + dx, y: rect.midY + dy)
        ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    // MARK: - CoreGraphics Drawing Primitives

    private static func drawCGImageUpright(_ image: CGImage, inTopLeftRect rect: CGRect, into ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    private static func drawWrappedText(
        _ text: String,
        inTopLeftRect rect: CGRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment,
        centerVertically: Bool = false,
        into ctx: CGContext
    ) {
        guard rect.width > 2, rect.height > 2 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping

        let attrStr = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )

        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrStr.length),
            nil,
            CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude),
            nil
        )

        let yOffset: CGFloat = centerVertically ? max(0, (rect.height - suggested.height) / 2.0) : 0
        let drawHeight = max(rect.height, suggested.height)

        ctx.saveGState()
        // Flip locally so CoreText draws upright in CG coordinates
        ctx.translateBy(x: rect.minX, y: rect.minY + drawHeight + yOffset)
        ctx.scaleBy(x: 1, y: -1)
        let localPath = CGPath(rect: CGRect(x: 0, y: 0, width: rect.width, height: drawHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attrStr.length), localPath, nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private static func addSmoothedPath(_ points: [CGPoint], into ctx: CGContext) {
        guard let first = points.first else { return }
        ctx.move(to: first)
        if points.count == 2 {
            ctx.addLine(to: points[1])
            return
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) / 2.0,
                y: (points[i].y + points[i + 1].y) / 2.0
            )
            ctx.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            ctx.addLine(to: last)
        }
    }

    private static func addSmoothedPath(_ points: [CGPoint], into path: CGMutablePath) {
        guard let first = points.first else { return }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) / 2.0,
                y: (points[i].y + points[i + 1].y) / 2.0
            )
            path.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
    }
}
