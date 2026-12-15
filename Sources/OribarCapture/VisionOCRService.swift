import CoreGraphics
import Foundation
import Vision

// MARK: - OCR & Barcode Models

public enum OCRRecognitionLevel: String, Codable, Hashable, Sendable, CaseIterable {
    case fast
    case accurate

    var visionLevel: VNRequestTextRecognitionLevel {
        switch self {
        case .fast: return .fast
        case .accurate: return .accurate
        }
    }
}

public struct OCROptions: Codable, Hashable, Sendable {
    public var level: OCRRecognitionLevel
    public var recognitionLanguages: [String]
    public var usesLanguageCorrection: Bool
    public var automaticallyDetectsLanguage: Bool
    public var minimumTextHeight: Float
    public var customWords: [String]

    public static let defaultLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
    public static let `default` = OCROptions()

    public init(
        level: OCRRecognitionLevel = .accurate,
        recognitionLanguages: [String] = OCROptions.defaultLanguages,
        usesLanguageCorrection: Bool = true,
        automaticallyDetectsLanguage: Bool = true,
        minimumTextHeight: Float = 0.0,
        customWords: [String] = []
    ) {
        self.level = level
        self.recognitionLanguages = recognitionLanguages
        self.usesLanguageCorrection = usesLanguageCorrection
        self.automaticallyDetectsLanguage = automaticallyDetectsLanguage
        self.minimumTextHeight = minimumTextHeight
        self.customWords = customWords
    }
}

public struct OCRTextBlock: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let text: String
    public let confidence: Float
    /// Vision normalized bounding box (origin at bottom-left, values in 0...1).
    public let normalizedBoundingBox: CGRect
    /// Pixel bounding box in top-left image coordinate space (`0...width`, `0...height`).
    public let pixelBoundingBox: CGRect

    public init(
        id: UUID = UUID(),
        text: String,
        confidence: Float,
        normalizedBoundingBox: CGRect,
        pixelBoundingBox: CGRect
    ) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.normalizedBoundingBox = normalizedBoundingBox
        self.pixelBoundingBox = pixelBoundingBox
    }
}

public struct BarcodeResult: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let payload: String
    public let symbology: String
    /// Vision normalized bounding box (origin at bottom-left, values in 0...1).
    public let normalizedBoundingBox: CGRect
    /// Pixel bounding box in top-left image coordinate space.
    public let pixelBoundingBox: CGRect
    public let detectedURL: URL?

    public init(
        id: UUID = UUID(),
        payload: String,
        symbology: String,
        normalizedBoundingBox: CGRect,
        pixelBoundingBox: CGRect,
        detectedURL: URL? = nil
    ) {
        self.id = id
        self.payload = payload
        self.symbology = symbology
        self.normalizedBoundingBox = normalizedBoundingBox
        self.pixelBoundingBox = pixelBoundingBox
        self.detectedURL = detectedURL
    }
}

public struct OCRAnalysisResult: Hashable, Sendable {
    public let textBlocks: [OCRTextBlock]
    public let fullText: String
    public let barcodes: [BarcodeResult]
    public let imageSize: CGSize

    public init(
        textBlocks: [OCRTextBlock],
        fullText: String,
        barcodes: [BarcodeResult],
        imageSize: CGSize
    ) {
        self.textBlocks = textBlocks
        self.fullText = fullText
        self.barcodes = barcodes
        self.imageSize = imageSize
    }
}

public enum IdentifierCaseStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case camelCase      // varName
    case pascalCase     // VarName
    case snakeCase      // var_name
    case screamingSnake // VAR_NAME
    case kebabCase      // var-name
}

// MARK: - VisionOCRService

public final class VisionOCRService: @unchecked Sendable {
    public typealias TextRecognizer = @Sendable (CGImage, OCROptions) async throws -> [OCRTextBlock]
    public typealias BarcodeDetector = @Sendable (CGImage) async throws -> [BarcodeResult]

    private let customTextRecognizer: TextRecognizer?
    private let customBarcodeDetector: BarcodeDetector?

    public convenience init() {
        self.init(textRecognizer: nil, barcodeDetector: nil)
    }

    public init(
        textRecognizer: TextRecognizer?,
        barcodeDetector: BarcodeDetector? = nil
    ) {
        self.customTextRecognizer = textRecognizer
        self.customBarcodeDetector = barcodeDetector
    }

    public func supportedRecognitionLanguages(level: OCRRecognitionLevel = .accurate) -> [String] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = level.visionLevel
        return (try? req.supportedRecognitionLanguages()) ?? OCROptions.defaultLanguages
    }

    public func recognizeText(
        in image: CGImage,
        options: OCROptions = .default
    ) async throws -> [OCRTextBlock] {
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)

        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = options.level.visionLevel
            request.recognitionLanguages = options.recognitionLanguages
            request.usesLanguageCorrection = options.usesLanguageCorrection
            request.automaticallyDetectsLanguage = options.automaticallyDetectsLanguage
            if options.minimumTextHeight > 0 {
                request.minimumTextHeight = options.minimumTextHeight
            }
            if !options.customWords.isEmpty {
                request.customWords = options.customWords
            }

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            var blocks: [OCRTextBlock] = []
            blocks.reserveCapacity(observations.count)

            for obs in observations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }

                let normBox: CGRect
                if let range = candidate.string.startIndex..<candidate.string.endIndex as Range<String.Index>?,
                   let rectObs = try? candidate.boundingBox(for: range) {
                    normBox = rectObs.boundingBox
                } else {
                    normBox = obs.boundingBox
                }

                let pixelBox = Self.topLeftPixelRect(
                    fromNormalizedVisionRect: normBox,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight
                )
                blocks.append(
                    OCRTextBlock(
                        text: trimmed,
                        confidence: candidate.confidence,
                        normalizedBoundingBox: normBox,
                        pixelBoundingBox: pixelBox
                    )
                )
            }

            return Self.sortInReadingOrder(blocks)
        }.value
    }

    public func detectBarcodes(
        in image: CGImage,
        symbologies: [VNBarcodeSymbology]? = nil
    ) async throws -> [BarcodeResult] {
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)

        return try await Task.detached(priority: .userInitiated) {
            let request = VNDetectBarcodesRequest()
            if let symbologies, !symbologies.isEmpty {
                request.symbologies = symbologies
            }

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            var results: [BarcodeResult] = []
            results.reserveCapacity(observations.count)

            for obs in observations {
                guard let payload = obs.payloadStringValue, !payload.isEmpty else { continue }
                let normBox = obs.boundingBox
                let pixelBox = Self.topLeftPixelRect(
                    fromNormalizedVisionRect: normBox,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight
                )
                let detectedURL = Self.parseWebURL(from: payload)
                results.append(
                    BarcodeResult(
                        payload: payload,
                        symbology: obs.symbology.rawValue,
                        normalizedBoundingBox: normBox,
                        pixelBoundingBox: pixelBox,
                        detectedURL: detectedURL
                    )
                )
            }
            return results
        }.value
    }

    public func analyze(
        image: CGImage,
        options: OCROptions = .default
    ) async throws -> OCRAnalysisResult {
        let customText = customTextRecognizer
        let customBarcode = customBarcodeDetector
        async let textTask: [OCRTextBlock] = {
            if let customText {
                return try await customText(image, options)
            }
            return try await self.recognizeText(in: image, options: options)
        }()
        async let barcodeTask: [BarcodeResult] = {
            do {
                if let customBarcode {
                    return try await customBarcode(image)
                }
                return try await self.detectBarcodes(in: image)
            } catch {
                // Barcode detection is auxiliary enrichment; failure must never discard recognized text.
                return []
            }
        }()

        let blocks = try await textTask
        let barcodes = await barcodeTask
        let fullText = Self.cleanRecognizedURLs(in: blocks.map(\.text).joined(separator: "\n"))

        return OCRAnalysisResult(
            textBlocks: blocks,
            fullText: fullText,
            barcodes: barcodes,
            imageSize: CGSize(width: image.width, height: image.height)
        )
    }

    // MARK: - Formatting & Coordinate Utilities

    public static func topLeftPixelRect(
        fromNormalizedVisionRect norm: CGRect,
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: norm.minX * imageWidth,
            y: (1.0 - norm.maxY) * imageHeight,
            width: norm.width * imageWidth,
            height: norm.height * imageHeight
        )
    }

    public static func sortInReadingOrder(_ blocks: [OCRTextBlock]) -> [OCRTextBlock] {
        blocks.sorted { a, b in
            let rowTolerance = min(a.pixelBoundingBox.height, b.pixelBoundingBox.height) * 0.55
            if abs(a.pixelBoundingBox.midY - b.pixelBoundingBox.midY) <= max(4, rowTolerance) {
                return a.pixelBoundingBox.minX < b.pixelBoundingBox.minX
            }
            return a.pixelBoundingBox.minY < b.pixelBoundingBox.minY
        }
    }

    /// Removes spurious line breaks inside wrapped HTTP/HTTPS URLs (Oribar).
    public static func cleanRecognizedURLs(in text: String) -> String {
        let pattern = #"(https?://[^\s]+)\n([^\s]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var current = text
        for _ in 0..<5 {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            let updated = regex.stringByReplacingMatches(in: current, options: [], range: range, withTemplate: "$1$2")
            if updated == current { break }
            current = updated
        }
        return current
    }

    /// Converts recognized text into programming identifier case styles (`varName`, `VarName`, `var_name`, etc.).
    public static func formatIdentifier(_ text: String, style: IdentifierCaseStyle) -> String {
        let rawTokens = text
            .replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !rawTokens.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }

        let lowered = rawTokens.map { $0.lowercased() }
        switch style {
        case .camelCase:
            return lowered.enumerated().map { idx, tok in
                idx == 0 ? tok : tok.prefix(1).uppercased() + tok.dropFirst()
            }.joined()
        case .pascalCase:
            return lowered.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        case .snakeCase:
            return lowered.joined(separator: "_")
        case .screamingSnake:
            return lowered.map { $0.uppercased() }.joined(separator: "_")
        case .kebabCase:
            return lowered.joined(separator: "-")
        }
    }

    private static func parseWebURL(from payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else {
            return nil
        }
        return url
    }
}
