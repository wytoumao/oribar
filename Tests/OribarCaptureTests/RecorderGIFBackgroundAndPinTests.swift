import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OribarCapture
@testable import OribarCore

@Suite("Recorder, GIFEncoder, BackgroundRemoval & Pin/Shelf/Clothesline")
struct RecorderGIFBackgroundAndPinTests {
    @Test("GIFEncoder produces valid multi-frame animated GIF with configurable FPS, loop count, and downscale")
    func gifEncodingAndInspection() throws {
        let frames = TestImageFactory.makeAnimationFrames(count: 4, width: 240, height: 180)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarGIFTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let gifURL = tmpDir.appendingPathComponent("recording.gif")
        let options = GIFEncodingOptions(fps: 10, loopCount: 2, maxDimension: 120)
        _ = try GIFEncoder.encodeToFile(frames: frames, outputURL: gifURL, options: options)

        let data = try Data(contentsOf: gifURL)
        #expect(data.count > 200)

        let meta = try #require(GIFEncoder.inspect(data: data))
        #expect(meta.frameCount == 4)
        #expect(meta.pixelWidth == 120)
        #expect(meta.pixelHeight == 90)
        #expect(meta.loopCount == 2)
        #expect(abs(meta.totalDurationSeconds - 0.4) < 0.08)
    }

    @Test("VideoFrameWriter writes real playable H.264 MP4 via AVAssetWriter")
    func mp4VideoFrameWriter() async throws {
        let frames = TestImageFactory.makeAnimationFrames(count: 10, width: 320, height: 240)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarMP4Test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let mp4URL = tmpDir.appendingPathComponent("capture.mp4")
        let result = try await VideoFrameWriter.writeMP4(frames: frames, fps: 10, outputURL: mp4URL)

        #expect(result.mode == .mp4)
        #expect(result.frameCount == 10)
        #expect(FileManager.default.fileExists(atPath: mp4URL.path))

        let asset = AVURLAsset(url: mp4URL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        let duration = try await asset.load(.duration)
        #expect(duration.seconds >= 0.85)
    }

    @Test("BackgroundRemovalService extracts foreground subject mask onto transparent PNG")
    func visionBackgroundRemoval() async throws {
        let subjectImage = TestImageFactory.makeForegroundSubjectImage(size: 400)
        let service = BackgroundRemovalService()

        let result = try await service.removeBackground(from: subjectImage)
        #expect(result.instanceCount >= 1)
        #expect(result.cutoutImage.width == 400)
        #expect(result.cutoutImage.height == 400)
        #expect(result.pngData.count > 500)

        let pngRep = try #require(NSBitmapImageRep(data: result.pngData))
        #expect(pngRep.hasAlpha == true)

        // Corner background pixel should be transparent (alpha == 0)
        let cornerPixel = try #require(PixelColorSampler.sample(in: result.cutoutImage, at: CGPoint(x: 12, y: 12)))
        #expect(cornerPixel.alpha < 20)

        // Center subject pixel should be opaque (alpha > 200)
        let centerPixel = try #require(PixelColorSampler.sample(in: result.cutoutImage, at: CGPoint(x: 200, y: 200)))
        #expect(centerPixel.alpha > 200)

        let comparison = service.makeComparisonImage(original: subjectImage, cutout: result.cutoutImage, splitFraction: 0.5)
        #expect(comparison?.width == 400)
        #expect(comparison?.height == 400)
    }

    @Test("PinManager handles image/text pins, zoom, opacity, thumbnail mode, rotate, snap, and OCR")
    @MainActor
    func pinManagerWorkflow() async throws {
        let manager = PinManager()
        let img = TestImageFactory.makeTextImage(
            lines: [("Pin OCR Ready", 50)],
            width: 320,
            height: 160
        )

        let p1 = manager.pinImage(img, at: CGPoint(x: 100, y: 100), scaleFactor: 2.0)
        let p2 = manager.pinText("Pinned Note Text", at: CGPoint(x: 320, y: 100))
        #expect(manager.items.count == 2)

        // Zoom larger than 1.0x and opacity clamp
        manager.setZoom(id: p1.id, scale: 2.5)
        #expect(manager.item(for: p1.id)?.frame.width == 400)
        manager.setOpacity(id: p1.id, alpha: 0.05)
        #expect(manager.item(for: p1.id)?.opacity == 0.15)

        // Thumbnail toggle (S) and restore
        let beforeThumb = manager.item(for: p1.id)?.frame
        manager.toggleThumbnailMode(id: p1.id)
        #expect(manager.item(for: p1.id)?.isThumbnailMode == true)
        #expect(manager.item(for: p1.id)?.frame.size == manager.thumbnailSize)
        manager.toggleThumbnailMode(id: p1.id)
        #expect(manager.item(for: p1.id)?.isThumbnailMode == false)
        #expect(manager.item(for: p1.id)?.frame == beforeThumb)

        // Rotate clockwise swaps width & height
        let preRotate = try #require(manager.item(for: p1.id)?.frame)
        manager.rotateClockwise(id: p1.id)
        let postRotate = try #require(manager.item(for: p1.id)?.frame)
        #expect(abs(postRotate.width - preRotate.height) < 0.5)
        #expect(abs(postRotate.height - preRotate.width) < 0.5)

        // Edge snap alignment against p1's minY/maxX
        let p1Frame = try #require(manager.item(for: p1.id)?.frame)
        manager.move(id: p2.id, toOrigin: CGPoint(x: p1Frame.maxX + 4, y: p1Frame.minY - 3), snapThreshold: 8)
        let snappedP2 = try #require(manager.item(for: p2.id)?.frame)
        #expect(abs(snappedP2.minX - p1Frame.maxX) < 0.5)
        #expect(abs(snappedP2.minY - p1Frame.minY) < 0.5)
        #expect(!manager.activeSnapGuides.isEmpty)

        // Hide all / Show all
        manager.hideAll()
        #expect(manager.items.allSatisfy { $0.isHidden })
        manager.showAll()
        #expect(manager.items.allSatisfy { !$0.isHidden })

        // OCR on pinned image
        let ocrResult = try await manager.recognizeOCR(for: p1.id)
        #expect(ocrResult?.fullText.contains("Pin") == true)
    }

    @Test("ClotheslineManager and DragShelfManager manage items, staging files, and modes")
    @MainActor
    func clotheslineAndDragShelfWorkflow() async throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarShelfTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let img = TestImageFactory.makeQuadrantColorImage(width: 160, height: 120)

        let clothesline = ClotheslineManager(
            ropeStyle: .christmasLights,
            stagingDirectory: tmpRoot.appendingPathComponent("clothesline", isDirectory: true)
        )
        let hung = try clothesline.hangImage(img, title: "Shot 1")
        #expect(clothesline.items.count == 1)
        let dragURL = try #require(clothesline.prepareDragFileURL(for: hung.id))
        #expect(FileManager.default.fileExists(atPath: dragURL.path))

        let shelf = DragShelfManager(
            mode: .mini,
            stagingDirectory: tmpRoot.appendingPathComponent("shelf", isDirectory: true)
        )
        #expect(shelf.isExpanded == false)
        shelf.toggleMiniExpansion()
        #expect(shelf.isExpanded == true)

        _ = try shelf.addImage(img, title: "Captured")
        _ = try shelf.addText("Copied note")
        #expect(shelf.items.count == 2)
        #expect(shelf.pasteboardWriters().count == 2)

        shelf.clear()
        #expect(shelf.items.isEmpty)
        clothesline.clear()
        #expect(clothesline.items.isEmpty)

        // Panel controllers & ScreenRecorderService metadata/error checks
        let dragController = DragShelfPanelController(manager: shelf)
        shelf.setMode(.regular)
        #expect(dragController.resolvedPanelSize() == DragShelfPanelController.fullShelfSize)
        shelf.setMode(.mini)
        #expect(dragController.resolvedPanelSize() == DragShelfPanelController.miniTabSize)
        shelf.setMode(.off)
        #expect(dragController.resolvedPanelSize() == .zero)

        let recorder = ScreenRecorderService()
        #expect(!recorder.availablePresetSizes().isEmpty)
        await #expect(throws: ScreenRecorderError.notRecording) {
            _ = try await recorder.stopRecording()
        }
    }

    @Test func recordingConfigurationExclusionAndGIFFrameCapDefaults() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString).mp4")
        let defaults = ScreenRecordingConfiguration(outputURL: url)
        #expect(defaults.excludingWindowIDs.isEmpty)
        #expect(defaults.maxGIFFrames == 600)

        let custom = ScreenRecordingConfiguration(
            mode: .gif,
            outputURL: url,
            excludingWindowIDs: [42, 1337],
            maxGIFFrames: 120
        )
        #expect(custom.excludingWindowIDs == [42, 1337])
        #expect(custom.maxGIFFrames == 120)
        #expect(custom != defaults)

        var mutated = defaults
        mutated.excludingWindowIDs.insert(7)
        mutated.maxGIFFrames = 30
        #expect(mutated.excludingWindowIDs == [7])
        #expect(mutated.maxGIFFrames == 30)
    }

    @Test func recorderLastResultStartsNil() {
        let recorder = ScreenRecorderService()
        #expect(recorder.lastResult == nil)
    }

    @Test func recorderNotStuckAfterNotRecordingStopAndCaptureServiceAcceptsExclusions() async throws {
        let recorder = ScreenRecorderService()
        do {
            _ = try await recorder.stopRecording()
            Issue.record("Expected ScreenRecorderError.notRecording")
        } catch let err as ScreenRecorderError {
            #expect(err == .notRecording)
        }
        #expect(recorder.lastResult == nil)

        // Verify captureFullscreen signature supports excludingWindowIDs without compilation or state issues
        let captureSvc = ScreenCaptureService()
        let fn: (CGDirectDisplayID, Set<CGWindowID>) async throws -> CaptureResult = captureSvc.captureFullscreen
        _ = fn
    }
}
