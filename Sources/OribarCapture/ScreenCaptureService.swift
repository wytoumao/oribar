import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import OribarCore

// MARK: - Permissions & Errors

public struct ScreenCapturePermissionStatus: Codable, Hashable, Sendable {
    public let hasScreenRecordingAccess: Bool
    public let hasAccessibilityAccess: Bool
    public let isScreenLocked: Bool

    public init(
        hasScreenRecordingAccess: Bool,
        hasAccessibilityAccess: Bool,
        isScreenLocked: Bool
    ) {
        self.hasScreenRecordingAccess = hasScreenRecordingAccess
        self.hasAccessibilityAccess = hasAccessibilityAccess
        self.isScreenLocked = isScreenLocked
    }
}

public enum ScreenCaptureError: Error, LocalizedError, Sendable, Equatable {
    case screenRecordingPermissionDenied
    case accessibilityPermissionDenied
    case screenLocked
    case displayNotFound(CGDirectDisplayID)
    case windowNotFound(CGWindowID)
    case invalidRegion(CGRect)
    case captureFailed(String)
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionDenied:
            return "Screen Recording permission is required in System Settings > Privacy & Security."
        case .accessibilityPermissionDenied:
            return "Accessibility permission is required to inspect UI element bounds."
        case .screenLocked:
            return "Screen capture is unavailable while the macOS session is locked."
        case .displayNotFound(let id):
            return "Display \(id) could not be found."
        case .windowNotFound(let id):
            return "Window \(id) could not be found."
        case .invalidRegion(let rect):
            return "Invalid capture region: \(rect)."
        case .captureFailed(let message):
            return "Screen capture failed: \(message)"
        case .exportFailed(let message):
            return "Screenshot export failed: \(message)"
        }
    }
}

// MARK: - Window & Selection Models

public struct CapturedWindowInfo: Identifiable, Hashable, Sendable {
    public var id: CGWindowID { windowID }
    public let windowID: CGWindowID
    public let ownerName: String
    public let ownerPID: pid_t
    public let title: String
    public let bounds: CGRect
    public let layer: Int
    public let alpha: Double
    public let isOnscreen: Bool

    public init(
        windowID: CGWindowID,
        ownerName: String,
        ownerPID: pid_t,
        title: String,
        bounds: CGRect,
        layer: Int,
        alpha: Double,
        isOnscreen: Bool
    ) {
        self.windowID = windowID
        self.ownerName = ownerName
        self.ownerPID = ownerPID
        self.title = title
        self.bounds = bounds
        self.layer = layer
        self.alpha = alpha
        self.isOnscreen = isOnscreen
    }
}

public enum CaptureKind: String, Codable, Hashable, Sendable {
    case region
    case window
    case multiWindow
    case fullscreen
    case uiElement
    case scrolling
}

public struct CaptureResult: @unchecked Sendable {
    public let image: CGImage
    public let kind: CaptureKind
    public let sourceRect: CGRect
    public let displayID: CGDirectDisplayID
    public let scaleFactor: CGFloat
    public let capturedAt: Date
    public let windowIDs: [CGWindowID]

    public init(
        image: CGImage,
        kind: CaptureKind,
        sourceRect: CGRect,
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        scaleFactor: CGFloat = 2.0,
        capturedAt: Date = Date(),
        windowIDs: [CGWindowID] = []
    ) {
        self.image = image
        self.kind = kind
        self.sourceRect = sourceRect
        self.displayID = displayID
        self.scaleFactor = scaleFactor
        self.capturedAt = capturedAt
        self.windowIDs = windowIDs
    }
}

/// Interactive capture selection state supporting aspect ratio lock, Space-repositioning, and `R` restore-last.
public struct SelectionRectState: Hashable, Sendable {
    public var currentRect: CGRect
    public var previousRect: CGRect?
    public var lockedAspectRatio: CGFloat?

    public init(
        currentRect: CGRect = .zero,
        previousRect: CGRect? = nil,
        lockedAspectRatio: CGFloat? = nil
    ) {
        self.currentRect = currentRect
        self.previousRect = previousRect
        self.lockedAspectRatio = lockedAspectRatio
    }

    public mutating func updateSelection(from start: CGPoint, to end: CGPoint, within bounds: CGRect) {
        var dx = end.x - start.x
        var dy = end.y - start.y

        if let ratio = lockedAspectRatio, ratio > 0 {
            let absW = abs(dx)
            let absH = abs(dy)
            if absW / ratio >= absH {
                let targetH = absW / ratio
                dy = (dy >= 0 ? 1 : -1) * targetH
            } else {
                let targetW = absH * ratio
                dx = (dx >= 0 ? 1 : -1) * targetW
            }
        }

        let raw = CGRect(
            x: min(start.x, start.x + dx),
            y: min(start.y, start.y + dy),
            width: abs(dx),
            height: abs(dy)
        )
        currentRect = raw.intersection(bounds)
    }

    public mutating func moveSelection(by delta: CGSize, within bounds: CGRect) {
        guard !currentRect.isNull, !currentRect.isEmpty else { return }
        var moved = currentRect.offsetBy(dx: delta.width, dy: delta.height)
        if moved.minX < bounds.minX { moved.origin.x = bounds.minX }
        if moved.minY < bounds.minY { moved.origin.y = bounds.minY }
        if moved.maxX > bounds.maxX { moved.origin.x = bounds.maxX - moved.width }
        if moved.maxY > bounds.maxY { moved.origin.y = bounds.maxY - moved.height }
        currentRect = moved.intersection(bounds)
    }

    @discardableResult
    public mutating func restorePreviousRect() -> Bool {
        guard let previousRect, !previousRect.isEmpty else { return false }
        currentRect = previousRect
        return true
    }

    public mutating func commitCurrentRect() {
        guard !currentRect.isEmpty else { return }
        previousRect = currentRect
    }
}

// MARK: - Pixel Magnifier Color Sampler

public enum ColorCopyFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case hex
    case rgb
    case hsl
    case swift

    public var nextFormat: ColorCopyFormat {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .hex }
        return all[(idx + 1) % all.count]
    }
}

public struct SampledPixelColor: Codable, Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public let alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    public var hexWithAlphaString: String {
        String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
    }

    public var rgbString: String {
        if alpha < 255 {
            let a = String(format: "%.2f", Double(alpha) / 255.0)
            return "rgba(\(red), \(green), \(blue), \(a))"
        }
        return "rgb(\(red), \(green), \(blue))"
    }

    public var hslComponents: (h: Int, s: Int, l: Int) {
        let r = Double(red) / 255.0
        let g = Double(green) / 255.0
        let b = Double(blue) / 255.0
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0

        var h = 0.0
        var s = 0.0
        if delta > 0.00001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        return (Int(h.rounded()) % 360, Int((s * 100.0).rounded()), Int((l * 100.0).rounded()))
    }

    public var hslString: String {
        let c = hslComponents
        return "hsl(\(c.h), \(c.s)%, \(c.l)%)"
    }

    public var swiftColorString: String {
        let r = String(format: "%.3f", Double(red) / 255.0)
        let g = String(format: "%.3f", Double(green) / 255.0)
        let b = String(format: "%.3f", Double(blue) / 255.0)
        if alpha < 255 {
            let a = String(format: "%.3f", Double(alpha) / 255.0)
            return "Color(red: \(r), green: \(g), blue: \(b), opacity: \(a))"
        }
        return "Color(red: \(r), green: \(g), blue: \(b))"
    }

    public var nsColorString: String {
        let r = String(format: "%.3f", Double(red) / 255.0)
        let g = String(format: "%.3f", Double(green) / 255.0)
        let b = String(format: "%.3f", Double(blue) / 255.0)
        let a = String(format: "%.3f", Double(alpha) / 255.0)
        return "NSColor(srgbRed: \(r), green: \(g), blue: \(b), alpha: \(a))"
    }

    public var colorRGBA: ColorRGBA {
        ColorRGBA(
            red: Double(red) / 255.0,
            green: Double(green) / 255.0,
            blue: Double(blue) / 255.0,
            alpha: Double(alpha) / 255.0
        )
    }

    public func formatted(as format: ColorCopyFormat) -> String {
        switch format {
        case .hex: return hexString
        case .rgb: return rgbString
        case .hsl: return hslString
        case .swift: return swiftColorString
        }
    }
}

public enum PixelColorSampler {
    /// Samples a single pixel at top-left image coordinates `(x, y)` normalized safely to sRGB RGBA8.
    public static func sample(in image: CGImage, at point: CGPoint) -> SampledPixelColor? {
        let px = Int(point.x.rounded(.down))
        let py = Int(point.y.rounded(.down))
        guard px >= 0, py >= 0, px < image.width, py < image.height else {
            return nil
        }

        let cropRect = CGRect(x: px, y: py, width: 1, height: 1)
        guard let pixelImage = image.cropping(to: cropRect) else {
            return nil
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.draw(pixelImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        let a = pixel[3]
        if a == 0 {
            return SampledPixelColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
        if a < 255 {
            let af = Double(a) / 255.0
            let r = UInt8(min(255, max(0, Int((Double(pixel[0]) / af).rounded()))))
            let g = UInt8(min(255, max(0, Int((Double(pixel[1]) / af).rounded()))))
            let b = UInt8(min(255, max(0, Int((Double(pixel[2]) / af).rounded()))))
            return SampledPixelColor(red: r, green: g, blue: b, alpha: a)
        }
        return SampledPixelColor(red: pixel[0], green: pixel[1], blue: pixel[2], alpha: a)
    }

    /// Extracts a `(2*radius + 1)` square pixel patch around `(x, y)` for magnifier loupe rendering.
    public static func loupePatch(in image: CGImage, around point: CGPoint, radius: Int = 7) -> CGImage? {
        guard radius >= 1 else { return nil }
        let cx = Int(point.x.rounded(.down))
        let cy = Int(point.y.rounded(.down))
        let size = radius * 2 + 1
        let targetRect = CGRect(x: cx - radius, y: cy - radius, width: size, height: size)
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let intersection = targetRect.intersection(imageBounds)
        guard !intersection.isEmpty else { return nil }
        return image.cropping(to: intersection)
    }
}

// MARK: - Screenshot Exporter

public enum ScreenshotExporter {
    /// Formats Oribar custom filename template, replacing spaces with `_`.
    public static func formatFilename(
        template: String = "Oribar_{date}_{time}",
        date: Date = Date()
    ) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateStr = dateFormatter.string(from: date)

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "HH.mm.ss"
        let timeStr = timeFormatter.string(from: date)

        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)

        var resolved = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolved.isEmpty { resolved = "Oribar_{date}_{time}" }

        let replacements: [(String, String)] = [
            ("{date}", dateStr),
            ("{time}", timeStr),
            ("{timestamp}", String(Int(date.timeIntervalSince1970))),
            ("{yyyy}", String(format: "%04d", comps.year ?? 2026)),
            ("{MM}", String(format: "%02d", comps.month ?? 1)),
            ("{dd}", String(format: "%02d", comps.day ?? 1)),
            ("{HH}", String(format: "%02d", comps.hour ?? 0)),
            ("{mm}", String(format: "%02d", comps.minute ?? 0)),
            ("{ss}", String(format: "%02d", comps.second ?? 0))
        ]
        for (token, value) in replacements {
            resolved = resolved.replacingOccurrences(of: token, with: value)
        }
        resolved = resolved.replacingOccurrences(of: " ", with: "_")
        resolved = resolved.replacingOccurrences(of: "/", with: "-")
        resolved = resolved.replacingOccurrences(of: ":", with: ".")
        return resolved.isEmpty ? "Oribar_\(dateStr)_\(timeStr)" : resolved
    }

    public static func addOnePixelBorder(
        to image: CGImage,
        color: ColorRGBA = ColorRGBA(hex: "#D0D0D0")
    ) -> CGImage? {
        let w = image.width
        let h = image.height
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

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setStrokeColor(color.nsColor.cgColor)
        ctx.setLineWidth(1.0)
        ctx.stroke(CGRect(x: 0.5, y: 0.5, width: CGFloat(w) - 1.0, height: CGFloat(h) - 1.0))
        return ctx.makeImage()
    }

    public static func imageHasAlphaPixels(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            return true
        }
    }

    public static func encode(
        _ image: CGImage,
        format: ScreenshotSaveFormat = .png,
        compressionQuality: Double = 0.9,
        addBorder: Bool = false
    ) throws -> (data: Data, fileExtension: String) {
        let source = addBorder ? (addOnePixelBorder(to: image) ?? image) : image
        let clampedQuality = min(1.0, max(0.05, compressionQuality))

        let effectiveFormat: ScreenshotSaveFormat
        if format == .auto {
            effectiveFormat = imageHasAlphaPixels(source) ? .png : .jpg
        } else {
            effectiveFormat = format
        }

        let utType: UTType
        let fileExt: String
        switch effectiveFormat {
        case .png, .auto:
            utType = .png
            fileExt = "png"
        case .jpg:
            utType = .jpeg
            fileExt = "jpg"
        case .tiff:
            utType = .tiff
            fileExt = "tiff"
        case .heic:
            utType = .heic
            fileExt = "heic"
        case .webp:
            utType = .webP
            fileExt = "webp"
        }

        let mutableData = NSMutableData()
        if let destination = CGImageDestinationCreateWithData(mutableData, utType.identifier as CFString, 1, nil) {
            var props: [CFString: Any] = [:]
            if effectiveFormat == .jpg || effectiveFormat == .heic || effectiveFormat == .webp {
                props[kCGImageDestinationLossyCompressionQuality] = clampedQuality
            }
            CGImageDestinationAddImage(destination, source, props as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                return (mutableData as Data, fileExt)
            }
        }

        // Graceful fallback if system ImageIO lacks a WebP encoder on this OS version.
        if effectiveFormat == .webp {
            if let fallbackDest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(fallbackDest, source, nil)
                if CGImageDestinationFinalize(fallbackDest) {
                    return (mutableData as Data, "png")
                }
            }
        }

        throw ScreenCaptureError.exportFailed("Unable to encode screenshot as \(fileExt.uppercased()).")
    }

    @discardableResult
    public static func save(
        _ image: CGImage,
        toDirectory directory: URL,
        filenameTemplate: String = "Oribar_{date}_{time}",
        format: ScreenshotSaveFormat = .png,
        compressionQuality: Double = 0.9,
        addBorder: Bool = false,
        date: Date = Date()
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoded = try encode(
            image,
            format: format,
            compressionQuality: compressionQuality,
            addBorder: addBorder
        )
        let baseName = formatFilename(template: filenameTemplate, date: date)
        var targetURL = directory.appendingPathComponent("\(baseName).\(encoded.fileExtension)")
        var suffix = 1
        while FileManager.default.fileExists(atPath: targetURL.path) {
            targetURL = directory.appendingPathComponent("\(baseName)_\(suffix).\(encoded.fileExtension)")
            suffix += 1
        }
        try encoded.data.write(to: targetURL, options: .atomic)
        return targetURL
    }
}

// MARK: - ScreenCaptureService

public final class ScreenCaptureService: @unchecked Sendable {
    public init() {}

    // MARK: Permissions

    public func checkPermissions() -> ScreenCapturePermissionStatus {
        let screenAccess = CGPreflightScreenCaptureAccess()
        let axAccess = AXIsProcessTrusted()
        let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any]
        let lockedNumber = sessionDict?["CGSSessionScreenIsLocked"] as? NSNumber
        let isLocked = lockedNumber?.boolValue ?? false
        return ScreenCapturePermissionStatus(
            hasScreenRecordingAccess: screenAccess,
            hasAccessibilityAccess: axAccess,
            isScreenLocked: isLocked
        )
    }

    @discardableResult
    public func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    // MARK: Window & UI Element Detection

    public func detectWindows(
        onScreenOnly: Bool = true,
        excludeDesktopElements: Bool = true,
        minimumSize: CGSize = CGSize(width: 20, height: 20)
    ) -> [CapturedWindowInfo] {
        var options: CGWindowListOption = []
        if onScreenOnly { options.insert(.optionOnScreenOnly) }
        if excludeDesktopElements { options.insert(.excludeDesktopElements) }

        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var results: [CapturedWindowInfo] = []
        results.reserveCapacity(rawList.count)

        for entry in rawList {
            guard let wid = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            guard bounds.width >= minimumSize.width, bounds.height >= minimumSize.height else {
                continue
            }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let ownerPID = pid_t((entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
            let title = (entry[kCGWindowName as String] as? String) ?? ""
            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            let isOnscreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true

            guard alpha > 0.0 else { continue }

            results.append(
                CapturedWindowInfo(
                    windowID: CGWindowID(wid),
                    ownerName: ownerName,
                    ownerPID: ownerPID,
                    title: title,
                    bounds: bounds,
                    layer: layer,
                    alpha: alpha,
                    isOnscreen: isOnscreen
                )
            )
        }
        return results
    }

    public func windowAt(
        point: CGPoint,
        windows: [CapturedWindowInfo]? = nil,
        excludingPIDs: Set<pid_t> = []
    ) -> CapturedWindowInfo? {
        let list = windows ?? detectWindows()
        // CGWindowListCopyWindowInfo is ordered front-to-back.
        return list.first { win in
            !excludingPIDs.contains(win.ownerPID) &&
            win.isOnscreen &&
            win.bounds.contains(point)
        }
    }

    public func unionBounds(for windows: [CapturedWindowInfo]) -> CGRect {
        guard let first = windows.first else { return .zero }
        return windows.dropFirst().reduce(first.bounds) { partial, win in
            partial.union(win.bounds)
        }
    }

    /// Inspects Accessibility hierarchy at `screenPoint` when Accessibility permission is granted.
    public func detectUIElementFrame(at screenPoint: CGPoint) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(screenPoint.x),
            Float(screenPoint.y),
            &elementRef
        )
        guard err == .success, let element = elementRef else {
            return nil
        }

        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posAX = posValue,
              let sizeAX = sizeValue,
              CFGetTypeID(posAX) == AXValueGetTypeID(),
              CFGetTypeID(sizeAX) == AXValueGetTypeID() else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        let okPos = AXValueGetValue(posAX as! AXValue, .cgPoint, &origin)
        let okSize = AXValueGetValue(sizeAX as! AXValue, .cgSize, &size)
        guard okPos, okSize, size.width > 1, size.height > 1 else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    // MARK: Fullscreen, Region & Window Capture (ScreenCaptureKit + CoreGraphics Fallback)

    public func captureFullscreen(
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        excludingWindowIDs: Set<CGWindowID> = []
    ) async throws -> CaptureResult {
        let status = checkPermissions()
        let displayBounds = CGDisplayBounds(displayID)
        let scale = resolveScaleFactor(for: displayID)

        if let scImage = try await captureViaScreenCaptureKit(
            displayID: displayID,
            sourceRect: nil,
            scale: scale,
            excludingWindowIDs: excludingWindowIDs
        ) {
            return CaptureResult(
                image: scImage,
                kind: .fullscreen,
                sourceRect: displayBounds,
                displayID: displayID,
                scaleFactor: scale
            )
        }

        if let cgImage = CGDisplayCreateImage(displayID) {
            return CaptureResult(
                image: cgImage,
                kind: .fullscreen,
                sourceRect: displayBounds,
                displayID: displayID,
                scaleFactor: CGFloat(cgImage.width) / max(1, displayBounds.width)
            )
        }

        if !status.hasScreenRecordingAccess {
            throw ScreenCaptureError.screenRecordingPermissionDenied
        }
        if status.isScreenLocked {
            throw ScreenCaptureError.screenLocked
        }
        throw ScreenCaptureError.displayNotFound(displayID)
    }

    public func captureRegion(
        _ rect: CGRect,
        displayID: CGDirectDisplayID = CGMainDisplayID()
    ) async throws -> CaptureResult {
        let standardized = rect.standardized
        guard standardized.width >= 1, standardized.height >= 1 else {
            throw ScreenCaptureError.invalidRegion(rect)
        }

        let displayBounds = CGDisplayBounds(displayID)
        let clipped = standardized.intersection(displayBounds)
        guard !clipped.isEmpty, clipped.width >= 1, clipped.height >= 1 else {
            throw ScreenCaptureError.invalidRegion(rect)
        }

        let localRect = CGRect(
            x: clipped.minX - displayBounds.minX,
            y: clipped.minY - displayBounds.minY,
            width: clipped.width,
            height: clipped.height
        )
        let scale = resolveScaleFactor(for: displayID)

        if let scImage = try await captureViaScreenCaptureKit(displayID: displayID, sourceRect: localRect, scale: scale) {
            return CaptureResult(
                image: scImage,
                kind: .region,
                sourceRect: clipped,
                displayID: displayID,
                scaleFactor: scale
            )
        }

        let full = try await captureFullscreen(displayID: displayID)
        let pixelScaleX = CGFloat(full.image.width) / max(1, displayBounds.width)
        let pixelScaleY = CGFloat(full.image.height) / max(1, displayBounds.height)
        let pixelRect = CGRect(
            x: (localRect.minX * pixelScaleX).rounded(),
            y: (localRect.minY * pixelScaleY).rounded(),
            width: max(1, (localRect.width * pixelScaleX).rounded()),
            height: max(1, (localRect.height * pixelScaleY).rounded())
        )
        guard let cropped = full.image.cropping(to: pixelRect) else {
            throw ScreenCaptureError.captureFailed("Failed to crop region from fullscreen image.")
        }
        return CaptureResult(
            image: cropped,
            kind: .region,
            sourceRect: clipped,
            displayID: displayID,
            scaleFactor: pixelScaleX
        )
    }

    public func captureWindow(windowID: CGWindowID) async throws -> CaptureResult {
        let status = checkPermissions()

        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let scWindow = content.windows.first(where: { $0.windowID == windowID }) {
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            let scale = resolveScaleFactor(for: CGMainDisplayID())
            config.width = max(1, Int((scWindow.frame.width * scale).rounded()))
            config.height = max(1, Int((scWindow.frame.height * scale).rounded()))
            config.showsCursor = false

            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                return CaptureResult(
                    image: image,
                    kind: .window,
                    sourceRect: scWindow.frame,
                    displayID: CGMainDisplayID(),
                    scaleFactor: scale,
                    windowIDs: [windowID]
                )
            }
        }

        let windows = detectWindows(onScreenOnly: false, excludeDesktopElements: false)
        guard let info = windows.first(where: { $0.windowID == windowID }) else {
            throw ScreenCaptureError.windowNotFound(windowID)
        }

        if let cgImage = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            windowID,
            [.boundsIgnoreFraming, .bestResolution]
        ) {
            return CaptureResult(
                image: cgImage,
                kind: .window,
                sourceRect: info.bounds,
                displayID: CGMainDisplayID(),
                scaleFactor: CGFloat(cgImage.width) / max(1, info.bounds.width),
                windowIDs: [windowID]
            )
        }

        if !status.hasScreenRecordingAccess {
            throw ScreenCaptureError.screenRecordingPermissionDenied
        }
        if status.isScreenLocked {
            throw ScreenCaptureError.screenLocked
        }
        throw ScreenCaptureError.windowNotFound(windowID)
    }

    public func captureMultipleWindows(windowIDs: [CGWindowID]) async throws -> CaptureResult {
        guard !windowIDs.isEmpty else {
            throw ScreenCaptureError.captureFailed("No window IDs provided.")
        }
        if windowIDs.count == 1, let first = windowIDs.first {
            return try await captureWindow(windowID: first)
        }

        let allWindows = detectWindows(onScreenOnly: false, excludeDesktopElements: false)
        let selected = allWindows.filter { windowIDs.contains($0.windowID) }
        guard !selected.isEmpty else {
            throw ScreenCaptureError.windowNotFound(windowIDs[0])
        }
        let bounds = unionBounds(for: selected)

        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let display = content.displays.first {
            let included = content.windows.filter { windowIDs.contains($0.windowID) }
            if !included.isEmpty {
                let filter = SCContentFilter(display: display, including: included)
                let config = SCStreamConfiguration()
                let scale = resolveScaleFactor(for: display.displayID)
                config.sourceRect = bounds
                config.width = max(1, Int((bounds.width * scale).rounded()))
                config.height = max(1, Int((bounds.height * scale).rounded()))
                config.showsCursor = false
                if let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                    return CaptureResult(
                        image: img,
                        kind: .multiWindow,
                        sourceRect: bounds,
                        displayID: display.displayID,
                        scaleFactor: scale,
                        windowIDs: windowIDs
                    )
                }
            }
        }

        let regionResult = try await captureRegion(bounds)
        return CaptureResult(
            image: regionResult.image,
            kind: .multiWindow,
            sourceRect: bounds,
            displayID: regionResult.displayID,
            scaleFactor: regionResult.scaleFactor,
            windowIDs: windowIDs
        )
    }

    public func captureAfterDelay(
        seconds: TimeInterval,
        action: @Sendable () async throws -> CaptureResult
    ) async throws -> CaptureResult {
        if seconds > 0 {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        return try await action()
    }

    // MARK: Private Helpers

    private func captureViaScreenCaptureKit(
        displayID: CGDirectDisplayID,
        sourceRect: CGRect?,
        scale: CGFloat,
        excludingWindowIDs: Set<CGWindowID> = []
    ) async throws -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return nil
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            return nil
        }

        let excludedWindows = excludingWindowIDs.isEmpty
            ? []
            : content.windows.filter { excludingWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        if let sourceRect {
            config.sourceRect = sourceRect
            config.width = max(1, Int((sourceRect.width * scale).rounded()))
            config.height = max(1, Int((sourceRect.height * scale).rounded()))
        } else {
            config.width = max(1, Int((CGFloat(display.width) * scale).rounded()))
            config.height = max(1, Int((CGFloat(display.height) * scale).rounded()))
        }

        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func resolveScaleFactor(for displayID: CGDirectDisplayID) -> CGFloat {
        if let mode = CGDisplayCopyDisplayMode(displayID) {
            let pointWidth = max(1, mode.width)
            let pixelWidth = max(1, mode.pixelWidth)
            let scale = CGFloat(pixelWidth) / CGFloat(pointWidth)
            if scale >= 1.0 { return scale }
        }
        return 2.0
    }
}
