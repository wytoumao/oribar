import AppKit
import CoreGraphics
import CoreText
import Foundation
import OribarCore

// MARK: - Screenshot Translate Models

public typealias TextTranslator = @Sendable (String) async throws -> String

public enum ScreenshotTranslateMode: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case imageOverlay
}

public struct ScreenshotTranslateOptions: Codable, Hashable, Sendable {
    public var mode: ScreenshotTranslateMode
    public var ocrOptions: OCROptions
    public var backdropPadding: CGFloat
    public var minimumFontSize: CGFloat
    public var cornerRadius: CGFloat

    public static let `default` = ScreenshotTranslateOptions()

    public init(
        mode: ScreenshotTranslateMode = .imageOverlay,
        ocrOptions: OCROptions = .default,
        backdropPadding: CGFloat = 3.0,
        minimumFontSize: CGFloat = 9.0,
        cornerRadius: CGFloat = 3.0
    ) {
        self.mode = mode
        self.ocrOptions = ocrOptions
        self.backdropPadding = max(0, backdropPadding)
        self.minimumFontSize = max(6, minimumFontSize)
        self.cornerRadius = max(0, cornerRadius)
    }
}

public struct TranslatedSegment: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let sourceText: String
    public let translatedText: String
    public let confidence: Float
    public let normalizedBoundingBox: CGRect
    public let pixelBoundingBox: CGRect
    public let sampledBackdropColor: ColorRGBA
    public let resolvedTextColor: ColorRGBA

    public init(
        id: UUID = UUID(),
        sourceText: String,
        translatedText: String,
        confidence: Float,
        normalizedBoundingBox: CGRect,
        pixelBoundingBox: CGRect,
        sampledBackdropColor: ColorRGBA,
        resolvedTextColor: ColorRGBA
    ) {
        self.id = id
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.confidence = confidence
        self.normalizedBoundingBox = normalizedBoundingBox
        self.pixelBoundingBox = pixelBoundingBox
        self.sampledBackdropColor = sampledBackdropColor
        self.resolvedTextColor = resolvedTextColor
    }
}

public struct ScreenshotTranslateResult: @unchecked Sendable {
    public let mode: ScreenshotTranslateMode
    public let segments: [TranslatedSegment]
    public let sourceText: String
    public let translatedText: String
    public let compositedImage: CGImage?

    public init(
        mode: ScreenshotTranslateMode,
        segments: [TranslatedSegment],
        sourceText: String,
        translatedText: String,
        compositedImage: CGImage?
    ) {
        self.mode = mode
        self.segments = segments
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.compositedImage = compositedImage
    }
}

// MARK: - ScreenshotTranslateService

public final class ScreenshotTranslateService: @unchecked Sendable {
    public let ocrService: VisionOCRService
    public let defaultTranslator: TextTranslator

    public init(
        ocrService: VisionOCRService = VisionOCRService(),
        translator: @escaping TextTranslator = ScreenshotTranslateService.localFallbackTranslator
    ) {
        self.ocrService = ocrService
        self.defaultTranslator = translator
    }

    public func translate(
        image: CGImage,
        options: ScreenshotTranslateOptions = .default,
        translator: TextTranslator? = nil
    ) async throws -> ScreenshotTranslateResult {
        let activeTranslator = translator ?? defaultTranslator
        let blocks = try await ocrService.recognizeText(in: image, options: options.ocrOptions)

        var segments: [TranslatedSegment] = []
        segments.reserveCapacity(blocks.count)

        for block in blocks {
            let translated = try await activeTranslator(block.text)
            let backdrop = Self.sampleBackdropColor(in: image, around: block.pixelBoundingBox)
            let textColor = Self.contrastTextColor(for: backdrop)
            segments.append(
                TranslatedSegment(
                    sourceText: block.text,
                    translatedText: translated,
                    confidence: block.confidence,
                    normalizedBoundingBox: block.normalizedBoundingBox,
                    pixelBoundingBox: block.pixelBoundingBox,
                    sampledBackdropColor: backdrop,
                    resolvedTextColor: textColor
                )
            )
        }

        let sourceJoined = segments.map(\.sourceText).joined(separator: "\n")
        let translatedJoined = segments.map(\.translatedText).joined(separator: "\n")

        let composited: CGImage?
        if options.mode == .imageOverlay {
            composited = renderTranslatedImage(
                baseImage: image,
                segments: segments,
                options: options
            )
        } else {
            composited = nil
        }

        return ScreenshotTranslateResult(
            mode: options.mode,
            segments: segments,
            sourceText: sourceJoined,
            translatedText: translatedJoined,
            compositedImage: composited
        )
    }

    /// Renders clean color-matched backdrop rectangles and fitted translated text overlays over `baseImage`.
    public func renderTranslatedImage(
        baseImage: CGImage,
        segments: [TranslatedSegment],
        options: ScreenshotTranslateOptions = .default
    ) -> CGImage? {
        let width = baseImage.width
        let height = baseImage.height
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Draw base screenshot upright
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Switch to top-left pixel coordinate space
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        let canvasBounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))

        for segment in segments {
            let expanded = segment.pixelBoundingBox
                .insetBy(dx: -options.backdropPadding, dy: -options.backdropPadding)
                .intersection(canvasBounds)
            guard expanded.width >= 4, expanded.height >= 4 else { continue }

            // Fill color-matched backdrop rectangle
            let radius = min(options.cornerRadius, min(expanded.width, expanded.height) / 4.0)
            let path = CGPath(roundedRect: expanded, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(segment.sampledBackdropColor.nsColor.cgColor)
            ctx.fillPath()

            // Fit and draw translated text inside backdrop rect
            let textRect = expanded.insetBy(dx: min(3, expanded.width * 0.08), dy: min(2, expanded.height * 0.08))
            drawFittedText(
                segment.translatedText,
                inTopLeftRect: textRect,
                color: segment.resolvedTextColor.nsColor,
                minimumFontSize: options.minimumFontSize,
                into: ctx
            )
        }

        ctx.restoreGState()
        return ctx.makeImage()
    }

    // MARK: - Backdrop Color & Text Fitting

    public static func sampleBackdropColor(in image: CGImage, around rect: CGRect) -> ColorRGBA {
        let maxX = max(0, image.width - 1)
        let maxY = max(0, image.height - 1)

        let minX = max(0, Int(rect.minX.rounded(.down)) - 2)
        let rightX = min(maxX, Int(rect.maxX.rounded(.up)) + 2)
        let minY = max(0, Int(rect.minY.rounded(.down)) - 2)
        let bottomY = min(maxY, Int(rect.maxY.rounded(.up)) + 2)

        var points: [CGPoint] = []
        let stepX = max(1, (rightX - minX) / 8)
        let stepY = max(1, (bottomY - minY) / 6)

        var x = minX
        while x <= rightX {
            points.append(CGPoint(x: x, y: minY))
            points.append(CGPoint(x: x, y: bottomY))
            x += stepX
        }
        var y = minY
        while y <= bottomY {
            points.append(CGPoint(x: minX, y: y))
            points.append(CGPoint(x: rightX, y: y))
            y += stepY
        }

        var reds: [Double] = []
        var greens: [Double] = []
        var blues: [Double] = []
        reds.reserveCapacity(points.count)
        greens.reserveCapacity(points.count)
        blues.reserveCapacity(points.count)

        for pt in points {
            if let sampled = PixelColorSampler.sample(in: image, at: pt) {
                reds.append(Double(sampled.red) / 255.0)
                greens.append(Double(sampled.green) / 255.0)
                blues.append(Double(sampled.blue) / 255.0)
            }
        }

        guard !reds.isEmpty else {
            return ColorRGBA(hex: "#FFFFFF")
        }

        reds.sort()
        greens.sort()
        blues.sort()
        let mid = reds.count / 2
        return ColorRGBA(red: reds[mid], green: greens[mid], blue: blues[mid], alpha: 1.0)
    }

    public static func contrastTextColor(for backdrop: ColorRGBA) -> ColorRGBA {
        let luminance = 0.2126 * backdrop.red + 0.7152 * backdrop.green + 0.0722 * backdrop.blue
        return luminance > 0.52 ? ColorRGBA(hex: "#18181A") : ColorRGBA(hex: "#FFFFFF")
    }

    private func drawFittedText(
        _ text: String,
        inTopLeftRect rect: CGRect,
        color: NSColor,
        minimumFontSize: CGFloat,
        into ctx: CGContext
    ) {
        guard !text.isEmpty, rect.width > 2, rect.height > 2 else { return }

        let maxFont = min(44.0, max(minimumFontSize, rect.height * 0.80))
        var chosenFontSize = minimumFontSize
        var chosenMeasuredHeight = rect.height

        var low = minimumFontSize
        var high = maxFont
        for _ in 0..<12 {
            let mid = (low + high) / 2.0
            let size = measureText(text, fontSize: mid, maxWidth: rect.width)
            if size.width <= rect.width + 0.5 && size.height <= rect.height + 0.5 {
                chosenFontSize = mid
                chosenMeasuredHeight = size.height
                low = mid + 0.25
            } else {
                high = mid - 0.25
            }
            if high < low { break }
        }

        let font = NSFont.systemFont(ofSize: chosenFontSize, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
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
        let drawHeight = max(rect.height, chosenMeasuredHeight)
        let verticalOffset = max(0, (rect.height - chosenMeasuredHeight) / 2.0)

        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY + drawHeight + verticalOffset)
        ctx.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: rect.width, height: drawHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attrStr.length), path, nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private func measureText(_ text: String, fontSize: CGFloat, maxWidth: CGFloat) -> CGSize {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attrStr = NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraph]
        )
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
        return CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrStr.length),
            nil,
            CGSize(width: maxWidth, height: CGFloat.greatestFiniteMagnitude),
            nil
        )
    }

    // MARK: - Built-In Local Offline Fallback Translator

    public static let localFallbackTranslator: TextTranslator = { text in
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let glossary: [String: String] = [
            "Hello": "你好",
            "Hello World": "你好，世界",
            "Settings": "设置",
            "Search": "搜索",
            "Screenshot": "截图",
            "Translate": "翻译",
            "Clipboard": "剪贴板",
            "Cancel": "取消",
            "Confirm": "确认",
            "Save": "保存",
            "Copy": "拷贝",
            "Open": "打开",
            "你好": "Hello",
            "设置": "Settings",
            "搜索": "Search",
            "截图": "Screenshot",
            "翻译": "Translate",
            "剪贴板": "Clipboard",
            "取消": "Cancel",
            "确认": "Confirm",
            "保存": "Save",
            "拷贝": "Copy",
            "打开": "Open"
        ]

        if let direct = glossary[trimmed] {
            return direct
        }
        for (key, value) in glossary where key.caseInsensitiveCompare(trimmed) == .orderedSame {
            return value
        }

        let containsCJK = trimmed.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
        if containsCJK {
            return "[Translated] \(trimmed)"
        }
        return "[译] \(trimmed)"
    }
}
