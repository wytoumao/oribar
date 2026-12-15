import CoreGraphics
import Foundation
import OribarCore

/// Primary entry point and coordinator for `OribarCapture`: Screen/Window/UI-element/Scrolling Capture,
/// Annotation Engine & Beautifier, Pin to Desktop, Clothesline Mode, Drag-and-Drop Shelf,
/// Vision OCR & QR, Screenshot Translate, Screen & GIF Recording, and Vision Background Removal.
public final class OribarCaptureModule: @unchecked Sendable {
    public let captureService: ScreenCaptureService
    public let ocrService: VisionOCRService
    public let translateService: ScreenshotTranslateService
    public let backgroundRemovalService: BackgroundRemovalService
    public let recorderService: ScreenRecorderService
    public let settingsStore: SettingsStore

    public init(
        settingsStore: SettingsStore = .shared,
        translator: @escaping TextTranslator = ScreenshotTranslateService.localFallbackTranslator
    ) {
        let ocr = VisionOCRService()
        self.settingsStore = settingsStore
        self.captureService = ScreenCaptureService()
        self.ocrService = ocr
        self.translateService = ScreenshotTranslateService(ocrService: ocr, translator: translator)
        self.backgroundRemovalService = BackgroundRemovalService()
        self.recorderService = ScreenRecorderService()
    }

    /// Exports an annotated document honoring the user's configured format, compression quality, and 1px border preference.
    public func exportAnnotatedDocument(
        _ document: AnnotationDocument,
        toDirectory directory: URL,
        scale: CGFloat = 1.0
    ) throws -> URL {
        guard let rendered = AnnotationRenderer.render(document: document, scale: scale) else {
            throw ScreenCaptureError.exportFailed("Failed to render annotation document.")
        }
        let snap = settingsStore.snapshot
        return try ScreenshotExporter.save(
            rendered,
            toDirectory: directory,
            filenameTemplate: snap.screenshotFilenameTemplate,
            format: snap.screenshotFormat,
            compressionQuality: snap.screenshotCompressionQuality,
            addBorder: snap.screenshotAddBorder
        )
    }

    /// Creates a `PinManager` on the main actor.
    @MainActor
    public func makePinManager() -> PinManager {
        PinManager(ocrService: ocrService)
    }

    /// Creates a `ClotheslineManager` configured with `SettingsStore` rope style.
    @MainActor
    public func makeClotheslineManager() -> ClotheslineManager {
        ClotheslineManager(ropeStyle: settingsStore.snapshot.dragShelfRopeStyle)
    }

    /// Creates a `DragShelfManager` configured with `SettingsStore` drag shelf mode.
    @MainActor
    public func makeDragShelfManager() -> DragShelfManager {
        DragShelfManager(mode: settingsStore.snapshot.dragShelfMode)
    }
}
