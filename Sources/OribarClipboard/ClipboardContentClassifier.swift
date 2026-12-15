import AppKit
import CryptoKit
import Foundation
import OribarCore
import ImageIO
import UniformTypeIdentifiers
import Vision

public struct ParsedColor: Hashable, Sendable {
    public let normalizedHex: String
    public let rgba: ColorRGBA
    public let originalString: String
}

/// Classifies pasteboard payloads, detects hex/rgb/hsl colors & URLs, computes SHA-256 deduplication hashes,
/// generates image thumbnails + pixel metadata, and provides Vision OCR for copied images.
public enum ClipboardContentClassifier {
    public static func classify(
        payload: PasteboardPayload,
        pureTextCopyMode: Bool = false,
        timestamp: Date = Date()
    ) -> ClipboardItem? {
        guard !payload.isEmpty else { return nil }

        // 1. File URLs (skip when pureTextCopyMode is enabled unless text exists)
        if !payload.fileURLs.isEmpty && !pureTextCopyMode {
            let paths = payload.fileURLs.map(\.path)
            let utis = payload.fileURLs.map { detectUTI(for: $0) }
            let fileNamesText = payload.fileURLs.map(\.lastPathComponent).joined(separator: "\n")
            let totalBytes = payload.fileURLs.reduce(0) { sum, url in
                sum + (fileByteSize(url) ?? url.path.utf8.count)
            }
            let hash = computeHash(kind: .file, text: paths.joined(separator: "\n"), rtf: nil, html: nil, image: nil, filePaths: paths)
            return ClipboardItem(
                kind: .file,
                plainText: fileNamesText,
                fileURLs: paths,
                fileUTIs: utis,
                sourceBundleID: payload.sourceBundleID,
                sourceAppName: payload.sourceAppName,
                isFromHandoff: payload.isFromHandoff,
                createdAt: timestamp,
                updatedAt: timestamp,
                lastUsedAt: timestamp,
                characterCount: fileNamesText.count,
                lineCount: paths.count,
                byteSize: totalBytes,
                contentHash: hash
            )
        }

        // 2. Images (PNG / TIFF)
        if let rawImageData = payload.imageData, !rawImageData.isEmpty, !pureTextCopyMode {
            let normalized = normalizeImageAndThumbnail(from: rawImageData, maxThumbnailPixels: 256)
            let pngOrOriginal = normalized.pngData ?? rawImageData
            let plainLabel = payload.plainText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hash = computeHash(kind: .image, text: plainLabel, rtf: nil, html: nil, image: pngOrOriginal, filePaths: [])
            return ClipboardItem(
                kind: .image,
                plainText: plainLabel,
                imageData: pngOrOriginal,
                thumbnailData: normalized.thumbnailData,
                imagePixelWidth: normalized.width,
                imagePixelHeight: normalized.height,
                sourceBundleID: payload.sourceBundleID,
                sourceAppName: payload.sourceAppName,
                isFromHandoff: payload.isFromHandoff,
                createdAt: timestamp,
                updatedAt: timestamp,
                lastUsedAt: timestamp,
                characterCount: plainLabel.count,
                lineCount: plainLabel.isEmpty ? 0 : 1,
                byteSize: pngOrOriginal.count,
                contentHash: hash
            )
        }

        // 3. Text / Color / Web Link
        var text = payload.plainText ?? ""
        if text.isEmpty && !payload.fileURLs.isEmpty {
            text = payload.fileURLs.map(\.path).joined(separator: "\n")
        }
        guard !text.isEmpty || (!pureTextCopyMode && (payload.rtfData != nil || payload.htmlString != nil)) else {
            return nil
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let rtf = pureTextCopyMode ? nil : payload.rtfData
        let html = pureTextCopyMode ? nil : payload.htmlString

        if let color = parseColor(trimmed) {
            let hash = computeHash(kind: .color, text: color.normalizedHex, rtf: nil, html: nil, image: nil, filePaths: [])
            return ClipboardItem(
                kind: .color,
                plainText: trimmed,
                rtfData: rtf,
                htmlString: html,
                colorHex: color.normalizedHex,
                colorDisplayString: trimmed,
                sourceBundleID: payload.sourceBundleID,
                sourceAppName: payload.sourceAppName,
                isFromHandoff: payload.isFromHandoff,
                createdAt: timestamp,
                updatedAt: timestamp,
                lastUsedAt: timestamp,
                characterCount: text.count,
                lineCount: 1,
                byteSize: text.utf8.count,
                contentHash: hash
            )
        }

        if let webURL = parseWebURL(trimmed) {
            let hash = computeHash(kind: .link, text: webURL.absoluteString, rtf: nil, html: nil, image: nil, filePaths: [])
            return ClipboardItem(
                kind: .link,
                plainText: trimmed,
                rtfData: rtf,
                htmlString: html,
                webURL: webURL.absoluteString,
                sourceBundleID: payload.sourceBundleID,
                sourceAppName: payload.sourceAppName,
                isFromHandoff: payload.isFromHandoff,
                createdAt: timestamp,
                updatedAt: timestamp,
                lastUsedAt: timestamp,
                characterCount: text.count,
                lineCount: 1,
                byteSize: text.utf8.count + (rtf?.count ?? 0) + (html?.utf8.count ?? 0),
                contentHash: hash
            )
        }

        let hash = computeHash(kind: .text, text: text, rtf: rtf, html: html, image: nil, filePaths: [])
        let lineCount = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
        let totalBytes = text.utf8.count + (rtf?.count ?? 0) + (html?.utf8.count ?? 0)

        return ClipboardItem(
            kind: .text,
            plainText: text,
            rtfData: rtf,
            htmlString: html,
            sourceBundleID: payload.sourceBundleID,
            sourceAppName: payload.sourceAppName,
            isFromHandoff: payload.isFromHandoff,
            createdAt: timestamp,
            updatedAt: timestamp,
            lastUsedAt: timestamp,
            characterCount: text.count,
            lineCount: lineCount,
            byteSize: totalBytes,
            contentHash: hash
        )
    }

    public static func computeHash(
        kind: ClipboardItemKind,
        text: String,
        rtf: Data?,
        html: String?,
        image: Data?,
        filePaths: [String]
    ) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: Data([0x00]))
        hasher.update(data: Data(text.utf8))
        if let rtf {
            hasher.update(data: Data([0x01]))
            hasher.update(data: rtf)
        }
        if let html {
            hasher.update(data: Data([0x02]))
            hasher.update(data: Data(html.utf8))
        }
        if let image {
            hasher.update(data: Data([0x03]))
            hasher.update(data: image)
        }
        if !filePaths.isEmpty {
            hasher.update(data: Data([0x04]))
            hasher.update(data: Data(filePaths.joined(separator: "\0").utf8))
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func parseWebURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"),
              let url = URL(string: trimmed),
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    /// Parses `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(...)`, `rgba(...)`, `hsl(...)`, `hsla(...)`.
    public static func parseColor(_ raw: String) -> ParsedColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }

        if trimmed.hasPrefix("#") {
            let hexBody = String(trimmed.dropFirst())
            guard hexBody.allSatisfy(\.isHexDigit) else { return nil }
            switch hexBody.count {
            case 3:
                let chars = Array(hexBody)
                let expanded = chars.map { "\($0)\($0)" }.joined().uppercased()
                let normalized = "#\(expanded)"
                return ParsedColor(normalizedHex: normalized, rgba: ColorRGBA(hex: normalized), originalString: trimmed)
            case 6:
                let normalized = "#\(hexBody.uppercased())"
                return ParsedColor(normalizedHex: normalized, rgba: ColorRGBA(hex: normalized), originalString: trimmed)
            case 8:
                let normalized = "#\(hexBody.uppercased())"
                return ParsedColor(normalizedHex: normalized, rgba: ColorRGBA(hex: normalized), originalString: trimmed)
            default:
                return nil
            }
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            return parseRGBColor(lower, original: trimmed)
        }
        if lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(") {
            return parseHSLColor(lower, original: trimmed)
        }
        return nil
    }

    private static func parseRGBColor(_ lower: String, original: String) -> ParsedColor? {
        guard let open = lower.firstIndex(of: "("),
              let close = lower.lastIndex(of: ")"),
              close > open,
              lower[lower.index(after: close)...].trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        let inner = String(lower[lower.index(after: open)..<close])
        let parts = inner
            .replacingOccurrences(of: "/", with: ",")
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map { String($0) }
        guard parts.count == 3 || parts.count == 4 else { return nil }

        func parseChannel(_ token: String) -> Double? {
            if token.hasSuffix("%"), let pct = Double(token.dropLast()) {
                return max(0, min(1, pct / 100.0))
            }
            if let v = Double(token) {
                return max(0, min(1, v / 255.0))
            }
            return nil
        }

        guard let r = parseChannel(parts[0]),
              let g = parseChannel(parts[1]),
              let b = parseChannel(parts[2]) else {
            return nil
        }

        var alpha = 1.0
        if parts.count == 4 {
            if parts[3].hasSuffix("%"), let pct = Double(parts[3].dropLast()) {
                alpha = max(0, min(1, pct / 100.0))
            } else if let a = Double(parts[3]) {
                alpha = max(0, min(1, a))
            } else {
                return nil
            }
        }

        let rgba = ColorRGBA(red: r, green: g, blue: b, alpha: alpha)
        return ParsedColor(normalizedHex: formatHex(rgba: rgba), rgba: rgba, originalString: original)
    }

    private static func parseHSLColor(_ lower: String, original: String) -> ParsedColor? {
        guard let open = lower.firstIndex(of: "("),
              let close = lower.lastIndex(of: ")"),
              close > open,
              lower[lower.index(after: close)...].trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        let inner = String(lower[lower.index(after: open)..<close])
        let parts = inner
            .replacingOccurrences(of: "/", with: ",")
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map { String($0) }
        guard parts.count == 3 || parts.count == 4 else { return nil }

        let hRaw = parts[0].replacingOccurrences(of: "deg", with: "")
        guard let hDeg = Double(hRaw),
              parts[1].hasSuffix("%"), let sPct = Double(parts[1].dropLast()),
              parts[2].hasSuffix("%"), let lPct = Double(parts[2].dropLast()) else {
            return nil
        }

        var alpha = 1.0
        if parts.count == 4 {
            if parts[3].hasSuffix("%"), let pct = Double(parts[3].dropLast()) {
                alpha = max(0, min(1, pct / 100.0))
            } else if let a = Double(parts[3]) {
                alpha = max(0, min(1, a))
            } else {
                return nil
            }
        }

        let h = ((hDeg.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360.0
        let s = max(0, min(1, sPct / 100.0))
        let l = max(0, min(1, lPct / 100.0))

        let (r, g, b) = hslToRGB(h: h, s: s, l: l)
        let rgba = ColorRGBA(red: r, green: g, blue: b, alpha: alpha)
        return ParsedColor(normalizedHex: formatHex(rgba: rgba), rgba: rgba, originalString: original)
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        guard s > 0 else { return (l, l, l) }
        func hue2rgb(_ p: Double, _ q: Double, _ tRaw: Double) -> Double {
            var t = tRaw
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        return (
            hue2rgb(p, q, h + 1.0 / 3.0),
            hue2rgb(p, q, h),
            hue2rgb(p, q, h - 1.0 / 3.0)
        )
    }

    private static func formatHex(rgba: ColorRGBA) -> String {
        let r = Int((rgba.red * 255.0).rounded())
        let g = Int((rgba.green * 255.0).rounded())
        let b = Int((rgba.blue * 255.0).rounded())
        let a = Int((rgba.alpha * 255.0).rounded())
        if a < 255 {
            return String(format: "#%02X%02X%02X%02X", r, g, b, a)
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public static func normalizeImageAndThumbnail(
        from data: Data,
        maxThumbnailPixels: Int = 256
    ) -> (pngData: Data?, thumbnailData: Data?, width: Int?, height: Int?) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return (nil, nil, nil, nil)
        }

        var width: Int?
        var height: Int?
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = props[kCGImagePropertyPixelWidth] as? Int
            height = props[kCGImagePropertyPixelHeight] as? Int
        }

        var pngData: Data?
        if let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            if width == nil { width = cgImage.width }
            if height == nil { height = cgImage.height }
            pngData = encodePNG(cgImage)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxThumbnailPixels
        ]
        var thumbnailData: Data?
        if let thumbCG = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            thumbnailData = encodePNG(thumbCG)
        }

        return (pngData, thumbnailData, width, height)
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    public static func recognizeTextInImage(_ imageData: Data) async -> String? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { req, _ in
                let observations = (req.results as? [VNRecognizedTextObservation]) ?? []
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: joined.isEmpty ? nil : joined)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    private static func detectUTI(for url: URL) -> String {
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey]),
           let utType = values.contentType {
            return utType.identifier
        }
        if let utType = UTType(filenameExtension: url.pathExtension) {
            return utType.identifier
        }
        return UTType.item.identifier
    }

    private static func fileByteSize(_ url: URL) -> Int? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return nil
        }
        return size
    }
}
