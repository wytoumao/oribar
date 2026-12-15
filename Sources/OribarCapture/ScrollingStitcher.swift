import CoreGraphics
import Foundation

// MARK: - Scrolling Stitcher Models & Errors

public enum ScrollingDirection: String, Codable, Hashable, Sendable, CaseIterable {
    case vertical
    case horizontal
}

public struct ScrollingStitchOptions: Codable, Hashable, Sendable {
    public var minimumOverlapPixels: Int
    public var maximumNormalizedMAE: Double
    public var featherPixels: Int
    public var detectStickyHeader: Bool
    public var skipDuplicateFrames: Bool

    public static let `default` = ScrollingStitchOptions()

    public init(
        minimumOverlapPixels: Int = 24,
        maximumNormalizedMAE: Double = 0.08,
        featherPixels: Int = 4,
        detectStickyHeader: Bool = false,
        skipDuplicateFrames: Bool = true
    ) {
        self.minimumOverlapPixels = max(4, minimumOverlapPixels)
        self.maximumNormalizedMAE = maximumNormalizedMAE
        self.featherPixels = max(0, featherPixels)
        self.detectStickyHeader = detectStickyHeader
        self.skipDuplicateFrames = skipDuplicateFrames
    }
}

public struct ScrollingFrameOverlapRecord: Hashable, Sendable {
    public let frameIndex: Int
    public let overlapPixels: Int
    public let appendedPixels: Int
    public let stickyHeaderPixels: Int
    public let normalizedMAE: Double
    public let skippedDuplicate: Bool

    public init(
        frameIndex: Int,
        overlapPixels: Int,
        appendedPixels: Int,
        stickyHeaderPixels: Int = 0,
        normalizedMAE: Double,
        skippedDuplicate: Bool
    ) {
        self.frameIndex = frameIndex
        self.overlapPixels = overlapPixels
        self.appendedPixels = appendedPixels
        self.stickyHeaderPixels = stickyHeaderPixels
        self.normalizedMAE = normalizedMAE
        self.skippedDuplicate = skippedDuplicate
    }
}

public struct ScrollingStitchResult: @unchecked Sendable {
    public let image: CGImage
    public let direction: ScrollingDirection
    public let frameCount: Int
    public let mergedFrameCount: Int
    public let records: [ScrollingFrameOverlapRecord]

    public init(
        image: CGImage,
        direction: ScrollingDirection,
        frameCount: Int,
        mergedFrameCount: Int,
        records: [ScrollingFrameOverlapRecord]
    ) {
        self.image = image
        self.direction = direction
        self.frameCount = frameCount
        self.mergedFrameCount = mergedFrameCount
        self.records = records
    }
}

public enum ScrollingStitchError: Error, LocalizedError, Sendable, Equatable {
    case noFramesProvided
    case pixelBufferCreationFailed
    case noOverlapFound(frameIndex: Int, bestMAE: Double)
    case incompatibleDimensions(expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .noFramesProvided:
            return "Cannot stitch zero frames."
        case .pixelBufferCreationFailed:
            return "Failed to allocate RGBA pixel buffer for scrolling screenshot."
        case .noOverlapFound(let idx, let mae):
            return String(format: "No matching overlap found for frame %d (best MAE=%.4f).", idx, mae)
        case .incompatibleDimensions(let expected, let actual):
            return "Frame dimension \(actual) does not match canvas dimension \(expected)."
        }
    }
}

// MARK: - ScrollingStitcher

/// Performs overlap registration and seamless frame stitching for vertical and horizontal scrolling captures.
public final class ScrollingStitcher: @unchecked Sendable {
    private let direction: ScrollingDirection
    private let options: ScrollingStitchOptions
    private var canvasBuffer: RGBABuffer?
    private var records: [ScrollingFrameOverlapRecord] = []
    private var totalFrames = 0
    private var mergedFrames = 0

    public init(
        direction: ScrollingDirection = .vertical,
        options: ScrollingStitchOptions = .default
    ) {
        self.direction = direction
        self.options = options
    }

    public var currentImage: CGImage? {
        canvasBuffer?.makeCGImage()
    }

    /// Appends a single scrolled frame to the active stitch session.
    @discardableResult
    public func appendFrame(_ frame: CGImage) throws -> ScrollingFrameOverlapRecord {
        let frameIndex = totalFrames
        totalFrames += 1

        guard var nextBuf = RGBABuffer(cgImage: frame) else {
            throw ScrollingStitchError.pixelBufferCreationFailed
        }

        if direction == .horizontal {
            nextBuf = nextBuf.transposed()
        }

        guard let existing = canvasBuffer else {
            canvasBuffer = nextBuf
            mergedFrames = 1
            let initial = ScrollingFrameOverlapRecord(
                frameIndex: frameIndex,
                overlapPixels: 0,
                appendedPixels: nextBuf.height,
                normalizedMAE: 0,
                skippedDuplicate: false
            )
            records.append(initial)
            return initial
        }

        guard existing.width == nextBuf.width else {
            throw ScrollingStitchError.incompatibleDimensions(expected: existing.width, actual: nextBuf.width)
        }

        let result = try mergeVertical(existing: existing, next: nextBuf, frameIndex: frameIndex)
        canvasBuffer = result.merged
        if !result.record.skippedDuplicate {
            mergedFrames += 1
        }
        records.append(result.record)
        return result.record
    }

    public func finalize() throws -> ScrollingStitchResult {
        guard let canvasBuffer, let cgImage = canvasBuffer.makeCGImage() else {
            throw ScrollingStitchError.noFramesProvided
        }
        let finalImage: CGImage
        if direction == .horizontal {
            guard let transposedBack = canvasBuffer.transposed().makeCGImage() else {
                throw ScrollingStitchError.pixelBufferCreationFailed
            }
            finalImage = transposedBack
        } else {
            finalImage = cgImage
        }

        return ScrollingStitchResult(
            image: finalImage,
            direction: direction,
            frameCount: totalFrames,
            mergedFrameCount: mergedFrames,
            records: records
        )
    }

    /// Convenience one-shot batch stitching across an array of ordered frames.
    public static func stitch(
        frames: [CGImage],
        direction: ScrollingDirection = .vertical,
        options: ScrollingStitchOptions = .default
    ) throws -> ScrollingStitchResult {
        guard !frames.isEmpty else {
            throw ScrollingStitchError.noFramesProvided
        }
        let stitcher = ScrollingStitcher(direction: direction, options: options)
        for frame in frames {
            _ = try stitcher.appendFrame(frame)
        }
        return try stitcher.finalize()
    }

    // MARK: Overlap Registration & Seamless Merge

    private func mergeVertical(
        existing: RGBABuffer,
        next: RGBABuffer,
        frameIndex: Int
    ) throws -> (merged: RGBABuffer, record: ScrollingFrameOverlapRecord) {
        let minOverlap = min(options.minimumOverlapPixels, min(existing.height, next.height) - 1)
        let tailHeight = min(existing.height, next.height)
        let tailStartRow = existing.height - tailHeight

        // 1. Check for identical tail vs next frame (reached end of scroll).
        if options.skipDuplicateFrames, existing.height >= next.height {
            let dupMAE = meanAbsoluteError(
                bufA: existing,
                startRowA: existing.height - next.height,
                bufB: next,
                startRowB: 0,
                rowCount: next.height
            )
            if dupMAE < 0.004 {
                return (
                    existing,
                    ScrollingFrameOverlapRecord(
                        frameIndex: frameIndex,
                        overlapPixels: next.height,
                        appendedPixels: 0,
                        normalizedMAE: dupMAE,
                        skippedDuplicate: true
                    )
                )
            }
        }

        // 2. Optional sticky-header detection (matches identical non-blank header rows when body differs).
        var stickyHeaderRows = 0
        if options.detectStickyHeader {
            stickyHeaderRows = detectStickyHeaderHeight(existing: existing, next: next)
        }

        let maxSearchOverlap = min(tailHeight, next.height - stickyHeaderRows) - 1
        let effectiveMinOverlap = max(4, min(minOverlap, maxSearchOverlap))
        guard maxSearchOverlap >= effectiveMinOverlap else {
            throw ScrollingStitchError.noOverlapFound(frameIndex: frameIndex, bestMAE: 1.0)
        }

        // 3. Pass 1: Fast horizontal-binned signature sweep across candidate overlaps.
        let tailSignatures = existing.rowSignatures(startRow: tailStartRow, rowCount: tailHeight)
        let nextSignatures = next.rowSignatures(startRow: stickyHeaderRows, rowCount: next.height - stickyHeaderRows)
        let nextBodyHeight = next.height - stickyHeaderRows

        struct Candidate {
            let bodyOverlap: Int
            let coarseMAE: Double
        }

        var candidates: [Candidate] = []
        candidates.reserveCapacity(maxSearchOverlap - effectiveMinOverlap + 1)

        for bodyOverlap in stride(from: maxSearchOverlap, through: effectiveMinOverlap, by: -1) {
            let tailOffset = tailHeight - bodyOverlap
            let coarseMAE = signatureMAE(
                sigA: tailSignatures,
                offsetA: tailOffset,
                sigB: nextSignatures,
                offsetB: 0,
                rowCount: bodyOverlap
            )
            candidates.append(Candidate(bodyOverlap: bodyOverlap, coarseMAE: coarseMAE))
        }

        candidates.sort {
            if abs($0.coarseMAE - $1.coarseMAE) < 1e-6 {
                return $0.bodyOverlap > $1.bodyOverlap
            }
            return $0.coarseMAE < $1.coarseMAE
        }

        // 4. Pass 2: Full-resolution MAE refinement around top coarse candidates.
        var candidateSet = Set<Int>()
        for top in candidates.prefix(8) {
            for delta in -2...2 {
                let ov = top.bodyOverlap + delta
                if ov >= effectiveMinOverlap && ov <= maxSearchOverlap {
                    candidateSet.insert(ov)
                }
            }
        }

        var bestOverlap = effectiveMinOverlap
        var bestMAE = Double.greatestFiniteMagnitude
        // Prefer larger overlap on near-exact ties when content contains repetitive white padding.
        for bodyOverlap in candidateSet.sorted(by: >) {
            let aStart = existing.height - bodyOverlap
            let mae = meanAbsoluteError(
                bufA: existing,
                startRowA: aStart,
                bufB: next,
                startRowB: stickyHeaderRows,
                rowCount: bodyOverlap
            )
            if mae + 0.0005 < bestMAE || (abs(mae - bestMAE) <= 0.0005 && bodyOverlap > bestOverlap) {
                bestMAE = mae
                bestOverlap = bodyOverlap
            }
        }

        guard bestMAE <= options.maximumNormalizedMAE else {
            throw ScrollingStitchError.noOverlapFound(frameIndex: frameIndex, bestMAE: bestMAE)
        }

        // 5. Composite existing + newly revealed portion of next frame with optional boundary feathering.
        let appendStartRow = stickyHeaderRows + bestOverlap
        let appendedRows = max(0, nextBodyHeight - bestOverlap)
        if appendedRows == 0 {
            return (
                existing,
                ScrollingFrameOverlapRecord(
                    frameIndex: frameIndex,
                    overlapPixels: bestOverlap,
                    appendedPixels: 0,
                    stickyHeaderPixels: stickyHeaderRows,
                    normalizedMAE: bestMAE,
                    skippedDuplicate: true
                )
            )
        }

        let newHeight = existing.height + appendedRows
        var merged = RGBABuffer(width: existing.width, height: newHeight)
        let rowBytes = existing.width * 4

        // Copy existing buffer rows
        merged.pixels.replaceSubrange(0..<(existing.height * rowBytes), with: existing.pixels)

        // Optional feathering on the last `feather` rows of the overlap boundary
        let feather = min(options.featherPixels, bestOverlap)
        if feather > 0 {
            for k in 0..<feather {
                let dstRow = existing.height - feather + k
                let srcNextRow = appendStartRow - feather + k
                let t = Double(k + 1) / Double(feather + 1)
                let invT = 1.0 - t

                let dstOffset = dstRow * rowBytes
                let nextOffset = srcNextRow * rowBytes
                for i in 0..<rowBytes {
                    let vA = Double(existing.pixels[dstOffset + i])
                    let vB = Double(next.pixels[nextOffset + i])
                    merged.pixels[dstOffset + i] = UInt8(min(255, max(0, Int((vA * invT + vB * t).rounded()))))
                }
            }
        }

        // Copy newly revealed rows directly
        let srcStartByte = appendStartRow * rowBytes
        let dstStartByte = existing.height * rowBytes
        let copyBytes = appendedRows * rowBytes
        merged.pixels.replaceSubrange(
            dstStartByte..<(dstStartByte + copyBytes),
            with: next.pixels[srcStartByte..<(srcStartByte + copyBytes)]
        )

        let record = ScrollingFrameOverlapRecord(
            frameIndex: frameIndex,
            overlapPixels: bestOverlap,
            appendedPixels: appendedRows,
            stickyHeaderPixels: stickyHeaderRows,
            normalizedMAE: bestMAE,
            skippedDuplicate: false
        )
        return (merged, record)
    }

    private func detectStickyHeaderHeight(existing: RGBABuffer, next: RGBABuffer) -> Int {
        let maxHeader = min(existing.height, next.height) / 4
        guard maxHeader >= 8 else { return 0 }
        var matchedRows = 0
        var hasTexturedContent = false
        var cumulativeMAE = 0.0

        for y in 0..<maxHeader {
            let mae = rowMAE(bufA: existing, rowA: y, bufB: next, rowB: y)
            let nextRowMatches = (y + 1 < maxHeader) && (rowMAE(bufA: existing, rowA: y + 1, bufB: next, rowB: y + 1) <= 0.04)
            if mae <= 0.06 || (mae <= 0.10 && nextRowMatches) {
                matchedRows += 1
                cumulativeMAE += mae
                if existing.rowColorSpan(at: y) > 0.08 {
                    hasTexturedContent = true
                }
            } else {
                break
            }
        }
        guard hasTexturedContent, matchedRows >= 4 else { return 0 }
        let meanHeaderMAE = cumulativeMAE / Double(matchedRows)
        guard meanHeaderMAE <= 0.035 else { return 0 }

        // Confirm content below the matched header actually scrolled (differs between frames).
        let checkEnd = min(min(existing.height, next.height), matchedRows + 12)
        if checkEnd > matchedRows {
            let belowMAE = meanAbsoluteError(
                bufA: existing,
                startRowA: matchedRows,
                bufB: next,
                startRowB: matchedRows,
                rowCount: checkEnd - matchedRows
            )
            if belowMAE <= 0.02 {
                return 0
            }
        }
        return matchedRows
    }

    private func signatureMAE(
        sigA: [[UInt8]],
        offsetA: Int,
        sigB: [[UInt8]],
        offsetB: Int,
        rowCount: Int
    ) -> Double {
        guard rowCount > 0 else { return 1.0 }
        let step = max(1, rowCount / 48)
        var totalDiff: Int = 0
        var count: Int = 0
        var r = 0
        while r < rowCount {
            let a = sigA[offsetA + r]
            let b = sigB[offsetB + r]
            for i in 0..<a.count {
                totalDiff += abs(Int(a[i]) - Int(b[i]))
            }
            count += a.count
            r += step
        }
        guard count > 0 else { return 1.0 }
        return Double(totalDiff) / (Double(count) * 255.0)
    }

    private func meanAbsoluteError(
        bufA: RGBABuffer,
        startRowA: Int,
        bufB: RGBABuffer,
        startRowB: Int,
        rowCount: Int
    ) -> Double {
        guard rowCount > 0 else { return 1.0 }
        let width = min(bufA.width, bufB.width)
        let colStep = width > 800 ? 2 : 1
        let rowStep = rowCount > 400 ? 2 : 1

        var totalDiff: Int64 = 0
        var samples: Int64 = 0

        var r = 0
        while r < rowCount {
            let offA = (startRowA + r) * bufA.width * 4
            let offB = (startRowB + r) * bufB.width * 4
            var x = 0
            while x < width {
                let pA = offA + x * 4
                let pB = offB + x * 4
                totalDiff += Int64(abs(Int(bufA.pixels[pA]) - Int(bufB.pixels[pB])))
                totalDiff += Int64(abs(Int(bufA.pixels[pA + 1]) - Int(bufB.pixels[pB + 1])))
                totalDiff += Int64(abs(Int(bufA.pixels[pA + 2]) - Int(bufB.pixels[pB + 2])))
                samples += 3
                x += colStep
            }
            r += rowStep
        }

        guard samples > 0 else { return 1.0 }
        return Double(totalDiff) / (Double(samples) * 255.0)
    }

    private func rowMAE(bufA: RGBABuffer, rowA: Int, bufB: RGBABuffer, rowB: Int) -> Double {
        meanAbsoluteError(bufA: bufA, startRowA: rowA, bufB: bufB, startRowB: rowB, rowCount: 1)
    }
}

// MARK: - Normalized RGBA8 Pixel Buffer

private struct RGBABuffer {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        self.width = w
        self.height = h
        self.pixels = [UInt8](repeating: 0, count: w * h * 4)

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w * 4,
                      space: cs,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
    }

    func makeCGImage() -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    func transposed() -> RGBABuffer {
        var out = RGBABuffer(width: height, height: width)
        for y in 0..<height {
            for x in 0..<width {
                let src = (y * width + x) * 4
                let dst = (x * height + y) * 4
                out.pixels[dst] = pixels[src]
                out.pixels[dst + 1] = pixels[src + 1]
                out.pixels[dst + 2] = pixels[src + 2]
                out.pixels[dst + 3] = pixels[src + 3]
            }
        }
        return out
    }

    func rowSignatures(startRow: Int, rowCount: Int, bins: Int = 24) -> [[UInt8]] {
        let actualBins = max(4, min(bins, width))
        var result: [[UInt8]] = []
        result.reserveCapacity(rowCount)
        let rowStride = width * 4

        for r in 0..<rowCount {
            let rowBase = (startRow + r) * rowStride
            var sig = [UInt8](repeating: 0, count: actualBins * 3)
            for b in 0..<actualBins {
                let x0 = (b * width) / actualBins
                let x1 = max(x0 + 1, ((b + 1) * width) / actualBins)
                var sumR = 0
                var sumG = 0
                var sumB = 0
                let count = x1 - x0
                for x in x0..<x1 {
                    let p = rowBase + x * 4
                    sumR += Int(pixels[p])
                    sumG += Int(pixels[p + 1])
                    sumB += Int(pixels[p + 2])
                }
                sig[b * 3] = UInt8(sumR / count)
                sig[b * 3 + 1] = UInt8(sumG / count)
                sig[b * 3 + 2] = UInt8(sumB / count)
            }
            result.append(sig)
        }
        return result
    }

    func rowColorSpan(at row: Int) -> Double {
        let base = row * width * 4
        var minR = 255, maxR = 0
        var minG = 255, maxG = 0
        var minB = 255, maxB = 0
        var x = 0
        while x < width {
            let p = base + x * 4
            let r = Int(pixels[p])
            let g = Int(pixels[p + 1])
            let b = Int(pixels[p + 2])
            if r < minR { minR = r }
            if r > maxR { maxR = r }
            if g < minG { minG = g }
            if g > maxG { maxG = g }
            if b < minB { minB = b }
            if b > maxB { maxB = b }
            x += 2
        }
        let maxSpan = max(maxR - minR, max(maxG - minG, maxB - minB))
        return Double(maxSpan) / 255.0
    }
}
