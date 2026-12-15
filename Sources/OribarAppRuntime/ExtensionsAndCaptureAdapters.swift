import AppKit
import CoreGraphics
import Foundation
import OribarCapture
import OribarCore
import OribarExtensions
import OribarUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Translation Adapter

/// Connects `OribarExtensions.TranslationService` + `UsageRanker` to `OribarUI.TranslateServicing`.
public final class TranslateAdapter: TranslateServicing {
    public let translationService: TranslationService
    public let usageRanker: UsageRanker?

    public init(translationService: TranslationService, usageRanker: UsageRanker? = nil) {
        self.translationService = translationService
        self.usageRanker = usageRanker
    }

    @MainActor
    public func translate(text: String, from sourceLang: String, to targetLang: String) async -> [TranslateResultCardDTO] {
        let source = resolveLanguage(sourceLang)
        let target = resolveLanguage(targetLang)
        let req = TranslationRequest(
            text: text,
            sourceLanguage: source,
            targetLanguage: target,
            preserveMarkdown: true
        )
        let results = await translationService.translate(req, saveToHistory: true)
        try? usageRanker?.recordFeatureUsage(.translate)

        return results.map { res in
            let meta = visualMetadata(for: res.serviceIdentifier)
            return TranslateResultCardDTO(
                id: res.id,
                serviceIdentifier: res.serviceIdentifier,
                engineName: res.displayName,
                iconSymbol: meta.symbol,
                accentHex: meta.accentHex,
                markdownOrText: res.translatedText,
                isLoading: false,
                isCollapsed: false,
                errorMessage: res.errorMessage
            )
        }
    }

    @MainActor
    public func speak(text: String, language: String) {
        let lang = resolveLanguage(language)
        translationService.speak(text, language: lang == .auto ? nil : lang)
    }

    @MainActor
    public func loadHistory() async -> [TranslateHistoryItemDTO] {
        translationService.loadHistory().map { entry in
            TranslateHistoryItemDTO(
                id: entry.id,
                sourceText: entry.sourceText,
                sourceLang: entry.sourceLanguage.displayName,
                targetLang: entry.targetLanguage.displayName,
                timestamp: entry.timestamp
            )
        }
    }

    private func resolveLanguage(_ name: String) -> TranslationLanguage {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = TranslationLanguage.allCases.first(where: {
            $0.displayName.caseInsensitiveCompare(trimmed) == .orderedSame
                || $0.rawValue.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return exact
        }
        let lower = trimmed.lowercased()
        if lower.contains("chinese") || lower.contains("中文") || lower.contains("zh") {
            return lower.contains("traditional") || lower.contains("繁") ? .zhHant : .zhHans
        }
        if lower.contains("english") || lower.contains("英") { return .en }
        if lower.contains("japanese") || lower.contains("日") { return .ja }
        if lower.contains("korean") || lower.contains("韩") { return .ko }
        return .auto
    }

    private func visualMetadata(for serviceIdentifier: String) -> (symbol: String, accentHex: String) {
        switch serviceIdentifier {
        case "aiDictionary", "builtIn": return ("sparkles", "#10A37F")
        case "appleViaShortcuts": return ("apple.logo", "#0088FE")
        case "deepL": return ("d.square.fill", "#0F2B46")
        case "youdao": return ("book.closed.fill", "#E60012")
        case "baidu": return ("b.square.fill", "#2932E1")
        case "tencent": return ("t.square.fill", "#0052D9")
        case "caiyun": return ("cloud.sun.fill", "#00B96B")
        case "google": return ("g.circle.fill", "#4285F4")
        default: return ("brain.head.profile", "#8B5CF6")
        }
    }
}

// MARK: - AI Chat Adapter

/// Connects `OribarExtensions.AIChatService` + `UsageRanker` to `OribarUI.AIChatServicing`.
public final class AIChatAdapter: AIChatServicing {
    public let chatService: AIChatService
    public let usageRanker: UsageRanker?
    private var activeSessionID: String?
    private var activeRoleID: String?

    public init(chatService: AIChatService, usageRanker: UsageRanker? = nil) {
        self.chatService = chatService
        self.usageRanker = usageRanker
    }

    @MainActor
    public func loadRoles() async -> [AIRoleDTO] {
        chatService.roles.map { role in
            AIRoleDTO(
                id: role.id,
                name: role.name,
                iconName: role.iconName,
                systemPrompt: role.systemPrompt,
                model: role.preferredModel ?? chatService.configuration.model
            )
        }
    }

    @MainActor
    public func providerConfig() -> AIProviderConfigDTO {
        let cfg = chatService.configuration
        return AIProviderConfigDTO(
            providerName: cfg.preset.displayName,
            baseURL: cfg.baseURL,
            apiKey: cfg.apiKey,
            availableModels: Array(Set(cfg.preset.defaultModels + [cfg.model, "gpt-4o-mini", "gpt-4o", "deepseek-chat", "deepseek-reasoner"])).sorted(),
            selectedModel: cfg.model
        )
    }

    @MainActor
    public func updateProviderConfig(_ config: AIProviderConfigDTO) {
        let lowerName = config.providerName.lowercased()
        let preset: AIProviderPreset = {
            if lowerName.contains("deepseek") || config.baseURL.contains("deepseek.com") {
                return .deepSeek
            }
            if lowerName.contains("bailian") || config.baseURL.contains("dashscope") {
                return .alibabaBailian
            }
            if lowerName.contains("silicon") || config.baseURL.contains("siliconflow") {
                return .siliconFlow
            }
            if config.baseURL != AIProviderPreset.openAI.defaultBaseURL {
                return .custom
            }
            return .openAI
        }()

        var current = chatService.configuration
        current.preset = preset
        current.baseURL = config.baseURL
        current.apiKey = config.apiKey
        current.model = config.selectedModel
        try? chatService.updateConfiguration(current)
    }

    @MainActor
    public func send(
        messages: [AIChatMessageDTO],
        role: AIRoleDTO,
        model: String,
        onChunk: @escaping @MainActor (_ textDelta: String, _ reasoningDelta: String?) -> Void
    ) async throws {
        guard let lastUserMessage = messages.last(where: { $0.role == .user })?.content else {
            return
        }

        let userTurnCount = messages.filter { $0.role == .user }.count
        if activeSessionID == nil || activeRoleID != role.id || userTurnCount <= 1 {
            let coreRole = AIRole(
                id: role.id,
                name: role.name,
                iconName: role.iconName,
                systemPrompt: role.systemPrompt,
                preferredModel: model
            )
            let created = try chatService.createSession(
                title: String(lastUserMessage.prefix(40)),
                role: coreRole,
                model: model
            )
            activeSessionID = created.id
            activeRoleID = role.id
        }

        guard let sessionID = activeSessionID else { return }
        try? usageRanker?.recordFeatureUsage(.aiChat)

        let stream = chatService.streamMessage(lastUserMessage, in: sessionID, overrideModel: model)
        for try await delta in stream {
            onChunk(delta.contentDelta, delta.reasoningDelta)
        }
    }

    @MainActor
    public func cancelStreaming() {
        chatService.stopStreaming()
    }
}

// MARK: - Capture, OCR, Screenshot Translate, Background Removal, Pin, Shelf & Recorder Adapter

/// Connects `OribarCaptureModule`, `PinManager`, `ClotheslineManager`, and `DragShelfManager`
/// to `OribarUI.CaptureServicing` and manages live floating capture/OCR/recorder windows.
@MainActor
public final class CaptureAdapter: CaptureServicing {
    public let captureModule: OribarCaptureModule
    public let pinManager: PinManager
    public let clotheslineManager: ClotheslineManager
    public let dragShelfManager: DragShelfManager
    public let captureViewModel: CaptureSessionViewModel
    public let themeManager: ThemeManager
    public let pinImageController: PinImageWindowController
    public let screenCaptureDirectory: URL
    public let usageRanker: UsageRanker?

    private var overlayPanel: CaptureOverlayPanel?
    private var annotatorPanel: CaptureOverlayPanel?
    private var ocrPanel: OribarFloatingPanel?
    private var translateOverlayPanel: OribarFloatingPanel?
    private var recorderPanel: OribarFloatingPanel?
    private var removeBgPanel: OribarFloatingPanel?
    private var recordingBorderPanel: CaptureOverlayPanel?
    private var recordingHUDPanel: OribarFloatingPanel?
    private var recordingCompletionPanel: OribarFloatingPanel?

    private var overlayScreen: NSScreen?
    private var overlayScreenFrame: CGRect = .zero
    private var overlayDisplayID: CGDirectDisplayID = CGMainDisplayID()
    private var recordingElapsedTimer: Timer?
    private var recordingStartedAt: Date?
    private var accumulatedRecordingDuration: TimeInterval = 0

    private var overlayMouseMonitor: Any?
    private var overlayFlagsMonitor: Any?
    private var activeOptionTap = false
    private var captureSessionGeneration: UInt64 = 0
    private var activeCaptureTask: Task<Void, Never>?
    private var recordingGeneration: UInt64 = 0
    private var pendingRecordingStartTask: Task<Void, Never>?

    private static let recordingBorderLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
    private static let recordingOverlayLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)

    public var onStatusMessage: ((String) -> Void)?
    public var onRecordingStarted: ((ScreenRecordingConfiguration) -> Void)?
    public var onBeforeLiveRecordingStart: (() -> Void)?
    public var skipSystemRecordingStartForTesting: Bool = false
    public var skipSystemPasteboardForTesting: Bool = false
    public var suppressPermissionAlertForTesting: Bool = false
    public var onPasteboardImageWritten: ((CGImage, Data) -> Void)?
    public var lastOverlayCanvasSize: CGSize = CGSize(width: 960, height: 600)
    public private(set) var lastConfirmedImage: CGImage?
    public private(set) var lastExportedURL: URL?

    public init(
        captureModule: OribarCaptureModule,
        pinManager: PinManager,
        clotheslineManager: ClotheslineManager,
        dragShelfManager: DragShelfManager,
        captureViewModel: CaptureSessionViewModel,
        themeManager: ThemeManager,
        pinImageController: PinImageWindowController,
        screenCaptureDirectory: URL,
        usageRanker: UsageRanker? = nil
    ) {
        self.captureModule = captureModule
        self.pinManager = pinManager
        self.clotheslineManager = clotheslineManager
        self.dragShelfManager = dragShelfManager
        self.captureViewModel = captureViewModel
        self.themeManager = themeManager
        self.pinImageController = pinImageController
        self.screenCaptureDirectory = screenCaptureDirectory
        self.usageRanker = usageRanker
    }

    public static func convertWindowBoundsToOverlayLocal(
        _ windowBounds: CGRect,
        displayBounds: CGRect
    ) -> CGRect? {
        let clipped = windowBounds.intersection(displayBounds)
        guard !clipped.isNull, clipped.width >= 20, clipped.height >= 20 else {
            return nil
        }
        return CGRect(
            x: clipped.minX - displayBounds.minX,
            y: clipped.minY - displayBounds.minY,
            width: clipped.width,
            height: clipped.height
        )
    }

    /// Pure geometry helper computing the top safe inset (points from screen top edge)
    /// so overlay HUD pills clear the hardware notch and menu bar on any Apple Silicon Mac.
    public static func computeTopSafeInset(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        safeAreaTop: CGFloat
    ) -> CGFloat {
        let visibleTopInset = max(0, screenFrame.maxY - visibleFrame.maxY)
        return max(0, max(safeAreaTop, visibleTopInset))
    }

    public func beginRegionCapture() {
        beginRegionCapture(initialMode: .screenshot, initialRecordingFormat: nil, pendingPostAction: nil)
    }

    private func cancelPendingCaptureTask() -> UInt64 {
        activeCaptureTask?.cancel()
        activeCaptureTask = nil
        captureSessionGeneration &+= 1
        return captureSessionGeneration
    }

    private func ownCaptureAndPopoverWindowIDs() -> Set<CGWindowID> {
        var ids: Set<CGWindowID> = []
        let panels: [NSWindow?] = [
            overlayPanel, annotatorPanel, ocrPanel, translateOverlayPanel,
            recorderPanel, removeBgPanel, recordingBorderPanel,
            recordingHUDPanel, recordingCompletionPanel
        ]
        for panel in panels {
            if let winNum = panel?.windowNumber, winNum > 0 {
                ids.insert(CGWindowID(winNum))
            }
        }
        for win in NSApp.windows where win.windowNumber > 0 {
            if String(describing: type(of: win)).contains("Popover") {
                ids.insert(CGWindowID(win.windowNumber))
            }
        }
        return ids
    }

    private func releaseOverlayPanel(_ panel: inout CaptureOverlayPanel?) {
        guard let p = panel else { return }
        p.onKeyDown = nil
        p.onCancelOperation = nil
        p.orderOut(nil)
        p.contentView = nil
        p.isReleasedWhenClosed = false
        p.close()
        panel = nil
    }

    private func releaseFloatingPanel(_ panel: inout OribarFloatingPanel?) {
        guard let p = panel else { return }
        p.onCancelOperation = nil
        p.onResignKeyCallback = nil
        p.orderOut(nil)
        p.contentView = nil
        p.isReleasedWhenClosed = false
        p.close()
        panel = nil
    }

    private func stopActiveRecordingBeforeNewCapture() async {
        recordingGeneration &+= 1
        let pendingStart = pendingRecordingStartTask
        pendingRecordingStartTask = nil
        pendingStart?.cancel()
        _ = await pendingStart?.value
        stopRecordingElapsedTimer()
        releaseOverlayPanel(&recordingBorderPanel)
        releaseFloatingPanel(&recordingHUDPanel)
        guard captureViewModel.isRecording else { return }
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        do {
            let result = try await captureModule.recorderService.stopRecording()
            captureViewModel.isRecording = false
            captureViewModel.isRecordingPaused = false
            onStatusMessage?(OribarL10n.pick(
                en: "Recording saved before capture (\(result.outputURL.lastPathComponent)).",
                zh: "已结束上一轮录屏并保存（\(result.outputURL.lastPathComponent)）。",
                language: lang
            ))
        } catch {
            captureViewModel.isRecording = false
            captureViewModel.isRecordingPaused = false
        }
    }

    public func beginRegionCapture(
        initialMode: CaptureOverlayMode,
        initialRecordingFormat: RecordingOutputFormat? = nil,
        pendingPostAction: String? = nil
    ) {
        if initialMode == .recording && captureViewModel.isRecording {
            stopRecording()
            return
        }

        let expectedGen = cancelPendingCaptureTask()
        teardownOverlaySession()
        releaseFloatingPanel(&ocrPanel)
        releaseFloatingPanel(&translateOverlayPanel)
        releaseFloatingPanel(&recorderPanel)
        releaseFloatingPanel(&removeBgPanel)
        releaseFloatingPanel(&recordingCompletionPanel)
        if !captureViewModel.isRecording {
            releaseOverlayPanel(&recordingBorderPanel)
            releaseFloatingPanel(&recordingHUDPanel)
            stopRecordingElapsedTimer()
            captureViewModel.isRecordingPaused = false
            captureViewModel.recordingElapsedSeconds = 0
        }
        captureViewModel.overlayMode = initialMode
        captureViewModel.pendingOverlayAction = pendingPostAction
        if let initialRecordingFormat {
            captureViewModel.recordingFormat = initialRecordingFormat
        }
        captureViewModel.lastRecordingCompletion = nil
        captureViewModel.originalImage = nil
        captureViewModel.cutoutImage = nil
        captureViewModel.translatedCompositedImage = nil
        captureViewModel.annotations = []
        captureViewModel.undoStack = []
        captureViewModel.selectionRect = .zero
        captureViewModel.hoveredWindowRect = nil
        captureViewModel.detectedWindowRects = []
        captureViewModel.pendingTextLocation = nil
        captureViewModel.pendingTextDraft = ""
        captureViewModel.nextCounterNumber = 1
        try? usageRanker?.recordFeatureUsage(.screenshot)

        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        if Self.isDisplayLocked() {
            onStatusMessage?(Self.lockedDisplayCaptureMessage(language: lang))
            return
        }

        if !CGPreflightScreenCaptureAccess() {
            handleMissingScreenRecordingPermission(language: lang)
            return
        }

        let targetScreen = Self.screenContainingMouse()
        let displayID = Self.displayID(for: targetScreen)
        let displayBounds = CGDisplayBounds(displayID)
        let canvasFrame = targetScreen?.frame ?? CGRect(origin: .zero, size: displayBounds.size)
        let safeTop: CGFloat = {
            if #available(macOS 12.0, *), let targetScreen {
                return targetScreen.safeAreaInsets.top
            }
            return 0
        }()
        let computedTopInset = Self.computeTopSafeInset(
            screenFrame: canvasFrame,
            visibleFrame: targetScreen?.visibleFrame ?? canvasFrame,
            safeAreaTop: safeTop
        )

        overlayScreen = targetScreen
        overlayScreenFrame = canvasFrame
        overlayDisplayID = displayID

        activeCaptureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if self.captureViewModel.isRecording {
                await self.stopActiveRecordingBeforeNewCapture()
            }
            guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }

            let excludedIDs = self.ownCaptureAndPopoverWindowIDs()
            do {
                let captured = try await self.captureModule.captureService.captureFullscreen(
                    displayID: displayID,
                    excludingWindowIDs: excludedIDs
                )
                guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }

                let windows = self.captureModule.captureService.detectWindows(onScreenOnly: true, excludeDesktopElements: true)
                let ownPID = ProcessInfo.processInfo.processIdentifier
                let mappedWindows = windows.compactMap { win -> CGRect? in
                    guard win.ownerPID != ownPID, win.layer == 0 else { return nil }
                    return Self.convertWindowBoundsToOverlayLocal(win.bounds, displayBounds: displayBounds)
                }

                self.captureViewModel.topSafeInset = computedTopInset
                self.captureViewModel.originalImage = NSImage(
                    cgImage: captured.image,
                    size: canvasFrame.size
                )
                self.captureViewModel.selectionDisplayID = displayID
                self.captureViewModel.detectedWindowRects = mappedWindows
                self.captureViewModel.capturePhase = .selecting
                self.captureViewModel.activeAnnotationTool = nil

                let mouseScreen = NSEvent.mouseLocation
                let initialCursor = CGPoint(
                    x: max(0, min(canvasFrame.width, mouseScreen.x - canvasFrame.minX)),
                    y: max(0, min(canvasFrame.height, canvasFrame.maxY - mouseScreen.y))
                )
                self.captureViewModel.cursorPoint = initialCursor
                self.captureViewModel.hoveredWindowRect = mappedWindows.first(where: { $0.contains(initialCursor) })

                self.wireCaptureViewModelCallbacks(language: lang)
                self.presentFullscreenRegionOverlay(on: canvasFrame)
            } catch let captureErr as ScreenCaptureError where captureErr == .screenRecordingPermissionDenied {
                guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                self.handleMissingScreenRecordingPermission(language: lang)
            } catch {
                guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                self.captureViewModel.originalImage = nil
                self.onStatusMessage?(Self.captureFailureMessage(error: error, language: lang))
            }
        }
    }

    public func openAnnotator(withImageAt path: String) {
        guard let nsImage = NSImage(contentsOfFile: path) else {
            onStatusMessage?("Unable to open image at \(path)")
            return
        }
        _ = cancelPendingCaptureTask()
        teardownOverlaySession()
        dismissCapturePanels()
        captureViewModel.overlayMode = .screenshot
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        let screen = Self.screenContainingMouse()
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let imgSize = nsImage.size
        let maxW = max(560, visible.width - 120)
        let maxH = max(400, visible.height - 140)
        let scale = min(1.0, min(maxW / max(1, imgSize.width), maxH / max(1, imgSize.height)))
        let canvasSize = CGSize(
            width: max(480, (imgSize.width * scale).rounded()),
            height: max(320, (imgSize.height * scale).rounded())
        )
        let frame = CGRect(
            x: visible.midX - canvasSize.width / 2,
            y: visible.midY - canvasSize.height / 2,
            width: canvasSize.width,
            height: canvasSize.height
        )

        captureViewModel.originalImage = nsImage
        captureViewModel.cutoutImage = nil
        captureViewModel.annotations = []
        captureViewModel.undoStack = []
        captureViewModel.detectedWindowRects = []
        captureViewModel.hoveredWindowRect = nil
        captureViewModel.selectionRect = CGRect(origin: .zero, size: canvasSize)
        captureViewModel.capturePhase = .ready
        captureViewModel.activeAnnotationTool = nil
        captureViewModel.nextCounterNumber = 1
        wireCaptureViewModelCallbacks(language: lang)

        lastOverlayCanvasSize = canvasSize
        let p = annotatorPanel ?? CaptureOverlayPanel(contentRect: frame)
        p.setFrame(frame, display: true)
        p.onKeyDown = { [weak self] event in
            self?.handleOverlayKeyDown(event) ?? false
        }
        p.onCancelOperation = { [weak self] in
            guard let self else { return }
            self.confirmCapture(rect: .zero, annotations: [], action: "cancel")
        }
        p.contentView = NSHostingView(
            rootView: ScreenshotOverlayView(
                viewModel: captureViewModel,
                tokens: themeManager.tokens,
                showLoupe: false,
                canvasSize: canvasSize,
                language: lang
            )
        )
        annotatorPanel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    public func beginOCRCapture() {
        captureViewModel.ocrBlocks = []
        captureViewModel.ocrRecognizedText = ""
        captureViewModel.isOCRLoading = false
        captureViewModel.translatedCompositedImage = nil
        try? usageRanker?.recordFeatureUsage(.ocr)
        beginRegionCapture(initialMode: .screenshot, initialRecordingFormat: nil, pendingPostAction: "ocr")
    }

    public func beginScreenshotTranslateCapture() {
        captureViewModel.ocrBlocks = []
        captureViewModel.ocrRecognizedText = ""
        captureViewModel.translatedCompositedImage = nil
        captureViewModel.isOCRLoading = false
        try? usageRanker?.recordFeatureUsage(.screenshotTranslate)
        beginRegionCapture(initialMode: .screenshot, initialRecordingFormat: nil, pendingPostAction: "screenshotTranslate")
    }

    private func dismissResultPanelsAndReleaseImages() {
        _ = cancelPendingCaptureTask()
        releaseFloatingPanel(&ocrPanel)
        releaseFloatingPanel(&translateOverlayPanel)
        releaseFloatingPanel(&removeBgPanel)
        releaseFloatingPanel(&recorderPanel)
        captureViewModel.originalImage = nil
        captureViewModel.translatedCompositedImage = nil
        captureViewModel.cutoutImage = nil
        captureViewModel.pendingOverlayAction = nil
        captureViewModel.isOCRLoading = false
        lastConfirmedImage = nil
    }

    public func dismissCapturePanels() {
        dismissResultPanelsAndReleaseImages()
        teardownOverlaySession()
        releaseFloatingPanel(&recordingCompletionPanel)
        if !captureViewModel.isRecording {
            releaseOverlayPanel(&recordingBorderPanel)
            releaseFloatingPanel(&recordingHUDPanel)
            stopRecordingElapsedTimer()
        }
    }

    public var hasVisibleCapturePanel: Bool {
        (overlayPanel?.isVisible ?? false)
            || (annotatorPanel?.isVisible ?? false)
            || (ocrPanel?.isVisible ?? false)
            || (translateOverlayPanel?.isVisible ?? false)
            || (recorderPanel?.isVisible ?? false)
            || (removeBgPanel?.isVisible ?? false)
            || (recordingBorderPanel?.isVisible ?? false)
            || (recordingHUDPanel?.isVisible ?? false)
            || (recordingCompletionPanel?.isVisible ?? false)
    }

    nonisolated public static func isSafeAutoOpenQRURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// Maps a selection rectangle from the overlay view canvas coordinates into top-left pixel coordinates
    /// of `fullImage` (matching SwiftUI `.aspectRatio(contentMode: .fill).clipped()` layout) and crops it.
    public static func cropCGImage(_ fullImage: CGImage, selectionRect: CGRect, canvasSize: CGSize) -> CGImage? {
        guard selectionRect.width > 0, selectionRect.height > 0,
              canvasSize.width > 0, canvasSize.height > 0,
              fullImage.width > 0, fullImage.height > 0 else {
            return nil
        }

        let imgW = CGFloat(fullImage.width)
        let imgH = CGFloat(fullImage.height)
        let displayScale = max(canvasSize.width / imgW, canvasSize.height / imgH)
        let displayedW = imgW * displayScale
        let displayedH = imgH * displayScale
        let offsetX = (displayedW - canvasSize.width) / 2.0
        let offsetY = (displayedH - canvasSize.height) / 2.0

        let rawCrop = CGRect(
            x: (selectionRect.minX + offsetX) / displayScale,
            y: (selectionRect.minY + offsetY) / displayScale,
            width: selectionRect.width / displayScale,
            height: selectionRect.height / displayScale
        )
        let imageBounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)
        let clamped = rawCrop.integral.intersection(imageBounds)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else {
            return nil
        }
        return fullImage.cropping(to: clamped)
    }

    private static func isDisplayLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        if let num = dict["CGSSessionScreenIsLocked"] as? NSNumber {
            return num.boolValue
        }
        return false
    }

    private static func lockedDisplayCaptureMessage(language: String) -> String {
        OribarL10n.pick(
            en: "Display is locked — unlock macOS to capture live screen content.",
            zh: "屏幕已锁定 — 解锁 macOS 后可截取实时屏幕内容。",
            language: language
        )
    }

    private static func captureFailureMessage(error: Error, language: String) -> String {
        if let captureErr = error as? ScreenCaptureError, captureErr == .screenRecordingPermissionDenied {
            return OribarL10n.pick(
                en: "Screenshot failed: grant Screen Recording permission in System Settings > Privacy & Security.",
                zh: "截图失败：请在“系统设置 > 隐私与安全性 > 录屏”中授予屏幕录制权限。",
                language: language
            )
        }
        return OribarL10n.pick(
            en: "Screenshot failed: \(error.localizedDescription)",
            zh: "截图失败：\(error.localizedDescription)",
            language: language
        )
    }

    public func confirmCapture(rect: CGRect, annotations: [AnnotationShapeDTO], action: String) {
        let expectedGen = cancelPendingCaptureTask()
        teardownOverlaySession()
        releaseFloatingPanel(&removeBgPanel)
        captureViewModel.pendingOverlayAction = nil
        lastConfirmedImage = nil
        lastExportedURL = nil
        if action == "cancel" {
            captureViewModel.overlayMode = .screenshot
            captureViewModel.originalImage = nil
            captureViewModel.cutoutImage = nil
            captureViewModel.translatedCompositedImage = nil
            return
        }
        captureViewModel.overlayMode = .screenshot

        let snap = captureModule.settingsStore.snapshot
        let lang = snap.preferredLanguage

        if action == "copyCutout" || action == "saveCutout" {
            guard let cutoutCG = captureViewModel.cutoutImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                captureViewModel.originalImage = nil
                captureViewModel.cutoutImage = nil
                captureViewModel.translatedCompositedImage = nil
                onStatusMessage?(OribarL10n.pick(
                    en: "Cutout is not ready yet.",
                    zh: "智能抠图尚未完成或无可用前景。",
                    language: lang
                ))
                return
            }
            if action == "copyCutout" {
                do {
                    let encoded = try ScreenshotExporter.encode(cutoutCG, format: .png)
                    let backingScale = NSScreen.main?.backingScaleFactor ?? 2.0
                    let cutoutNS = NSImage(
                        cgImage: cutoutCG,
                        size: CGSize(width: CGFloat(cutoutCG.width) / backingScale, height: CGFloat(cutoutCG.height) / backingScale)
                    )
                    if !skipSystemPasteboardForTesting {
                        Self.writeImageToSystemPasteboard(pngData: encoded.data, nsImage: cutoutNS)
                    }
                    onPasteboardImageWritten?(cutoutCG, encoded.data)
                    lastConfirmedImage = cutoutCG
                    onStatusMessage?(OribarL10n.pick(en: "Cutout PNG copied to clipboard.", zh: "透明抠图已复制到剪贴板。", language: lang))
                } catch {
                    onStatusMessage?("Clipboard copy failed: \(error.localizedDescription)")
                }
            } else {
                saveCGImageWithPanelOrDirectory(cutoutCG, format: .png, quality: 1.0, addBorder: false, snap: snap)
            }
            captureViewModel.originalImage = nil
            captureViewModel.cutoutImage = nil
            captureViewModel.translatedCompositedImage = nil
            return
        }

        guard let fullCG = captureViewModel.originalImage?
            .cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            onStatusMessage?(OribarL10n.pick(
                en: "Screenshot aborted: no captured image (Screen Recording permission required or display is locked).",
                zh: "截图已中止：未获取到图像（需要屏幕录制权限或屏幕已锁定）。",
                language: lang
            ))
            return
        }

        guard let croppedCG = Self.cropCGImage(fullCG, selectionRect: rect, canvasSize: lastOverlayCanvasSize) else {
            captureViewModel.originalImage = nil
            captureViewModel.cutoutImage = nil
            captureViewModel.translatedCompositedImage = nil
            onStatusMessage?(OribarL10n.pick(
                en: "Screenshot aborted: invalid selection region.",
                zh: "截图已中止：选区无效。",
                language: lang
            ))
            return
        }

        let doc = buildAnnotationDocument(baseImage: croppedCG, shapes: annotations, selectionSize: rect.size)
        let renderedCG = AnnotationRenderer.render(document: doc, scale: 1.0) ?? croppedCG
        lastConfirmedImage = renderedCG

        let backingScale = NSScreen.main?.backingScaleFactor ?? 2.0
        let renderedNS = NSImage(
            cgImage: renderedCG,
            size: CGSize(width: CGFloat(renderedCG.width) / backingScale, height: CGFloat(renderedCG.height) / backingScale)
        )

        if action == "ocr" {
            try? usageRanker?.recordFeatureUsage(.ocr)
            captureViewModel.originalImage = renderedNS
            captureViewModel.translatedCompositedImage = nil
            captureViewModel.ocrBlocks = []
            captureViewModel.ocrRecognizedText = ""
            captureViewModel.isOCRLoading = true
            presentOCRPopoverWindow()
            activeCaptureTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.captureSessionGeneration == expectedGen {
                        self.captureViewModel.isOCRLoading = false
                    }
                }
                do {
                    let analysis = try await self.captureModule.ocrService.analyze(image: renderedCG)
                    guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                    self.captureViewModel.ocrBlocks = analysis.textBlocks.map {
                        OCRBoundingTextBlock(normalizedRect: $0.normalizedBoundingBox, text: $0.text)
                    }
                    let trimmedText = analysis.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.captureViewModel.ocrRecognizedText = trimmedText.isEmpty
                        ? OribarL10n.pick(
                            en: "No recognizable text found in selection.",
                            zh: "选区内未识别到有效文字。",
                            language: lang
                        )
                        : analysis.fullText
                    let settingsSnap = self.captureModule.settingsStore.snapshot
                    if settingsSnap.ocrAutoOpenQRURL,
                       let qrURL = analysis.barcodes.compactMap(\.detectedURL).first {
                        if Self.isSafeAutoOpenQRURL(qrURL) {
                            NSWorkspace.shared.open(qrURL)
                        } else {
                            self.onStatusMessage?("Blocked unsafe QR URL scheme: \(qrURL.scheme ?? "unknown")")
                        }
                    }
                    if settingsSnap.ocrSilentMode && !trimmedText.isEmpty, !self.skipSystemPasteboardForTesting {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(analysis.fullText, forType: .string)
                    }
                } catch {
                    guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                    let msg = OribarL10n.pick(
                        en: "OCR failed: \(error.localizedDescription)",
                        zh: "文字识别失败：\(error.localizedDescription)",
                        language: lang
                    )
                    self.captureViewModel.ocrRecognizedText = msg
                    self.onStatusMessage?(msg)
                }
            }
            return
        }

        if action == "screenshotTranslate" {
            try? usageRanker?.recordFeatureUsage(.screenshotTranslate)
            captureViewModel.originalImage = renderedNS
            captureViewModel.translatedCompositedImage = nil
            captureViewModel.ocrBlocks = []
            captureViewModel.ocrRecognizedText = ""
            captureViewModel.isOCRLoading = true
            presentScreenshotTranslateWindow()
            activeCaptureTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.captureSessionGeneration == expectedGen {
                        self.captureViewModel.isOCRLoading = false
                    }
                }
                do {
                    let result = try await self.captureModule.translateService.translate(image: renderedCG)
                    guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                    self.captureViewModel.ocrBlocks = result.segments.map { seg in
                        OCRBoundingTextBlock(
                            normalizedRect: seg.normalizedBoundingBox,
                            text: seg.sourceText,
                            translatedText: seg.translatedText,
                            backdropColorHex: seg.sampledBackdropColor.hexString,
                            textColorHex: seg.resolvedTextColor.hexString
                        )
                    }
                    self.captureViewModel.translatedCompositedImage = result.compositedImage.map {
                        NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height))
                    }
                    let trimmed = result.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.captureViewModel.ocrRecognizedText = trimmed.isEmpty
                        ? OribarL10n.pick(
                            en: "No recognizable text found in selection.",
                            zh: "选区内未识别到有效文字。",
                            language: lang
                        )
                        : result.translatedText
                } catch {
                    guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                    let msg = OribarL10n.pick(
                        en: "Screenshot translate failed: \(error.localizedDescription)",
                        zh: "截图翻译失败：\(error.localizedDescription)",
                        language: lang
                    )
                    self.captureViewModel.ocrRecognizedText = msg
                    self.onStatusMessage?(msg)
                }
            }
            return
        }

        if action == "removeBackground" {
            captureViewModel.originalImage = renderedNS
            captureViewModel.cutoutImage = nil
            captureViewModel.isOCRLoading = true
            presentRemoveBackgroundWindow()
            activeCaptureTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.captureSessionGeneration == expectedGen {
                        self.captureViewModel.isOCRLoading = false
                    }
                }
                do {
                    let result = try await self.captureModule.backgroundRemovalService.removeBackground(from: renderedCG)
                    guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                    self.captureViewModel.cutoutImage = NSImage(
                        cgImage: result.cutoutImage,
                        size: CGSize(width: CGFloat(result.cutoutImage.width) / backingScale, height: CGFloat(result.cutoutImage.height) / backingScale)
                    )
                } catch {
                    guard !Task.isCancelled, self.captureSessionGeneration == expectedGen else { return }
                    self.onStatusMessage?(OribarL10n.pick(
                        en: "Background removal failed: \(error.localizedDescription)",
                        zh: "智能抠图失败：\(error.localizedDescription)",
                        language: lang
                    ))
                }
            }
            return
        }

        if action == "pin" {
            _ = pinManager.pinImage(renderedCG)
            pinImageController.pin(title: "Oribar Pin", image: renderedNS)
            captureViewModel.originalImage = nil
            captureViewModel.cutoutImage = nil
            captureViewModel.translatedCompositedImage = nil
            onStatusMessage?(OribarL10n.pick(en: "Pinned screenshot to desktop.", zh: "已将截图钉在桌面。", language: lang))
            return
        }

        if action == "save" {
            if !skipSystemPasteboardForTesting && snap.screenshotShutterSound {
                NSSound(named: "Grab")?.play()
            }
            if skipSystemPasteboardForTesting {
                do {
                    lastExportedURL = try captureModule.exportAnnotatedDocument(doc, toDirectory: screenCaptureDirectory, scale: 1.0)
                    onStatusMessage?(OribarL10n.pick(en: "Screenshot saved.", zh: "截图已保存。", language: lang))
                } catch {
                    onStatusMessage?("Save screenshot failed: \(error.localizedDescription)")
                }
            } else {
                saveCGImageWithPanelOrDirectory(
                    renderedCG,
                    format: snap.screenshotFormat,
                    quality: snap.screenshotCompressionQuality,
                    addBorder: snap.screenshotAddBorder,
                    snap: snap
                )
            }
            captureViewModel.originalImage = nil
            captureViewModel.cutoutImage = nil
            captureViewModel.translatedCompositedImage = nil
            return
        }

        // Default `"copy"` action
        if !skipSystemPasteboardForTesting && snap.screenshotShutterSound {
            NSSound(named: "Grab")?.play()
        }

        do {
            let encoded = try ScreenshotExporter.encode(renderedCG, format: .png)
            if !skipSystemPasteboardForTesting {
                Self.writeImageToSystemPasteboard(pngData: encoded.data, nsImage: renderedNS)
            }
            onPasteboardImageWritten?(renderedCG, encoded.data)
        } catch {
            onStatusMessage?("Clipboard copy failed: \(error.localizedDescription)")
        }

        do {
            lastExportedURL = try captureModule.exportAnnotatedDocument(doc, toDirectory: screenCaptureDirectory, scale: 1.0)
        } catch {
            onStatusMessage?("Save screenshot failed: \(error.localizedDescription)")
        }

        if let shelfItem = try? dragShelfManager.addImage(renderedCG, title: "Screenshot.png") {
            captureViewModel.shelfItems.insert(
                ShelfItemDTO(
                    id: shelfItem.id.uuidString,
                    title: shelfItem.title,
                    filePath: shelfItem.fileURL?.path,
                    thumbnailData: shelfItem.imageData,
                    isImage: true,
                    createdAt: shelfItem.createdAt
                ),
                at: 0
            )
        }
        _ = try? clotheslineManager.hangImage(renderedCG, title: "Screenshot")
        captureViewModel.originalImage = nil
        captureViewModel.cutoutImage = nil
        captureViewModel.translatedCompositedImage = nil
        onStatusMessage?(OribarL10n.pick(
            en: "Copied screenshot (\(Int(rect.width))×\(Int(rect.height)))",
            zh: "截图已复制到剪贴板 (\(Int(rect.width))×\(Int(rect.height)))",
            language: lang
        ))
    }

    private static func writeImageToSystemPasteboard(pngData: Data, nsImage: NSImage) {
        let pbItem = NSPasteboardItem()
        pbItem.setData(pngData, forType: .png)
        if let tiff = nsImage.tiffRepresentation {
            pbItem.setData(tiff, forType: .tiff)
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([pbItem])
    }

    public func runRemoveBackground(on image: NSImage?) async -> NSImage? {
        guard let nsImage = image ?? captureViewModel.originalImage,
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        guard let result = try? await captureModule.backgroundRemovalService.removeBackground(from: cgImage) else {
            return nil
        }
        let cutout = NSImage(
            cgImage: result.cutoutImage,
            size: CGSize(width: result.cutoutImage.width, height: result.cutoutImage.height)
        )
        captureViewModel.cutoutImage = cutout
        return cutout
    }

    public func runOCR(on image: NSImage?) async -> [OCRBoundingTextBlock] {
        guard let nsImage = image ?? captureViewModel.originalImage,
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return []
        }
        guard let blocks = try? await captureModule.ocrService.recognizeText(in: cgImage) else {
            return []
        }
        let mapped = blocks.map {
            OCRBoundingTextBlock(normalizedRect: $0.normalizedBoundingBox, text: $0.text)
        }
        captureViewModel.ocrBlocks = mapped
        captureViewModel.ocrRecognizedText = mapped.map(\.text).joined(separator: "\n")
        return mapped
    }

    public func startRecording(
        region: CGRect,
        displayID: CGDirectDisplayID,
        format: RecordingOutputFormat,
        includeAudio: Bool,
        showKeystrokes: Bool,
        clickStyle: OribarUI.ClickRingStyle
    ) {
        startRecording(
            region: region,
            displayID: displayID,
            format: format,
            includeAudio: includeAudio,
            showKeystrokes: showKeystrokes,
            clickStyle: clickStyle,
            includeMicrophone: captureViewModel.recordMicrophone,
            excludingWindowIDs: []
        )
    }

    public func startRecording(
        region: CGRect,
        displayID: CGDirectDisplayID,
        format: RecordingOutputFormat,
        includeAudio: Bool,
        showKeystrokes: Bool,
        clickStyle: OribarUI.ClickRingStyle,
        includeMicrophone: Bool,
        excludingWindowIDs: Set<CGWindowID>
    ) {
        try? FileManager.default.createDirectory(at: screenCaptureDirectory, withIntermediateDirectories: true)
        let mode: RecordingOutputMode = (format == .gif) ? .gif : .mp4
        let ext = (format == .gif) ? "gif" : "mp4"
        let baseName = ScreenshotExporter.formatFilename(template: "Oribar_{date}_{time}")
        let outURL = screenCaptureDirectory.appendingPathComponent("\(baseName).\(ext)")
        let targetRect = CGRect(
            x: region.origin.x,
            y: region.origin.y,
            width: max(64, region.width),
            height: max(64, region.height)
        )

        let coreClick: ClickAnimationStyle = {
            switch clickStyle {
            case .darkRing: return .darkRing
            case .blueRing: return .blueRing
            case .burstRays: return .starburst
            }
        }()

        let config = ScreenRecordingConfiguration(
            mode: mode,
            target: .region(rect: targetRect, displayID: displayID),
            outputURL: outURL,
            fps: format == .gif ? 15 : 30,
            capturesSystemAudio: includeAudio && format == .mp4,
            capturesMicrophone: includeMicrophone && format == .mp4,
            clickAnimationStyle: coreClick,
            showKeystrokeHUD: showKeystrokes,
            excludingWindowIDs: excludingWindowIDs
        )

        recordingGeneration &+= 1
        let expectedRecGen = recordingGeneration
        pendingRecordingStartTask?.cancel()
        pendingRecordingStartTask = nil

        captureViewModel.recordingRect = targetRect
        captureViewModel.recordingSize = targetRect.size
        captureViewModel.selectionDisplayID = displayID
        captureViewModel.isRecording = true
        captureViewModel.isRecordingPaused = false
        captureViewModel.recordingElapsedSeconds = 0
        onRecordingStarted?(config)
        if skipSystemRecordingStartForTesting {
            return
        }
        pendingRecordingStartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.captureModule.recorderService.startRecording(configuration: config)
                if Task.isCancelled || self.recordingGeneration != expectedRecGen {
                    _ = try? await self.captureModule.recorderService.stopRecording()
                    self.stopRecordingElapsedTimer()
                    self.releaseOverlayPanel(&self.recordingBorderPanel)
                    self.releaseFloatingPanel(&self.recordingHUDPanel)
                    self.captureViewModel.isRecording = false
                    self.captureViewModel.isRecordingPaused = false
                    return
                }
                if self.captureViewModel.isRecording {
                    self.startRecordingElapsedTimer()
                }
            } catch {
                self.stopRecordingElapsedTimer()
                self.releaseOverlayPanel(&self.recordingBorderPanel)
                self.releaseFloatingPanel(&self.recordingHUDPanel)
                self.captureViewModel.isRecording = false
                self.captureViewModel.isRecordingPaused = false
                if let recErr = error as? ScreenRecorderError, recErr == .permissionDenied {
                    let lang = self.captureModule.settingsStore.snapshot.preferredLanguage
                    self.handleMissingScreenRecordingPermission(language: lang)
                } else {
                    self.onStatusMessage?("Recording failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func stopRecording() {
        let startTaskToAwait = pendingRecordingStartTask
        pendingRecordingStartTask = nil
        stopRecordingElapsedTimer()
        releaseOverlayPanel(&recordingBorderPanel)
        releaseFloatingPanel(&recordingHUDPanel)
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await startTaskToAwait?.value
            let lang = self.captureModule.settingsStore.snapshot.preferredLanguage
            do {
                let result = try await self.captureModule.recorderService.stopRecording()
                self.captureViewModel.isRecording = false
                self.captureViewModel.isRecordingPaused = false
                let attrs = try? FileManager.default.attributesOfItem(atPath: result.outputURL.path)
                let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let completion = RecordingCompletionDTO(
                    fileURL: result.outputURL,
                    format: (result.mode == .gif) ? .gif : .mp4,
                    durationSeconds: result.durationSeconds,
                    pixelSize: result.pixelSize,
                    fileSizeBytes: fileSize
                )
                self.captureViewModel.lastRecordingCompletion = completion
                self.presentRecordingCompletionPanel(for: completion, language: lang)
            } catch {
                self.captureViewModel.isRecording = false
                self.captureViewModel.isRecordingPaused = false
                self.onStatusMessage?(OribarL10n.pick(
                    en: "Recording stopped: \(error.localizedDescription)",
                    zh: "录屏结束：\(error.localizedDescription)",
                    language: lang
                ))
            }
        }
    }

    private func startLiveRecording(for overlayRect: CGRect) {
        onBeforeLiveRecordingStart?()
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        let standardized = overlayRect.standardized
        let screenFrame = (overlayScreenFrame.width > 0 && overlayScreenFrame.height > 0)
            ? overlayScreenFrame
            : (Self.screenContainingMouse()?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900))
        let displayID = (overlayDisplayID != 0) ? overlayDisplayID : Self.displayID(for: overlayScreen)
        let targetWidth = min(screenFrame.width, max(64, standardized.width))
        let targetHeight = min(screenFrame.height, max(64, standardized.height))
        let clampedX = max(0, min(screenFrame.width - targetWidth, standardized.minX))
        let clampedY = max(0, min(screenFrame.height - targetHeight, standardized.minY))
        let targetRect = CGRect(x: clampedX, y: clampedY, width: targetWidth, height: targetHeight)

        // Dismiss the dimming capture overlay first, then raise click-through border & floating HUD.
        teardownOverlaySession()

        let borderFrame = CGRect(
            x: screenFrame.minX + targetRect.minX - 4,
            y: screenFrame.maxY - targetRect.maxY - 4,
            width: targetRect.width + 8,
            height: targetRect.height + 8
        )
        let borderPanel = recordingBorderPanel ?? CaptureOverlayPanel(contentRect: borderFrame, level: Self.recordingBorderLevel)
        borderPanel.level = Self.recordingBorderLevel
        borderPanel.ignoresMouseEvents = true
        borderPanel.sharingType = .none
        borderPanel.setFrame(borderFrame, display: true)
        borderPanel.contentView = NSHostingView(rootView: RecordingRegionBorderView())
        borderPanel.layoutIfNeeded()
        borderPanel.orderFrontRegardless()
        recordingBorderPanel = borderPanel

        let hudView = RecordingActiveHUDView(
            viewModel: captureViewModel,
            tokens: themeManager.tokens,
            language: lang
        )
        let hudHost = NSHostingView(rootView: hudView)
        let hudFit = hudHost.fittingSize
        let hudSize = CGSize(width: max(360, hudFit.width), height: max(46, hudFit.height))
        let visible = overlayScreen?.visibleFrame ?? screenFrame
        let hudX = max(visible.minX + 12, min(visible.maxX - hudSize.width - 12, borderFrame.midX - hudSize.width / 2))
        let belowY = borderFrame.minY - hudSize.height - 12
        let maxAllowedY = screenFrame.maxY - captureViewModel.topSafeInset - hudSize.height - 8
        let hudY: CGFloat
        if belowY >= visible.minY + 8 {
            hudY = belowY
        } else {
            hudY = min(maxAllowedY, max(visible.minY + 12, borderFrame.maxY + 12))
        }
        let hudFrame = CGRect(origin: CGPoint(x: hudX, y: hudY), size: hudSize)
        let hudPanel = recordingHUDPanel ?? OribarFloatingPanel(contentRect: hudFrame, level: Self.recordingOverlayLevel)
        hudPanel.level = Self.recordingOverlayLevel
        hudPanel.syncAppearance(isDark: themeManager.tokens.isDark)
        hudPanel.sharingType = .none
        hudPanel.isMovableByWindowBackground = true
        hudPanel.setFrame(hudFrame, display: true)
        hudPanel.contentView = hudHost
        hudPanel.layoutIfNeeded()
        hudPanel.orderFrontRegardless()
        recordingHUDPanel = hudPanel

        var excludedWindowIDs: Set<CGWindowID> = []
        for panel in [borderPanel as NSWindow?, hudPanel as NSWindow?, overlayPanel as NSWindow?] {
            if let winNum = panel?.windowNumber, winNum > 0 {
                excludedWindowIDs.insert(CGWindowID(winNum))
            }
        }

        startRecording(
            region: targetRect,
            displayID: displayID,
            format: captureViewModel.recordingFormat,
            includeAudio: captureViewModel.recordSystemAudio,
            showKeystrokes: captureViewModel.showKeystrokeHUD,
            clickStyle: captureViewModel.clickRingStyle,
            includeMicrophone: captureViewModel.recordMicrophone,
            excludingWindowIDs: excludedWindowIDs
        )
    }

    private func togglePauseResumeRecording() {
        if captureViewModel.isRecordingPaused {
            captureModule.recorderService.resumeRecording()
            recordingStartedAt = Date()
            captureViewModel.isRecordingPaused = false
        } else {
            captureModule.recorderService.pauseRecording()
            if let started = recordingStartedAt {
                accumulatedRecordingDuration += Date().timeIntervalSince(started)
            }
            recordingStartedAt = nil
            captureViewModel.isRecordingPaused = true
        }
    }

    private func startRecordingElapsedTimer() {
        recordingElapsedTimer?.invalidate()
        accumulatedRecordingDuration = 0
        recordingStartedAt = Date()
        captureViewModel.recordingElapsedSeconds = 0
        recordingElapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.captureViewModel.isRecording else { return }
                let running: TimeInterval = self.recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
                self.captureViewModel.recordingElapsedSeconds = max(0, Int((self.accumulatedRecordingDuration + running).rounded(.down)))
            }
        }
    }

    private func stopRecordingElapsedTimer() {
        recordingElapsedTimer?.invalidate()
        recordingElapsedTimer = nil
        recordingStartedAt = nil
        accumulatedRecordingDuration = 0
    }

    private func presentRecordingCompletionPanel(for completion: RecordingCompletionDTO, language: String) {
        let screen = overlayScreen ?? Self.screenContainingMouse()
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let view = RecordingCompletionView(
            completion: completion,
            tokens: themeManager.tokens,
            language: language,
            onRevealInFinder: { [weak self] url in self?.captureViewModel.onRevealRecordingInFinder?(url) },
            onCopyFile: { [weak self] url in self?.captureViewModel.onCopyRecordingFile?(url) },
            onSaveAs: { [weak self] url in self?.captureViewModel.onSaveRecordingAs?(url) },
            onOpenFile: { [weak self] url in self?.captureViewModel.onOpenRecordingFile?(url) },
            onDismiss: { [weak self] in self?.captureViewModel.onDismissRecordingCompletion?() }
        )
        let host = NSHostingView(rootView: view)
        let fit = host.fittingSize
        let size = CGSize(width: max(390, fit.width), height: max(190, fit.height))
        let frame = CGRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        let panel = recordingCompletionPanel ?? OribarFloatingPanel(contentRect: frame, level: Self.recordingOverlayLevel)
        panel.level = Self.recordingOverlayLevel
        panel.syncAppearance(isDark: themeManager.tokens.isDark)
        panel.sharingType = .none
        panel.onCancelOperation = { [weak self] in
            self?.captureViewModel.onDismissRecordingCompletion?()
        }
        panel.setFrame(frame, display: true)
        panel.contentView = host
        panel.layoutIfNeeded()
        recordingCompletionPanel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func showRecorderPanel(format: RecordingOutputFormat) {
        captureViewModel.recordingFormat = format
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 300, height: 390)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = recorderPanel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.sharingType = .none
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.onCancelOperation = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.onResignKeyCallback = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.setFrame(frame, display: true)
        p.contentView = NSHostingView(rootView: ScreenRecorderControlView(viewModel: captureViewModel, tokens: themeManager.tokens, language: lang))
        recorderPanel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    // MARK: - Private Presentation & Annotation Helpers

    private static func screenContainingMouse() -> NSScreen? {
        let pt = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(pt) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func displayID(for screen: NSScreen?) -> CGDirectDisplayID {
        if let screen,
           let idNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return CGDirectDisplayID(idNum.uint32Value)
        }
        return CGMainDisplayID()
    }

    private func handleMissingScreenRecordingPermission(language: String) {
        _ = captureModule.captureService.requestScreenRecordingPermission()
        let msg = OribarL10n.pick(
            en: "Screen Recording permission required: grant Oribar access in System Settings > Privacy & Security > Screen Recording.",
            zh: "截图需要「屏幕录制」权限：请在系统设置 > 隐私与安全性 > 屏幕录制中允许 Oribar，然后重新尝试。",
            language: language
        )
        onStatusMessage?(msg)

        guard !suppressPermissionAlertForTesting else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = OribarL10n.pick(
            en: "Screen Recording Permission Required",
            zh: "Oribar 需要「屏幕录制」权限",
            language: language
        )
        alert.informativeText = msg
        alert.addButton(withTitle: OribarL10n.pick(en: "Open System Settings", zh: "打开系统设置", language: language))
        alert.addButton(withTitle: OribarL10n.pick(en: "Cancel", zh: "取消", language: language))
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func wireCaptureViewModelCallbacks(language: String) {
        captureViewModel.onCopyColor = { [weak self] colorString in
            guard let self else { return }
            if !self.skipSystemPasteboardForTesting {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(colorString, forType: .string)
            }
            self.teardownOverlaySession()
            self.onStatusMessage?(OribarL10n.pick(
                en: "Copied color \(colorString)",
                zh: "已复制色值 \(colorString)",
                language: language
            ))
        }

        captureViewModel.onDoubleClickSelection = { [weak self] in
            guard let self else { return }
            if self.captureViewModel.overlayMode == .recording {
                self.startLiveRecording(for: self.captureViewModel.selectionRect)
                return
            }
            let dblAction = self.captureModule.settingsStore.snapshot.screenshotDoubleClickAction
            let actionName: String = {
                switch dblAction {
                case .copy: return "copy"
                case .save: return "save"
                case .pinToDesktop: return "pin"
                }
            }()
            self.confirmCapture(
                rect: self.captureViewModel.selectionRect,
                annotations: self.captureViewModel.annotations,
                action: actionName
            )
        }

        captureViewModel.onStartRecordingSelection = { [weak self] rect in
            self?.startLiveRecording(for: rect)
        }
        captureViewModel.onPauseResumeRecording = { [weak self] in
            self?.togglePauseResumeRecording()
        }
        captureViewModel.onStopRecording = { [weak self] in
            self?.stopRecording()
        }
        captureViewModel.onRevealRecordingInFinder = { url in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        captureViewModel.onCopyRecordingFile = { [weak self] url in
            guard let self else { return }
            if !self.skipSystemPasteboardForTesting {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
            self.onStatusMessage?(OribarL10n.pick(
                en: "Copied recording file \(url.lastPathComponent)",
                zh: "已复制录屏文件 \(url.lastPathComponent)",
                language: language
            ))
        }
        captureViewModel.onSaveRecordingAs = { [weak self] sourceURL in
            guard let self else { return }
            let panel = NSSavePanel()
            let ext = sourceURL.pathExtension.lowercased()
            panel.allowedContentTypes = (ext == "gif") ? [.gif] : [.mpeg4Movie]
            panel.nameFieldStringValue = sourceURL.lastPathComponent
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? self.screenCaptureDirectory
            panel.title = OribarL10n.pick(en: "Save Recording", zh: "保存录屏", language: language)
            panel.begin { [weak self] response in
                guard response == .OK, let destURL = panel.url else { return }
                do {
                    if FileManager.default.fileExists(atPath: destURL.path) {
                        try FileManager.default.removeItem(at: destURL)
                    }
                    try FileManager.default.copyItem(at: sourceURL, to: destURL)
                    self?.lastExportedURL = destURL
                    self?.onStatusMessage?(OribarL10n.pick(
                        en: "Saved to \(destURL.lastPathComponent)",
                        zh: "已保存至 \(destURL.lastPathComponent)",
                        language: language
                    ))
                } catch {
                    self?.onStatusMessage?("Save recording failed: \(error.localizedDescription)")
                }
            }
        }
        captureViewModel.onOpenRecordingFile = { url in
            NSWorkspace.shared.open(url)
        }
        captureViewModel.onDismissRecordingCompletion = { [weak self] in
            guard let self else { return }
            self.releaseFloatingPanel(&self.recordingCompletionPanel)
            self.captureViewModel.lastRecordingCompletion = nil
        }
    }

    private func presentFullscreenRegionOverlay(on screenFrame: CGRect) {
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        lastOverlayCanvasSize = screenFrame.size
        let p = overlayPanel ?? CaptureOverlayPanel(contentRect: screenFrame)
        p.animationBehavior = .none
        p.setFrame(screenFrame, display: false)
        p.onKeyDown = { [weak self] event in
            self?.handleOverlayKeyDown(event) ?? false
        }
        p.onCancelOperation = { [weak self] in
            guard let self else { return }
            if self.captureViewModel.pendingTextLocation != nil {
                self.captureViewModel.pendingTextLocation = nil
                self.captureViewModel.pendingTextDraft = ""
            } else {
                self.confirmCapture(rect: .zero, annotations: [], action: "cancel")
            }
        }
        let hosting = NSHostingView(
            rootView: ScreenshotOverlayView(
                viewModel: captureViewModel,
                tokens: themeManager.tokens,
                showLoupe: true,
                canvasSize: screenFrame.size,
                language: lang
            )
        )
        if #available(macOS 14.0, *) {
            hosting.safeAreaRegions = []
        }
        p.contentView = hosting
        p.setFrame(screenFrame, display: true)
        p.layoutIfNeeded()
        overlayPanel = p
        installOverlayMonitors(for: p)
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
    }

    private func installOverlayMonitors(for panel: CaptureOverlayPanel) {
        removeOverlayMonitors()
        activeOptionTap = false
        overlayMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            let screenPt = NSEvent.mouseLocation
            let localPt = CGPoint(
                x: max(0, min(panel.frame.width, screenPt.x - panel.frame.minX)),
                y: max(0, min(panel.frame.height, panel.frame.maxY - screenPt.y))
            )
            self.captureViewModel.cursorPoint = localPt
            if self.captureViewModel.capturePhase == .selecting {
                self.captureViewModel.hoveredWindowRect = self.captureViewModel.detectedWindowRects.first(where: { $0.contains(localPt) })
            }
            return event
        }
        overlayFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            let optDown = event.modifierFlags.contains(.option)
            if optDown && !self.activeOptionTap {
                self.captureViewModel.colorFormatIndex += 1
            }
            self.activeOptionTap = optDown
            return event
        }
    }

    private func removeOverlayMonitors() {
        if let m = overlayMouseMonitor {
            NSEvent.removeMonitor(m)
            overlayMouseMonitor = nil
        }
        if let m = overlayFlagsMonitor {
            NSEvent.removeMonitor(m)
            overlayFlagsMonitor = nil
        }
        activeOptionTap = false
    }

    private func teardownOverlaySession() {
        removeOverlayMonitors()
        releaseOverlayPanel(&overlayPanel)
        releaseOverlayPanel(&annotatorPanel)
        NSCursor.arrow.set()
    }

    private func handleOverlayKeyDown(_ event: NSEvent) -> Bool {
        if captureViewModel.pendingTextLocation != nil {
            if event.keyCode == 53 {
                captureViewModel.pendingTextLocation = nil
                captureViewModel.pendingTextDraft = ""
                return true
            }
            return false
        }

        let mods = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let code = event.keyCode
        let hasSelection = captureViewModel.selectionRect.width >= 4 && captureViewModel.selectionRect.height >= 4

        // Esc: Cancel overlay
        if code == 53 {
            confirmCapture(rect: .zero, annotations: [], action: "cancel")
            return true
        }

        // Return / Keypad Enter: Copy & finish (Screenshot) or Start Recording (Recording mode)
        if (code == 36 || code == 76) && mods.isEmpty && hasSelection {
            if captureViewModel.overlayMode == .recording {
                startLiveRecording(for: captureViewModel.selectionRect)
            } else {
                confirmCapture(rect: captureViewModel.selectionRect, annotations: captureViewModel.annotations, action: "copy")
            }
            return true
        }

        // Cmd+Z: Undo annotation
        if mods == .command && code == 6 {
            captureViewModel.undo()
            return true
        }

        // Cmd+C: Copy selection
        if mods == .command && code == 8 && hasSelection {
            confirmCapture(rect: captureViewModel.selectionRect, annotations: captureViewModel.annotations, action: "copy")
            return true
        }

        // Cmd+S: Save selection
        if mods == .command && code == 1 && hasSelection {
            confirmCapture(rect: captureViewModel.selectionRect, annotations: captureViewModel.annotations, action: "save")
            return true
        }

        // C (without Cmd): Copy pixel color under cursor
        if mods.subtracting(.shift).isEmpty && code == 8 {
            let readout = captureViewModel.formattedColorReadout(at: captureViewModel.cursorPoint, canvasSize: lastOverlayCanvasSize)
            if let onCopy = captureViewModel.onCopyColor {
                onCopy(readout.copyValue)
            } else if !skipSystemPasteboardForTesting {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(readout.copyValue, forType: .string)
            }
            return true
        }

        // R (no modifiers): Restore last selection
        if mods.isEmpty && code == 15 {
            _ = captureViewModel.restoreLastSelection()
            return true
        }

        return false
    }

    private func saveCGImageWithPanelOrDirectory(
        _ cgImage: CGImage,
        format: ScreenshotSaveFormat,
        quality: Double,
        addBorder: Bool,
        snap: SettingsSnapshot
    ) {
        let lang = snap.preferredLanguage
        do {
            let encoded = try ScreenshotExporter.encode(
                cgImage,
                format: format,
                compressionQuality: quality,
                addBorder: addBorder
            )
            let defaultName = "\(ScreenshotExporter.formatFilename(template: snap.screenshotFilenameTemplate)).\(encoded.fileExtension)"
            if skipSystemPasteboardForTesting {
                let url = screenCaptureDirectory.appendingPathComponent(defaultName)
                try FileManager.default.createDirectory(at: screenCaptureDirectory, withIntermediateDirectories: true)
                try encoded.data.write(to: url, options: .atomic)
                lastExportedURL = url
                return
            }

            let panel = NSSavePanel()
            if let ut = UTType(filenameExtension: encoded.fileExtension) {
                panel.allowedContentTypes = [ut]
            } else {
                panel.allowedContentTypes = [.png]
            }
            panel.nameFieldStringValue = defaultName
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? screenCaptureDirectory
            panel.title = OribarL10n.pick(en: "Save Screenshot", zh: "保存截图", language: lang)
            panel.begin { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                do {
                    try encoded.data.write(to: url, options: .atomic)
                    self?.lastExportedURL = url
                    self?.onStatusMessage?(OribarL10n.pick(
                        en: "Saved to \(url.lastPathComponent)",
                        zh: "已保存至 \(url.lastPathComponent)",
                        language: lang
                    ))
                } catch {
                    self?.onStatusMessage?("Save screenshot failed: \(error.localizedDescription)")
                }
            }
        } catch {
            onStatusMessage?("Save screenshot failed: \(error.localizedDescription)")
        }
    }

    private func presentRemoveBackgroundWindow() {
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        let screen = Self.screenContainingMouse()
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 600, height: 440)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = removeBgPanel ?? OribarFloatingPanel(contentRect: frame, level: .floating)
        p.sharingType = .none
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.onCancelOperation = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.onResignKeyCallback = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.setFrame(frame, display: true)
        p.contentView = NSHostingView(rootView: BackgroundRemovalCompareView(viewModel: captureViewModel, tokens: themeManager.tokens, language: lang))
        removeBgPanel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func presentOCRPopoverWindow() {
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = SecondaryPanelGeometry.ocrSize
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = ocrPanel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.sharingType = .none
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.onCancelOperation = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.onResignKeyCallback = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.setFrame(frame, display: true)
        p.contentView = NSHostingView(
            rootView: OCRResultPopoverView(
                viewModel: captureViewModel,
                tokens: themeManager.tokens,
                language: lang,
                onDismiss: { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
            )
        )
        ocrPanel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func presentScreenshotTranslateWindow() {
        let lang = captureModule.settingsStore.snapshot.preferredLanguage
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 560, height: 340)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let p = translateOverlayPanel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.sharingType = .none
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.onCancelOperation = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.onResignKeyCallback = { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
        p.setFrame(frame, display: true)
        p.contentView = NSHostingView(
            rootView: ScreenshotTranslateOverlayView(
                viewModel: captureViewModel,
                tokens: themeManager.tokens,
                language: lang,
                onDismiss: { [weak self] in self?.dismissResultPanelsAndReleaseImages() }
            )
        )
        translateOverlayPanel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func buildAnnotationDocument(
        baseImage: CGImage,
        shapes: [AnnotationShapeDTO],
        selectionSize: CGSize
    ) -> AnnotationDocument {
        let doc = AnnotationDocument(baseImage: baseImage)
        doc.watermark.text = captureViewModel.watermarkText
        doc.watermark.isHidden = !captureViewModel.showWatermark
        doc.beautifier.isEnabled = captureViewModel.beautifyEnabled
        doc.beautifier.padding = BeautifierEdgeInsets(uniform: captureViewModel.beautyPadding)
        doc.beautifier.innerCornerRadius = captureViewModel.beautyCornerRadius

        let sx = CGFloat(baseImage.width) / max(1, selectionSize.width)
        let sy = CGFloat(baseImage.height) / max(1, selectionSize.height)
        let scaleAvg = (sx + sy) / 2.0

        func scaleRect(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * sx, y: r.minY * sy, width: r.width * sx, height: r.height * sy)
        }
        func scalePoint(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: pt.x * sx, y: pt.y * sy)
        }

        for shape in shapes {
            let tool: OribarCapture.AnnotationToolKind = {
                switch shape.tool {
                case .rectangle: return .rectangle
                case .ellipse: return .ellipse
                case .line: return .line
                case .arrow: return .arrow
                case .freehand: return .pen
                case .text: return .text
                case .counter: return .stepNumber
                case .callout: return .remark
                case .mosaic: return .mosaic
                case .watermark: return .watermark
                case .spotlight: return .spotlight
                case .magnifier: return .magnifier
                case .eraser: return .eraser
                case .highlighter: return .highlighter
                default: return .rectangle
                }
            }()
            let color = ColorRGBA(hex: shape.colorHex)
            let hlStyle: HighlighterStyle = {
                switch shape.highlighterVariant {
                case .line: return .flatTranslucent
                case .textSnap: return .markerBarWithDots
                case .freehand: return .roundedMarker
                }
            }()
            let mStyle: MosaicStyle = {
                switch shape.mosaicVariant {
                case .pixelate: return .pixelate
                case .blur: return .gaussianBlur
                case .dotPattern: return .colorfulDots
                case .heartPattern: return .colorfulHearts
                case .flagPattern: return .colorfulFlags
                }
            }()
            let scaledRect = scaleRect(shape.rect)
            let effectiveRect: CGRect = (shape.tool == .callout)
                ? CGRect(
                    origin: scaledRect.origin,
                    size: CGSize(width: max(scaledRect.width, 80), height: max(scaledRect.height, 30))
                )
                : scaledRect
            let element = AnnotationElement(
                kind: tool,
                rect: effectiveRect,
                startPoint: scalePoint(shape.startPoint),
                endPoint: scalePoint(shape.endPoint),
                points: shape.points.map(scalePoint),
                strokeColor: color,
                fillColor: (shape.tool == .callout) ? ColorRGBA(red: color.red, green: color.green, blue: color.blue, alpha: 0.16) : nil,
                lineWidth: shape.lineWidth * scaleAvg,
                dashStyle: shape.isDashed ? .dashed : .solid,
                highlighterStyle: hlStyle,
                mosaicStyle: mStyle,
                text: shape.text,
                stepNumber: shape.counterNumber
            )
            doc.add(element)
        }
        return doc
    }
}

@MainActor
final class CaptureOverlayPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?
    var onCancelOperation: (() -> Void)?

    init(contentRect: CGRect, level panelLevel: NSWindow.Level = .screenSaver) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = panelLevel
        self.animationBehavior = .none
        self.becomesKeyOnlyIfNeeded = false
        self.acceptsMouseMovedEvents = true
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.hasShadow = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { !ignoresMouseEvents }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancelOperation?()
    }
}
