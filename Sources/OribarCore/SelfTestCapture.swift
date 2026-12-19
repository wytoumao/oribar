import AppKit
import CoreGraphics
import Foundation
import SwiftUI

private struct OribarOffscreenSnapshotKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// True when rendering offscreen 2x Retina snapshots via `SelfTestImageRenderer`.
    var oribarIsOffscreenSnapshot: Bool {
        get { self[OribarOffscreenSnapshotKey.self] }
        set { self[OribarOffscreenSnapshotKey.self] = newValue }
    }
}

/// Identifiers of canonical views captured deterministically by `--self-test-capture <outputDir>`.
public enum SelfTestScreenID: String, Codable, Hashable, Sendable, CaseIterable {
    case launcherEmpty = "01_launcher_empty"
    case launcherSearch = "02_launcher_search"
    case launcherModifierHints = "03_launcher_modifier_hints"
    case launcherDockExpanded = "04_launcher_dock_expanded"
    case clipboardList = "05_clipboard_list"
    case clipboardCard = "06_clipboard_card"
    case translate = "07_translate"
    case notes = "08_notes"
    case settingsAppearance = "09_settings_appearance"
    case launcherDarkTheme = "10_launcher_dark_theme"
    case launcherGlassTheme = "11_launcher_glass_theme"
}

/// Output record produced for each captured offscreen PNG snapshot.
public struct SelfTestCaptureResult: Codable, Hashable, Sendable {
    public let screenID: SelfTestScreenID
    public let fileURL: URL
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scale: Double

    public init(
        screenID: SelfTestScreenID,
        fileURL: URL,
        pixelWidth: Int,
        pixelHeight: Int,
        scale: Double = 2.0
    ) {
        self.screenID = screenID
        self.fileURL = fileURL
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
    }
}

/// Contract implemented by `OribarUI` so `--self-test-capture` renders crisp 2x Retina PNG snapshots
/// offscreen without requiring an unlocked WindowServer display session (`CGSSessionScreenIsLocked`).
@MainActor
public protocol SelfTestCaptureProviding {
    func captureSnapshots(
        to outputDirectory: URL,
        screens: [SelfTestScreenID]
    ) async throws -> [SelfTestCaptureResult]
}

/// Shared offscreen 2x Retina PNG rasterizer for both SwiftUI views and AppKit `NSView` hierarchies.
public enum SelfTestImageRenderer {
    public enum RenderError: Error, LocalizedError {
        case bitmapCreationFailed
        case pngEncodingFailed

        public var errorDescription: String? {
            switch self {
            case .bitmapCreationFailed: return "Failed to allocate 2x Retina NSBitmapImageRep"
            case .pngEncodingFailed: return "Failed to encode rendered image as PNG"
            }
        }
    }

    /// Renders a SwiftUI view into a 2x Retina PNG on the main actor.
    @MainActor
    public static func renderSwiftUIView<V: View>(
        _ view: V,
        pointSize: CGSize,
        scale: CGFloat = 2.0,
        to fileURL: URL
    ) throws -> (pixelWidth: Int, pixelHeight: Int) {
        let sizedView = view
            .environment(\.oribarIsOffscreenSnapshot, true)
            .frame(width: pointSize.width, height: pointSize.height)
        let renderer = ImageRenderer(content: sizedView)
        renderer.scale = scale
        renderer.colorMode = .nonLinear
        renderer.proposedSize = ProposedViewSize(pointSize)

        let pixelW = max(1, Int((pointSize.width * scale).rounded()))
        let pixelH = max(1, Int((pointSize.height * scale).rounded()))
        let renderedImage: CGImage?
        if let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
           let ctx = CGContext(
               data: nil,
               width: pixelW,
               height: pixelH,
               bitsPerComponent: 8,
               bytesPerRow: pixelW * 4,
               space: colorSpace,
               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           )
        {
            ctx.scaleBy(x: scale, y: scale)
            renderer.render(rasterizationScale: scale) { _, draw in
                draw(ctx)
            }
            renderedImage = ctx.makeImage()
        } else {
            renderedImage = renderer.cgImage
        }

        guard let cgImage = renderedImage else {
            // Fallback through NSHostingView if SwiftUI view includes AppKit wrappers
            let hosting = NSHostingView(rootView: sizedView)
            hosting.frame = CGRect(origin: .zero, size: pointSize)
            hosting.layoutSubtreeIfNeeded()
            return try renderAppKitView(hosting, pointSize: pointSize, scale: scale, to: fileURL)
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw RenderError.pngEncodingFailed
        }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
        return (cgImage.width, cgImage.height)
    }

    /// Renders an AppKit `NSView` into a 2x Retina PNG completely offscreen.
    @MainActor
    public static func renderAppKitView(
        _ view: NSView,
        pointSize: CGSize,
        scale: CGFloat = 2.0,
        to fileURL: URL
    ) throws -> (pixelWidth: Int, pixelHeight: Int) {
        let pixelW = max(1, Int((pointSize.width * scale).rounded()))
        let pixelH = max(1, Int((pointSize.height * scale).rounded()))
        view.frame = CGRect(origin: .zero, size: pointSize)
        view.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw RenderError.bitmapCreationFailed
        }
        rep.size = pointSize

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            view.displayIgnoringOpacity(view.bounds, in: ctx)
        }

        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw RenderError.pngEncodingFailed
        }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
        return (pixelW, pixelH)
    }
}
