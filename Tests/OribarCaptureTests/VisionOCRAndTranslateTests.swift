import CoreGraphics
import Foundation
import Testing
@testable import OribarCapture
@testable import OribarCore

@Suite("VisionOCRService & ScreenshotTranslateService")
struct VisionOCRAndTranslateTests {
    @Test("VisionOCRService extracts English and Chinese text blocks with bounding boxes and confidence")
    func visionOCRTextExtraction() async throws {
        let image = TestImageFactory.makeTextImage(
            lines: [
                ("Hello World", 40),
                ("Screenshot Settings", 120),
                ("截图翻译测试", 200)
            ],
            width: 680,
            height: 300
        )

        let ocr = VisionOCRService()
        let blocks = try await ocr.recognizeText(in: image, options: OCROptions(level: .accurate))

        #expect(blocks.count >= 2)
        let joined = blocks.map(\.text).joined(separator: "\n")
        #expect(joined.contains("Hello"))
        #expect(joined.contains("Screenshot"))
        #expect(joined.contains("截图"))

        for block in blocks {
            #expect(block.confidence > 0.1)
            #expect(block.normalizedBoundingBox.width > 0)
            #expect(block.normalizedBoundingBox.height > 0)
            #expect(block.pixelBoundingBox.width > 10)
            #expect(block.pixelBoundingBox.height > 8)
            #expect(block.pixelBoundingBox.minY >= 0)
            #expect(block.pixelBoundingBox.maxY <= CGFloat(image.height) + 1)
        }

        // Reading order: top line appears before bottom line
        if blocks.count >= 2 {
            #expect(blocks.first!.pixelBoundingBox.minY <= blocks.last!.pixelBoundingBox.minY)
        }
    }

    @Test("VisionOCRService decodes real CoreImage QR code payload and URL")
    func visionQRDetection() async throws {
        let qrURLString = "https://example.com/guide"
        let qrImage = TestImageFactory.makeQRCodeImage(payload: qrURLString, size: 280)

        let ocr = VisionOCRService()
        let analysis = try await ocr.analyze(image: qrImage)

        #expect(!analysis.barcodes.isEmpty)
        let qr = try #require(analysis.barcodes.first)
        #expect(qr.payload == qrURLString)
        #expect(qr.detectedURL?.absoluteString == qrURLString)
        #expect(qr.pixelBoundingBox.width > 50)
        #expect(qr.pixelBoundingBox.height > 50)
    }

    @Test("VisionOCRService formats identifier styles and cleans wrapped URLs")
    func identifierAndURLFormatting() {
        #expect(VisionOCRService.formatIdentifier("hello world test", style: .camelCase) == "helloWorldTest")
        #expect(VisionOCRService.formatIdentifier("hello world test", style: .pascalCase) == "HelloWorldTest")
        #expect(VisionOCRService.formatIdentifier("hello world test", style: .snakeCase) == "hello_world_test")
        #expect(VisionOCRService.formatIdentifier("hello world test", style: .screamingSnake) == "HELLO_WORLD_TEST")
        #expect(VisionOCRService.formatIdentifier("hello world test", style: .kebabCase) == "hello-world-test")

        let wrapped = "Visit https://example.com/docs/\nchangelog for info"
        #expect(VisionOCRService.cleanRecognizedURLs(in: wrapped) == "Visit https://example.com/docs/changelog for info")
    }

    @Test("ScreenshotTranslateService runs OCR, injects translator closure, matches backdrop, and composites overlay")
    func screenshotTranslateTextAndImageOverlay() async throws {
        let darkCard = ColorRGBA(hex: "#1E2430")
        let lightText = ColorRGBA(hex: "#F5F7FA")
        let sourceImg = TestImageFactory.makeTextImage(
            lines: [
                ("Hello World", 50),
                ("Settings", 145)
            ],
            width: 600,
            height: 260,
            backgroundColor: darkCard,
            textColor: lightText,
            fontSize: 36
        )

        let service = ScreenshotTranslateService { text in
            if text.localizedCaseInsensitiveContains("Hello") { return "你好世界" }
            if text.localizedCaseInsensitiveContains("Settings") { return "系统设置" }
            return "译:\(text)"
        }

        // 1. Text mode
        let textModeResult = try await service.translate(
            image: sourceImg,
            options: ScreenshotTranslateOptions(mode: .text)
        )
        #expect(textModeResult.mode == .text)
        #expect(textModeResult.compositedImage == nil)
        #expect(!textModeResult.segments.isEmpty)
        #expect(textModeResult.translatedText.contains("你好世界"))

        // 2. Image overlay mode
        let overlayResult = try await service.translate(
            image: sourceImg,
            options: ScreenshotTranslateOptions(mode: .imageOverlay)
        )
        #expect(overlayResult.mode == .imageOverlay)
        #expect(overlayResult.segments.count >= 2)

        for seg in overlayResult.segments {
            // Backdrop sampled around #1E2430 should be dark and resolve white text
            #expect(seg.sampledBackdropColor.red < 0.35)
            #expect(seg.sampledBackdropColor.green < 0.35)
            #expect(seg.sampledBackdropColor.blue < 0.40)
            #expect(seg.resolvedTextColor == ColorRGBA(hex: "#FFFFFF"))
        }

        let composited = try #require(overlayResult.compositedImage)
        #expect(composited.width == sourceImg.width)
        #expect(composited.height == sourceImg.height)

        // Verify OCR on the composited image now detects Chinese translated text
        let reRecognized = try await service.ocrService.recognizeText(in: composited)
        let reText = reRecognized.map(\.text).joined(separator: "\n")
        #expect(reText.contains("你好") || reText.contains("设置"))
    }

    @Test("ScreenshotTranslateService local fallback translator translates common UI strings")
    func localFallbackTranslator() async throws {
        let translatedHello = try await ScreenshotTranslateService.localFallbackTranslator("Hello")
        let translatedCN = try await ScreenshotTranslateService.localFallbackTranslator("设置")
        #expect(translatedHello == "你好")
        #expect(translatedCN == "Settings")
    }

    @Test("VisionOCRService keeps recognized text blocks when barcode detection throws")
    func visionOCRBarcodeFailureDoesNotDiscardRecognizedText() async throws {
        struct SyntheticBarcodeError: Error {}
        let image = TestImageFactory.makeTextImage(
            lines: [("ORIBAR-OCR-0042", 60)],
            width: 500,
            height: 180
        )
        let service = VisionOCRService(
            textRecognizer: nil,
            barcodeDetector: { _ in throw SyntheticBarcodeError() }
        )

        let analysis = try await service.analyze(image: image)
        #expect(!analysis.textBlocks.isEmpty)
        #expect(analysis.fullText.contains("ORIBAR"))
        #expect(analysis.barcodes.isEmpty)
    }
}
