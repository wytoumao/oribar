import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OribarCapture
@testable import OribarCore

@Suite("ScreenCaptureService & ScrollingStitcher")
struct ScreenCaptureAndScrollingTests {
    @Test("Capture module initializes and reports permission diagnostics cleanly")
    func permissionsAndWindows() {
        let service = ScreenCaptureService()
        let permissions = service.checkPermissions()
        // Just verify structured reporting succeeds without crashing
        _ = permissions.hasScreenRecordingAccess
        _ = permissions.hasAccessibilityAccess
        _ = permissions.isScreenLocked

        let windows = service.detectWindows()
        for win in windows {
            #expect(win.bounds.width >= 20)
            #expect(win.bounds.height >= 20)
            #expect(win.alpha > 0)
        }
        if let first = windows.first {
            let union = service.unionBounds(for: Array(windows.prefix(2)))
            #expect(union.width >= first.bounds.width)
            #expect(union.height >= first.bounds.height)
        }
    }

    @Test("SelectionRectState supports aspect ratio lock, move reposition, and restore")
    func selectionRectStateBehavior() {
        let screenBounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        var state = SelectionRectState(lockedAspectRatio: 16.0 / 9.0)
        state.updateSelection(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 420, y: 200), within: screenBounds)

        #expect(abs((state.currentRect.width / state.currentRect.height) - (16.0 / 9.0)) < 0.02)
        state.commitCurrentRect()
        let saved = state.currentRect

        state.moveSelection(by: CGSize(width: 900, height: 50), within: screenBounds)
        #expect(state.currentRect.maxX <= screenBounds.maxX)
        #expect(state.currentRect.origin.x != saved.origin.x)

        let restored = state.restorePreviousRect()
        #expect(restored)
        #expect(state.currentRect == saved)
    }

    @Test("PixelColorSampler samples exact RGB, Hex, HSL, Swift string, and loupe patch")
    func pixelColorSamplerAccuracy() {
        let image = TestImageFactory.makeQuadrantColorImage(width: 200, height: 200)

        let topLeft = PixelColorSampler.sample(in: image, at: CGPoint(x: 20, y: 20))
        #expect(topLeft?.red == 255)
        #expect(topLeft?.green == 0)
        #expect(topLeft?.blue == 0)
        #expect(topLeft?.hexString == "#FF0000")
        #expect(topLeft?.rgbString == "rgb(255, 0, 0)")
        #expect(topLeft?.hslString == "hsl(0, 100%, 50%)")
        #expect(topLeft?.swiftColorString == "Color(red: 1.000, green: 0.000, blue: 0.000)")

        let topRight = PixelColorSampler.sample(in: image, at: CGPoint(x: 150, y: 20))
        #expect(topRight?.hexString == "#00FF00")

        let bottomLeft = PixelColorSampler.sample(in: image, at: CGPoint(x: 20, y: 150))
        #expect(bottomLeft?.hexString == "#0000FF")

        #expect(PixelColorSampler.sample(in: image, at: CGPoint(x: -1, y: 10)) == nil)
        #expect(PixelColorSampler.sample(in: image, at: CGPoint(x: 200, y: 10)) == nil)

        #expect(ColorCopyFormat.hex.nextFormat == .rgb)
        #expect(ColorCopyFormat.swift.nextFormat == .hex)

        let patch = PixelColorSampler.loupePatch(in: image, around: CGPoint(x: 100, y: 100), radius: 5)
        #expect(patch?.width == 11)
        #expect(patch?.height == 11)
    }

    @Test("ScreenshotExporter formats filenames, adds 1px border, and encodes multiple formats")
    func screenshotExporterFormats() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let formatted = ScreenshotExporter.formatFilename(template: "My Shot {date} {time}", date: fixedDate)
        #expect(!formatted.contains(" "))
        #expect(formatted.hasPrefix("My_Shot_"))

        let img = TestImageFactory.makeQuadrantColorImage(width: 120, height: 100)
        let png = try ScreenshotExporter.encode(img, format: .png, addBorder: true)
        #expect(png.fileExtension == "png")
        #expect(png.data.count > 100)

        let jpg = try ScreenshotExporter.encode(img, format: .jpg, compressionQuality: 0.85)
        #expect(jpg.fileExtension == "jpg")
        #expect(jpg.data.count > 100)

        let tiff = try ScreenshotExporter.encode(img, format: .tiff)
        #expect(tiff.fileExtension == "tiff")
        #expect(tiff.data.count > 100)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarCaptureExportTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let savedURL = try ScreenshotExporter.save(img, toDirectory: tmpDir, filenameTemplate: "Capture {date}", format: .png, date: fixedDate)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))

        // Module coordinator export honoring SettingsStore
        let settings = SettingsStore(
            userDefaults: InMemoryUserDefaults(),
            applicationSupportDirectory: tmpDir.appendingPathComponent("Support", isDirectory: true)
        )
        settings.update {
            $0.screenshotFormat = .png
            $0.screenshotAddBorder = true
        }
        let module = OribarCaptureModule(settingsStore: settings)
        let doc = AnnotationDocument(baseImage: img)
        doc.add(.rectangle(rect: CGRect(x: 10, y: 10, width: 40, height: 40)))
        let exportedURL = try module.exportAnnotatedDocument(doc, toDirectory: tmpDir, scale: 1.0)
        #expect(FileManager.default.fileExists(atPath: exportedURL.path))
    }

    @Test("ScreenCaptureService validates invalid regions and missing windows cleanly")
    func errorHandlingForInvalidTargets() async {
        let service = ScreenCaptureService()
        await #expect(throws: ScreenCaptureError.self) {
            _ = try await service.captureRegion(.zero)
        }
        await #expect(throws: ScreenCaptureError.self) {
            _ = try await service.captureWindow(windowID: 999_999_999)
        }
    }

    @Test("ScrollingStitcher preserves sticky header and feathers noisy overlapping frames")
    func scrollingStitcherStickyHeaderAndFeather() throws {
        let width = 320
        let fullHeight = 560
        let doc = TestImageFactory.makeTallScrollDocument(width: width, height: fullHeight)

        // Sticky top header (32px tall, distinct colorful bar) composited onto both frames
        func withStickyHeader(_ slice: CGImage) -> CGImage {
            TestImageFactory.makeRGBAImage(width: slice.width, height: slice.height) { ctx, size in
                ctx.draw(slice, in: CGRect(origin: .zero, size: size))
                // Sticky header at top (CG top = size.height - 32)
                ctx.setFillColor(NSColor.systemIndigo.cgColor)
                ctx.fill(CGRect(x: 0, y: size.height - 32, width: size.width, height: 32))
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x: 18, y: size.height - 22, width: 80, height: 12))
            }
        }

        let s0 = try #require(doc.cropping(to: CGRect(x: 0, y: 0, width: width, height: 280)))
        let s1 = try #require(doc.cropping(to: CGRect(x: 0, y: 180, width: width, height: 280)))
        let f0 = withStickyHeader(s0)
        let f1Raw = withStickyHeader(s1)

        // Re-encode f1Raw through JPEG to simulate slight lossy compression noise across frames
        let jpgData = try ScreenshotExporter.encode(f1Raw, format: .jpg, compressionQuality: 0.92).data
        let src = try #require(CGImageSourceCreateWithData(jpgData as CFData, nil))
        let f1 = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))

        let result = try ScrollingStitcher.stitch(
            frames: [f0, f1],
            direction: .vertical,
            options: ScrollingStitchOptions(
                minimumOverlapPixels: 24,
                maximumNormalizedMAE: 0.08,
                featherPixels: 4,
                detectStickyHeader: true
            )
        )
        #expect(result.records[1].stickyHeaderPixels >= 20)
        #expect(result.image.height > 280)
        #expect(result.image.height < 560)
    }

    @Test("ScrollingStitcher registers overlapping vertical frames and skips duplicates seamlessly")
    func scrollingStitcherVertical() throws {
        let fullWidth = 360
        let fullHeight = 720
        let groundTruth = TestImageFactory.makeTallScrollDocument(width: fullWidth, height: fullHeight)

        // Frame 0: y 0..300 (height 300)
        // Frame 1: y 180..480 (overlap 120px with Frame 0)
        // Frame 2: y 400..720 (overlap 80px with Frame 1)
        let f0 = try #require(groundTruth.cropping(to: CGRect(x: 0, y: 0, width: fullWidth, height: 300)))
        let f1 = try #require(groundTruth.cropping(to: CGRect(x: 0, y: 180, width: fullWidth, height: 300)))
        let f2 = try #require(groundTruth.cropping(to: CGRect(x: 0, y: 400, width: fullWidth, height: 320)))

        let result = try ScrollingStitcher.stitch(
            frames: [f0, f1, f1, f2], // includes duplicate frame f1
            direction: .vertical,
            options: ScrollingStitchOptions(minimumOverlapPixels: 24, featherPixels: 0)
        )

        #expect(result.image.width == fullWidth)
        #expect(result.image.height == fullHeight)
        #expect(result.frameCount == 4)
        #expect(result.mergedFrameCount == 3)
        #expect(result.records[1].overlapPixels == 120)
        #expect(result.records[2].skippedDuplicate == true)
        #expect(result.records[3].overlapPixels == 80)

        // Verify stitched image matches ground truth across seam zones and top/bottom
        for probeY in [20, 195, 299, 301, 479, 481, 695] {
            let expected = PixelColorSampler.sample(in: groundTruth, at: CGPoint(x: 50, y: probeY))
            let actual = PixelColorSampler.sample(in: result.image, at: CGPoint(x: 50, y: probeY))
            #expect(actual == expected)
        }
    }

    @Test("ScrollingStitcher registers overlapping horizontal frames")
    func scrollingStitcherHorizontal() throws {
        let fullWidth = 640
        let fullHeight = 240
        let groundTruth = TestImageFactory.makeHorizontalScrollDocument(width: fullWidth, height: fullHeight)

        let f0 = try #require(groundTruth.cropping(to: CGRect(x: 0, y: 0, width: 380, height: fullHeight)))
        let f1 = try #require(groundTruth.cropping(to: CGRect(x: 260, y: 0, width: 380, height: fullHeight))) // overlap = 120px

        let result = try ScrollingStitcher.stitch(
            frames: [f0, f1],
            direction: .horizontal,
            options: ScrollingStitchOptions(minimumOverlapPixels: 24, featherPixels: 0)
        )

        #expect(result.image.width == fullWidth)
        #expect(result.image.height == fullHeight)
        #expect(result.records[1].overlapPixels == 120)

        for probeX in [20, 270, 385, 610] {
            let expected = PixelColorSampler.sample(in: groundTruth, at: CGPoint(x: probeX, y: 180))
            let actual = PixelColorSampler.sample(in: result.image, at: CGPoint(x: probeX, y: 180))
            #expect(actual == expected)
        }
    }

    @Test("Default screenshot filename uses Oribar branding")
    func defaultScreenshotFilenameUsesOribarBranding() {
        let formatted = ScreenshotExporter.formatFilename(date: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(formatted.hasPrefix("Oribar_"))
        #expect(!formatted.contains("Recording_"))
    }
}
