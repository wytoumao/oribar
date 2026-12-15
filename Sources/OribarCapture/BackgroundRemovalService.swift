import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import OribarCore

// MARK: - Background Removal Models & Errors

public enum BackgroundRemovalError: Error, LocalizedError, Sendable, Equatable {
    case noSubjectDetected
    case maskGenerationFailed
    case renderingFailed
    case pngEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .noSubjectDetected:
            return "No distinct foreground subject was detected in the image."
        case .maskGenerationFailed:
            return "Failed to generate foreground instance mask."
        case .renderingFailed:
            return "Failed to composite foreground cutout onto transparent background."
        case .pngEncodingFailed:
            return "Failed to encode foreground cutout as transparent PNG."
        }
    }
}

public struct BackgroundRemovalResult: @unchecked Sendable {
    public let cutoutImage: CGImage
    public let maskImage: CGImage
    public let pngData: Data
    public let instanceCount: Int

    public init(
        cutoutImage: CGImage,
        maskImage: CGImage,
        pngData: Data,
        instanceCount: Int
    ) {
        self.cutoutImage = cutoutImage
        self.maskImage = maskImage
        self.pngData = pngData
        self.instanceCount = instanceCount
    }
}

// MARK: - BackgroundRemovalService

/// Uses Apple Vision `VNGenerateForegroundInstanceMaskRequest` (macOS 14+) to segment
/// the foreground subject and composite it onto a transparent alpha PNG.
public final class BackgroundRemovalService: @unchecked Sendable {
    private let ciContext: CIContext

    public init(ciContext: CIContext = CIContext(options: [.useSoftwareRenderer: false])) {
        self.ciContext = ciContext
    }

    public func removeBackground(from image: CGImage) async throws -> BackgroundRemovalResult {
        let context = ciContext
        return try await Task.detached(priority: .userInitiated) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
                throw BackgroundRemovalError.noSubjectDetected
            }

            let maskBuffer: CVPixelBuffer
            do {
                maskBuffer = try observation.generateScaledMaskForImage(
                    forInstances: observation.allInstances,
                    from: handler
                )
            } catch {
                throw BackgroundRemovalError.maskGenerationFailed
            }

            let inputCI = CIImage(cgImage: image)
            var maskCI = CIImage(cvPixelBuffer: maskBuffer)

            // Ensure mask extent aligns pixel-for-pixel with input image extent.
            if maskCI.extent.size != inputCI.extent.size,
               maskCI.extent.width > 0,
               maskCI.extent.height > 0 {
                let scaleX = inputCI.extent.width / maskCI.extent.width
                let scaleY = inputCI.extent.height / maskCI.extent.height
                maskCI = maskCI
                    .transformed(by: CGAffineTransform(translationX: -maskCI.extent.origin.x, y: -maskCI.extent.origin.y))
                    .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    .transformed(by: CGAffineTransform(translationX: inputCI.extent.origin.x, y: inputCI.extent.origin.y))
            }

            let blend = CIFilter.blendWithMask()
            blend.inputImage = inputCI
            blend.backgroundImage = CIImage.empty()
            blend.maskImage = maskCI

            guard let outputCI = blend.outputImage else {
                throw BackgroundRemovalError.renderingFailed
            }

            let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let cutoutCG = context.createCGImage(
                outputCI,
                from: inputCI.extent,
                format: .RGBA8,
                colorSpace: sRGB
            ) else {
                throw BackgroundRemovalError.renderingFailed
            }

            guard let maskCG = context.createCGImage(
                maskCI,
                from: inputCI.extent,
                format: .L8,
                colorSpace: CGColorSpaceCreateDeviceGray()
            ) else {
                throw BackgroundRemovalError.maskGenerationFailed
            }

            let pngData = try Self.encodeTransparentPNG(cutoutCG)
            return BackgroundRemovalResult(
                cutoutImage: cutoutCG,
                maskImage: maskCG,
                pngData: pngData,
                instanceCount: observation.allInstances.count
            )
        }.value
    }

    /// Applies an explicit mask image onto `image` producing a transparent RGBA `CGImage`.
    public func applyMask(_ maskImage: CGImage, to image: CGImage) throws -> CGImage {
        let inputCI = CIImage(cgImage: image)
        var maskCI = CIImage(cgImage: maskImage)
        if maskCI.extent.size != inputCI.extent.size,
           maskCI.extent.width > 0,
           maskCI.extent.height > 0 {
            let sx = inputCI.extent.width / maskCI.extent.width
            let sy = inputCI.extent.height / maskCI.extent.height
            maskCI = maskCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = inputCI
        blend.backgroundImage = CIImage.empty()
        blend.maskImage = maskCI

        guard let outputCI = blend.outputImage,
              let cg = ciContext.createCGImage(
                  outputCI,
                  from: inputCI.extent,
                  format: .RGBA8,
                  colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
              ) else {
            throw BackgroundRemovalError.renderingFailed
        }
        return cg
    }

    /// Builds a split-view comparison preview (left = original, right = cutout over transparency checkerboard).
    public func makeComparisonImage(
        original: CGImage,
        cutout: CGImage,
        splitFraction: CGFloat = 0.5,
        checkerSize: CGFloat = 12
    ) -> CGImage? {
        let w = original.width
        let h = original.height
        let clampedSplit = min(1.0, max(0.0, splitFraction))
        let splitX = CGFloat(w) * clampedSplit
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Right half: checkerboard + cutout
        let rightRect = CGRect(x: splitX, y: 0, width: CGFloat(w) - splitX, height: CGFloat(h))
        if rightRect.width > 0 {
            ctx.saveGState()
            ctx.clip(to: rightRect)
            drawCheckerboard(in: CGRect(x: 0, y: 0, width: w, height: h), tileSize: checkerSize, ctx: ctx)
            ctx.draw(cutout, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }

        // Left half: original
        let leftRect = CGRect(x: 0, y: 0, width: splitX, height: CGFloat(h))
        if leftRect.width > 0 {
            ctx.saveGState()
            ctx.clip(to: leftRect)
            ctx.draw(original, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }

        // Split divider line
        ctx.setStrokeColor(ColorRGBA(hex: "#0088FE").nsColor.cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: CGPoint(x: splitX, y: 0))
        ctx.addLine(to: CGPoint(x: splitX, y: CGFloat(h)))
        ctx.strokePath()

        return ctx.makeImage()
    }

    private func drawCheckerboard(in rect: CGRect, tileSize: CGFloat, ctx: CGContext) {
        ctx.setFillColor(NSColor(white: 0.96, alpha: 1.0).cgColor)
        ctx.fill(rect)
        ctx.setFillColor(NSColor(white: 0.84, alpha: 1.0).cgColor)
        let cols = Int(ceil(rect.width / tileSize))
        let rows = Int(ceil(rect.height / tileSize))
        for r in 0..<rows {
            for c in 0..<cols where (r + c) % 2 == 1 {
                ctx.fill(CGRect(x: CGFloat(c) * tileSize, y: CGFloat(r) * tileSize, width: tileSize, height: tileSize))
            }
        }
    }

    public static func encodeTransparentPNG(_ image: CGImage) throws -> Data {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw BackgroundRemovalError.pngEncodingFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw BackgroundRemovalError.pngEncodingFailed
        }
        return mutableData as Data
    }
}
