import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - GIF Models & Errors

public struct GIFFrame: @unchecked Sendable {
    public let image: CGImage
    public let delaySeconds: Double

    public init(image: CGImage, delaySeconds: Double) {
        self.image = image
        self.delaySeconds = max(0.01, delaySeconds)
    }
}

public struct GIFEncodingOptions: Codable, Hashable, Sendable {
    public var fps: Double
    public var loopCount: Int
    public var maxDimension: Int?

    public static let `default` = GIFEncodingOptions()

    public init(
        fps: Double = 12.0,
        loopCount: Int = 0,
        maxDimension: Int? = nil
    ) {
        self.fps = min(60.0, max(1.0, fps))
        self.loopCount = max(0, loopCount)
        self.maxDimension = maxDimension.map { max(16, $0) }
    }
}

public struct GIFMetadata: Codable, Hashable, Sendable {
    public let frameCount: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let loopCount: Int
    public let totalDurationSeconds: Double

    public init(
        frameCount: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        loopCount: Int,
        totalDurationSeconds: Double
    ) {
        self.frameCount = frameCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.loopCount = loopCount
        self.totalDurationSeconds = totalDurationSeconds
    }
}

public enum GIFEncoderError: Error, LocalizedError, Sendable, Equatable {
    case emptyFrames
    case destinationCreationFailed
    case finalizationFailed

    public var errorDescription: String? {
        switch self {
        case .emptyFrames:
            return "Cannot encode an animated GIF with zero frames."
        case .destinationCreationFailed:
            return "Failed to initialize ImageIO GIF destination."
        case .finalizationFailed:
            return "Failed to finalize animated GIF stream."
        }
    }
}

// MARK: - GIFEncoder (ImageIO CGImageDestination + UTType.gif)

public enum GIFEncoder {
    public static func encode(
        frames: [CGImage],
        options: GIFEncodingOptions = .default
    ) throws -> Data {
        let frameDelay = 1.0 / options.fps
        let gifFrames = frames.map { GIFFrame(image: $0, delaySeconds: frameDelay) }
        return try encode(
            gifFrames: gifFrames,
            loopCount: options.loopCount,
            maxDimension: options.maxDimension
        )
    }

    public static func encode(
        gifFrames: [GIFFrame],
        loopCount: Int = 0,
        maxDimension: Int? = nil
    ) throws -> Data {
        guard !gifFrames.isEmpty else {
            throw GIFEncoderError.emptyFrames
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.gif.identifier as CFString,
            gifFrames.count,
            nil
        ) else {
            throw GIFEncoderError.destinationCreationFailed
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: max(0, loopCount),
                kCGImagePropertyGIFHasGlobalColorMap: true
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        for frame in gifFrames {
            let preparedImage: CGImage
            if let maxDim = maxDimension {
                preparedImage = downscaleIfNeeded(frame.image, maxDimension: maxDim)
            } else {
                preparedImage = frame.image
            }

            let delay = max(0.01, frame.delaySeconds)
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay
                ]
            ]
            CGImageDestinationAddImage(destination, preparedImage, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw GIFEncoderError.finalizationFailed
        }
        return mutableData as Data
    }

    @discardableResult
    public static func encodeToFile(
        frames: [CGImage],
        outputURL: URL,
        options: GIFEncodingOptions = .default
    ) throws -> URL {
        let data = try encode(frames: frames, options: options)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: outputURL, options: .atomic)
        return outputURL
    }

    /// Reads back GIF metadata from encoded bytes via `CGImageSource`.
    public static func inspect(data: Data) -> GIFMetadata? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        let containerProps = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any]) ?? [:]
        let gifContainer = (containerProps[kCGImagePropertyGIFDictionary] as? [CFString: Any]) ?? [:]
        let loopCount = (gifContainer[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue ?? 0

        var width = 0
        var height = 0
        var totalDuration = 0.0

        for idx in 0..<count {
            guard let frameProps = CGImageSourceCopyPropertiesAtIndex(source, idx, nil) as? [CFString: Any] else {
                continue
            }
            if idx == 0 {
                width = (frameProps[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                height = (frameProps[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            }
            let gifFrame = (frameProps[kCGImagePropertyGIFDictionary] as? [CFString: Any]) ?? [:]
            let unclamped = (gifFrame[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
            let clamped = (gifFrame[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
            totalDuration += (unclamped ?? clamped ?? 0.1)
        }

        return GIFMetadata(
            frameCount: count,
            pixelWidth: width,
            pixelHeight: height,
            loopCount: loopCount,
            totalDurationSeconds: totalDuration
        )
    }

    private static func downscaleIfNeeded(_ image: CGImage, maxDimension: Int) -> CGImage {
        let w = image.width
        let h = image.height
        let longest = max(w, h)
        guard longest > maxDimension, maxDimension >= 16 else { return image }

        let ratio = CGFloat(maxDimension) / CGFloat(longest)
        let newW = max(1, Int((CGFloat(w) * ratio).rounded()))
        let newH = max(1, Int((CGFloat(h) * ratio).rounded()))

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage() ?? image
    }
}
