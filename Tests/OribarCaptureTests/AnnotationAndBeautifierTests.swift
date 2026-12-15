import CoreGraphics
import Foundation
import Testing
@testable import OribarCapture
@testable import OribarCore

@Suite("AnnotationDocument & Renderer")
struct AnnotationAndBeautifierTests {
    @Test("AnnotationDocument Undo/Redo, step badges, rotation snap, duplicate, and eraser")
    func documentUndoRedoAndEditing() {
        let base = TestImageFactory.makeQuadrantColorImage(width: 400, height: 300)
        let doc = AnnotationDocument(baseImage: base, stepStartNumber: 3)

        let rectID = doc.add(.rectangle(rect: CGRect(x: 20, y: 20, width: 100, height: 60)))
        let step1ID = doc.addStepBadge(at: CGPoint(x: 150, y: 150))
        let step2ID = doc.addStepBadge(at: CGPoint(x: 220, y: 150))

        #expect(doc.elements.count == 3)
        #expect(doc.elements.first(where: { $0.id == step1ID })?.stepNumber == 3)
        #expect(doc.elements.first(where: { $0.id == step2ID })?.stepNumber == 4)
        #expect(doc.canUndo)

        // Move & nudge
        doc.selectedElementID = rectID
        doc.nudgeSelected(dx: 10, dy: -5)
        #expect(doc.elements.first?.rect.origin == CGPoint(x: 30, y: 15))

        // Rotate with 45-degree snap
        doc.rotate(id: rectID, toRadians: 0.72, snap45Degrees: true)
        let rotated = doc.elements.first?.rotationRadians ?? 0
        #expect(abs(rotated - (.pi / 4.0)) < 0.01)

        // Duplicate
        let dupID = doc.duplicateSelected(offset: CGSize(width: 15, height: 15))
        #expect(dupID != nil)
        #expect(doc.elements.count == 4)

        // Undo / Redo round-trip
        #expect(doc.undo())
        #expect(doc.elements.count == 3)
        #expect(doc.redo())
        #expect(doc.elements.count == 4)

        // Hit test & erase
        let hit = doc.hitTest(point: CGPoint(x: 150, y: 150))
        #expect(hit?.id == step1ID)
        let erasedCount = doc.eraseElements(intersecting: [CGPoint(x: 150, y: 150)], radius: 12)
        #expect(erasedCount == 1)
        #expect(doc.elements.count == 3)
    }

    @Test("AnnotationDocument snaps highlighter bar to OCR line bounds")
    func highlighterLineSnap() {
        let base = TestImageFactory.makeQuadrantColorImage(width: 400, height: 200)
        let doc = AnnotationDocument(baseImage: base)
        let blocks = [
            OCRTextBlock(
                text: "Important line",
                confidence: 0.99,
                normalizedBoundingBox: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.12),
                pixelBoundingBox: CGRect(x: 40, y: 76, width: 200, height: 24)
            )
        ]

        let snapped = doc.snappedHighlighterRect(horizontalSpan: 50...180, aroundY: 88, textBlocks: blocks)
        #expect(snapped.minY == 74)
        #expect(snapped.height == 28)
    }

    @Test("AnnotationRenderer renders shapes, arrows, highlighter styles, mosaic/blur, watermark, and beautifier")
    func fullRenderPipeline() throws {
        let base = TestImageFactory.makeQuadrantColorImage(width: 400, height: 300)
        let doc = AnnotationDocument(baseImage: base)

        // Dashed rectangle in top-left red quadrant -> interior stays red, border visible
        doc.add(.rectangle(rect: CGRect(x: 16, y: 16, width: 90, height: 60), strokeColor: ColorRGBA(hex: "#FFFFFF"), lineWidth: 3, dashStyle: .dashed))
        doc.add(.ellipse(rect: CGRect(x: 24, y: 180, width: 80, height: 60), strokeColor: ColorRGBA(hex: "#FFD93D"), lineWidth: 3))
        doc.add(.line(from: CGPoint(x: 15, y: 270), to: CGPoint(x: 120, y: 270), color: ColorRGBA(hex: "#FFFFFF")))
        doc.add(.arrow(from: CGPoint(x: 40, y: 120), to: CGPoint(x: 180, y: 120), style: .straight, color: ColorRGBA(hex: "#111111")))
        doc.add(.arrow(from: CGPoint(x: 210, y: 40), to: CGPoint(x: 340, y: 90), style: .curved, color: ColorRGBA(hex: "#FF3B30")))
        doc.add(.pen(points: [CGPoint(x: 220, y: 240), CGPoint(x: 250, y: 220), CGPoint(x: 290, y: 255)], color: ColorRGBA(hex: "#FFFFFF"), lineWidth: 4))

        // Highlighter marker bar with endpoint dots over green quadrant
        doc.add(.highlighter(
            rect: CGRect(x: 220, y: 25, width: 130, height: 24),
            style: .markerBarWithDots,
            color: ColorRGBA(hex: "#FF3B30"),
            opacity: 0.45
        ))
        // Rounded marker & underline
        doc.add(.highlighter(rect: CGRect(x: 220, y: 65, width: 120, height: 18), style: .roundedMarker, color: ColorRGBA(hex: "#FFCC00")))
        doc.add(.highlighter(rect: CGRect(x: 220, y: 95, width: 120, height: 14), style: .underline, color: ColorRGBA(hex: "#0088FE")))

        // Colorful mosaic styles + pixelate + blur across quadrant boundary
        doc.add(.mosaic(
            rect: CGRect(x: 150, y: 130, width: 100, height: 70),
            shape: .rectangle,
            style: .colorfulDots,
            blockSize: 12
        ))
        doc.add(.mosaic(
            rect: CGRect(x: 270, y: 130, width: 90, height: 60),
            shape: .ellipse,
            style: .gaussianBlur,
            blurRadius: 10
        ))
        doc.add(.mosaic(
            rect: CGRect(x: 20, y: 90, width: 60, height: 40),
            shape: .rectangle,
            style: .pixelate,
            blockSize: 10
        ))
        doc.add(.mosaic(
            rect: CGRect(x: 90, y: 90, width: 60, height: 40),
            shape: .rectangle,
            style: .colorfulBlocks,
            blockSize: 10
        ))
        doc.add(.mosaic(
            rect: CGRect(x: 20, y: 140, width: 55, height: 32),
            shape: .rectangle,
            style: .colorfulHearts,
            blockSize: 12
        ))
        doc.add(.mosaic(
            rect: CGRect(x: 80, y: 140, width: 55, height: 32),
            shape: .rectangle,
            style: .colorfulFlags,
            blockSize: 12
        ))
        doc.add(.arrow(from: CGPoint(x: 140, y: 30), to: CGPoint(x: 200, y: 60), style: .sCurve, color: ColorRGBA(hex: "#0088FE")))
        doc.add(.arrow(from: CGPoint(x: 290, y: 210), to: CGPoint(x: 360, y: 240), style: .lineArrow, color: ColorRGBA(hex: "#FF9F45")))
        doc.add(.remark(anchor: CGPoint(x: 45, y: 45), bubbleRect: CGRect(x: 55, y: 25, width: 95, height: 34), text: "Check"))

        doc.add(.textLabel(rect: CGRect(x: 130, y: 215, width: 140, height: 40), text: "Oribar", color: ColorRGBA(hex: "#FFFFFF")))
        doc.addStepBadge(at: CGPoint(x: 360, y: 250), radius: 14)

        // Render without beautifier at 2x Retina
        let rendered2x = try #require(AnnotationRenderer.render(document: doc, scale: 2.0))
        #expect(rendered2x.width == 800)
        #expect(rendered2x.height == 600)

        // Verify mosaic transformed center boundary region away from pure blue/red
        let mosaicCenter = try #require(PixelColorSampler.sample(in: rendered2x, at: CGPoint(x: 400, y: 330)))
        #expect(mosaicCenter.hexString != "#0000FF")

        // Verify markerBarWithDots changed green top-right quadrant pixel inside highlight bar
        let highlightedGreen = try #require(PixelColorSampler.sample(in: rendered2x, at: CGPoint(x: 520, y: 74)))
        #expect(highlightedGreen.red > 50) // red tint blended into pure #00FF00 green!

        // Now enable Beautifier + Watermark and render at 1x
        doc.updateWatermark {
            $0.text = "CONFIDENTIAL"
            $0.isHidden = false
        }
        doc.updateBeautifier {
            $0.isEnabled = true
            $0.padding = BeautifierEdgeInsets(uniform: 40)
            $0.background = .preset(.oceanBlue)
            $0.innerCornerRadius = 12
            $0.outerCornerRadius = 16
        }

        let beautified = try #require(AnnotationRenderer.render(document: doc, scale: 1.0))
        #expect(beautified.width == 480)
        #expect(beautified.height == 380)

        // Padding margin should contain gradient backdrop colors (oceanBlue is blue/teal, not pure red #FF0000)
        let marginPixel = try #require(PixelColorSampler.sample(in: beautified, at: CGPoint(x: 15, y: 15)))
        #expect(marginPixel.blue > 80)

        let pngData = try #require(AnnotationRenderer.renderPNG(document: doc, scale: 1.0))
        #expect(pngData.count > 1000)
    }

    @Test("AnnotationRenderer supports Spotlight dimming and Magnifier loupe")
    func spotlightAndMagnifier() throws {
        let base = TestImageFactory.makeQuadrantColorImage(width: 240, height: 240)
        let doc = AnnotationDocument(baseImage: base)
        doc.add(.spotlight(focusRect: CGRect(x: 60, y: 60, width: 120, height: 120), scrimOpacity: 0.7))
        doc.add(.magnifier(sourcePoint: CGPoint(x: 60, y: 60), displayRect: CGRect(x: 150, y: 150, width: 64, height: 64), zoomFactor: 2.0))

        let rendered = try #require(AnnotationRenderer.render(document: doc, scale: 1.0))
        // Outside focus rect (top-left red at 10,10) should be darkened by spotlight scrim
        let dimmedRed = try #require(PixelColorSampler.sample(in: rendered, at: CGPoint(x: 10, y: 10)))
        #expect(dimmedRed.red < 130)

        // Inside focus rect (75,75) stays bright red
        let brightRed = try #require(PixelColorSampler.sample(in: rendered, at: CGPoint(x: 75, y: 75)))
        #expect(brightRed.red > 220)
    }
}
