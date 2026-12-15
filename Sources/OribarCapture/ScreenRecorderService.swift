import AVFoundation
import Combine
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

// MARK: - Recording Configuration & State Models

public enum RecordingOutputMode: String, Codable, Hashable, Sendable, CaseIterable {
    case mp4
    case gif
}

public enum RecordingCaptureTarget: Hashable, Sendable {
    case fullscreen(displayID: CGDirectDisplayID)
    case region(rect: CGRect, displayID: CGDirectDisplayID)
    case window(windowID: CGWindowID)
}

public enum ClickAnimationStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case none
    case darkRing
    case blueRing
    case starburst
}

public struct ClickAnimationEvent: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let location: CGPoint
    public let style: ClickAnimationStyle
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        location: CGPoint,
        style: ClickAnimationStyle,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.location = location
        self.style = style
        self.timestamp = timestamp
    }
}

public struct ScreenRecordingConfiguration: Hashable, Sendable {
    public var mode: RecordingOutputMode
    public var target: RecordingCaptureTarget
    public var outputURL: URL
    public var fps: Int
    public var capturesSystemAudio: Bool
    public var capturesMicrophone: Bool
    public var microphoneDeviceID: String?
    public var capturesCameraPiP: Bool
    public var cameraDeviceID: String?
    public var clickAnimationStyle: ClickAnimationStyle
    public var showKeystrokeHUD: Bool
    public var showsCursor: Bool
    public var gifLoopCount: Int
    public var gifMaxWidth: Int?
    /// Window IDs (e.g. the recorder's own HUD / toolbar panels) excluded from fullscreen & region capture.
    public var excludingWindowIDs: Set<CGWindowID>
    /// Upper bound on buffered GIF frames to cap memory usage during long GIF recordings.
    public var maxGIFFrames: Int

    public init(
        mode: RecordingOutputMode = .mp4,
        target: RecordingCaptureTarget = .fullscreen(displayID: CGMainDisplayID()),
        outputURL: URL,
        fps: Int = 30,
        capturesSystemAudio: Bool = false,
        capturesMicrophone: Bool = false,
        microphoneDeviceID: String? = nil,
        capturesCameraPiP: Bool = false,
        cameraDeviceID: String? = nil,
        clickAnimationStyle: ClickAnimationStyle = .blueRing,
        showKeystrokeHUD: Bool = false,
        showsCursor: Bool = true,
        gifLoopCount: Int = 0,
        gifMaxWidth: Int? = 1280,
        excludingWindowIDs: Set<CGWindowID> = [],
        maxGIFFrames: Int = 600
    ) {
        self.mode = mode
        self.target = target
        self.outputURL = outputURL
        self.fps = min(60, max(1, fps))
        self.capturesSystemAudio = capturesSystemAudio
        self.capturesMicrophone = capturesMicrophone
        self.microphoneDeviceID = microphoneDeviceID
        self.capturesCameraPiP = capturesCameraPiP
        self.cameraDeviceID = cameraDeviceID
        self.clickAnimationStyle = clickAnimationStyle
        self.showKeystrokeHUD = showKeystrokeHUD
        self.showsCursor = showsCursor
        self.gifLoopCount = max(0, gifLoopCount)
        self.gifMaxWidth = gifMaxWidth
        self.excludingWindowIDs = excludingWindowIDs
        self.maxGIFFrames = max(1, maxGIFFrames)
    }
}

public enum RecordingState: Hashable, Sendable {
    case idle
    case preparing
    case recording(startedAt: Date)
    case paused
    case finalizing
    case completed(URL)
    case failed(String)
}

public struct ScreenRecordingResult: Hashable, Sendable {
    public let outputURL: URL
    public let mode: RecordingOutputMode
    public let frameCount: Int
    public let durationSeconds: TimeInterval
    public let pixelSize: CGSize

    public init(
        outputURL: URL,
        mode: RecordingOutputMode,
        frameCount: Int,
        durationSeconds: TimeInterval,
        pixelSize: CGSize
    ) {
        self.outputURL = outputURL
        self.mode = mode
        self.frameCount = frameCount
        self.durationSeconds = durationSeconds
        self.pixelSize = pixelSize
    }
}

public enum ScreenRecorderError: Error, LocalizedError, Sendable, Equatable {
    case permissionDenied
    case alreadyRecording
    case notRecording
    case targetUnavailable(String)
    case writerInitializationFailed(String)
    case noFramesCaptured
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required to record the screen."
        case .alreadyRecording:
            return "A screen recording session is already active."
        case .notRecording:
            return "No active screen recording session."
        case .targetUnavailable(let reason):
            return "Recording target unavailable: \(reason)"
        case .writerInitializationFailed(let reason):
            return "AVAssetWriter failed to initialize: \(reason)"
        case .noFramesCaptured:
            return "No video frames were captured during the recording session."
        case .exportFailed(let reason):
            return "Recording export failed: \(reason)"
        }
    }
}

// MARK: - VideoFrameWriter (AVAssetWriter MP4 Pipeline)

/// Encodes `[CGImage]` frames into an H.264 `.mp4` movie file using `AVAssetWriter`.
public enum VideoFrameWriter {
    public static func writeMP4(
        frames: [CGImage],
        fps: Int = 30,
        outputURL: URL
    ) async throws -> ScreenRecordingResult {
        guard let first = frames.first else {
            throw ScreenRecorderError.noFramesCaptured
        }

        let width = first.width % 2 == 0 ? first.width : max(2, first.width - 1)
        let height = first.height % 2 == 0 ? first.height : max(2, first.height - 1)
        let clampedFPS = min(60, max(1, fps))

        let fm = FileManager.default
        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: outputURL.path) {
            try fm.removeItem(at: outputURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw ScreenRecorderError.writerInitializationFailed(error.localizedDescription)
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(800_000, width * height * 6),
                AVVideoExpectedSourceFrameRateKey: clampedFPS
            ]
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        guard writer.canAdd(input) else {
            throw ScreenRecorderError.writerInitializationFailed("Cannot add H.264 video input to AVAssetWriter.")
        }
        writer.add(input)

        guard writer.startWriting() else {
            throw ScreenRecorderError.writerInitializationFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(clampedFPS))

        for (index, frame) in frames.enumerated() {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let pixelBuffer = makePixelBuffer(from: frame, width: width, height: height, pool: adaptor.pixelBufferPool) else {
                throw ScreenRecorderError.exportFailed("Failed to allocate CVPixelBuffer for frame \(index).")
            }
            let pts = CMTimeMultiply(frameDuration, multiplier: Int32(index))
            if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
                throw ScreenRecorderError.exportFailed(writer.error?.localizedDescription ?? "Failed to append frame \(index).")
            }
        }

        input.markAsFinished()
        await writer.finishWriting()

        if writer.status == .failed {
            throw ScreenRecorderError.exportFailed(writer.error?.localizedDescription ?? "Unknown AVAssetWriter failure.")
        }

        return ScreenRecordingResult(
            outputURL: outputURL,
            mode: .mp4,
            frameCount: frames.count,
            durationSeconds: Double(frames.count) / Double(clampedFPS),
            pixelSize: CGSize(width: width, height: height)
        )
    }

    static func makePixelBuffer(
        from image: CGImage,
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        } else {
            let attrs: [CFString: Any] = [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ]
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &buffer
            )
        }
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }
}

// MARK: - ScreenRecorderService (ScreenCaptureKit SCStream + AVAssetWriter / GIF)

public final class ScreenRecorderService: NSObject, ObservableObject, @unchecked Sendable {
    @Published public private(set) var state: RecordingState = .idle
    @Published public private(set) var activeKeystrokeText: String = ""
    @Published public private(set) var recentClickEvents: [ClickAnimationEvent] = []
    /// Result of the most recent successful `stopRecording()`; reset to `nil` when a new recording starts.
    public private(set) var lastResult: ScreenRecordingResult? {
        get { stateLock.withLock { _lastResult } }
        set { stateLock.withLock { _lastResult = newValue } }
    }
    private var _lastResult: ScreenRecordingResult?

    private let sampleQueue = DispatchQueue(label: "io.oribar.capture.recorder.stream")
    private let stateLock = NSLock()

    private var stream: SCStream?
    private var activeConfig: ScreenRecordingConfiguration?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var isPaused = false
    private var startedAt: Date?
    private var capturedFrameCount = 0
    private var resolvedPixelSize: CGSize = .zero
    private var gifFrames: [CGImage] = []
    private var lastGIFFrameTimestamp: CFAbsoluteTime = 0
    /// Shared GPU-backed context reused for every GIF frame conversion (avoids per-frame allocation).
    private let gifCIContext = CIContext(options: [.useSoftwareRenderer: false])

    public override init() {
        super.init()
    }

    public func hasScreenRecordingAccess() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public func availablePresetSizes() -> [CGSize] {
        [
            CGSize(width: 1280, height: 900),
            CGSize(width: 1280, height: 720),
            CGSize(width: 1920, height: 1080),
            CGSize(width: 1440, height: 900)
        ]
    }

    public func availableAudioInputDevices() -> [(id: String, name: String)] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return discovery.devices.map { ($0.uniqueID, $0.localizedName) }
    }

    public func availableVideoInputDevices() -> [(id: String, name: String)] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices.map { ($0.uniqueID, $0.localizedName) }
    }

    public func recordClickEvent(at location: CGPoint) {
        let style = stateLock.withLock { activeConfig?.clickAnimationStyle ?? .none }
        guard style != .none else { return }
        let event = ClickAnimationEvent(location: location, style: style)
        DispatchQueue.main.async {
            self.recentClickEvents.append(event)
            if self.recentClickEvents.count > 12 {
                self.recentClickEvents.removeFirst(self.recentClickEvents.count - 12)
            }
        }
    }

    public func updateKeystrokeHUD(_ keysText: String) {
        let show = stateLock.withLock { activeConfig?.showKeystrokeHUD ?? false }
        guard show else { return }
        DispatchQueue.main.async {
            self.activeKeystrokeText = keysText
        }
    }

    public func startRecording(configuration: ScreenRecordingConfiguration) async throws {
        guard CGPreflightScreenCaptureAccess() else {
            updateState(.failed("Screen Recording permission required"))
            throw ScreenRecorderError.permissionDenied
        }

        let alreadyActive = stateLock.withLock { stream != nil }
        guard !alreadyActive else {
            throw ScreenRecorderError.alreadyRecording
        }

        lastResult = nil
        updateState(.preparing)

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            updateState(.failed(error.localizedDescription))
            throw ScreenRecorderError.targetUnavailable(error.localizedDescription)
        }

        let (filter, sourceSize, targetDisplayID) = try resolveFilterAndSize(
            target: configuration.target,
            content: content,
            excludingWindowIDs: configuration.excludingWindowIDs
        )

        let scale = resolveDisplayScale(displayID: targetDisplayID)
        var pixelW = max(2, Int((sourceSize.width * scale).rounded()))
        var pixelH = max(2, Int((sourceSize.height * scale).rounded()))
        if pixelW % 2 != 0 { pixelW += 1 }
        if pixelH % 2 != 0 { pixelH += 1 }

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = pixelW
        streamConfig.height = pixelH
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(configuration.fps))
        streamConfig.showsCursor = configuration.showsCursor
        streamConfig.capturesAudio = configuration.capturesSystemAudio && configuration.mode == .mp4
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA

        var capturesMicrophone = false
        if #available(macOS 15.0, *), configuration.capturesMicrophone, configuration.mode == .mp4 {
            streamConfig.captureMicrophone = true
            if let devID = configuration.microphoneDeviceID, !devID.isEmpty {
                streamConfig.microphoneCaptureDeviceID = devID
            }
            capturesMicrophone = true
        }

        if case .region(let rect, _) = configuration.target {
            streamConfig.sourceRect = rect.standardized
        }

        if configuration.mode == .mp4 {
            try setupAssetWriter(
                outputURL: configuration.outputURL,
                width: pixelW,
                height: pixelH,
                fps: configuration.fps,
                includeAudio: configuration.capturesSystemAudio,
                includeMicrophone: capturesMicrophone
            )
        } else {
            stateLock.withLock {
                gifFrames.removeAll()
                lastGIFFrameTimestamp = 0
            }
        }

        let newStream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        let startDate = Date()
        do {
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            if configuration.capturesSystemAudio && configuration.mode == .mp4 {
                try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            }
            if #available(macOS 15.0, *), capturesMicrophone {
                try newStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue)
            }

            stateLock.withLock {
                self.stream = newStream
                self.activeConfig = configuration
                self.sessionStarted = false
                self.isPaused = false
                self.startedAt = startDate
                self.capturedFrameCount = 0
                self.resolvedPixelSize = CGSize(width: pixelW, height: pixelH)
            }

            try await newStream.startCapture()
            updateState(.recording(startedAt: startDate))
        } catch {
            resetSessionState()
            updateState(.failed(error.localizedDescription))
            throw error
        }
    }

    public func pauseRecording() {
        stateLock.withLock {
            guard stream != nil else { return }
            isPaused = true
        }
        updateState(.paused)
    }

    public func resumeRecording() {
        let start = stateLock.withLock { () -> Date? in
            guard stream != nil else { return nil }
            isPaused = false
            return startedAt ?? Date()
        }
        if let start {
            updateState(.recording(startedAt: start))
        }
    }

    @discardableResult
    public func stopRecording() async throws -> ScreenRecordingResult {
        let (activeStream, config, startDate) = stateLock.withLock {
            (stream, activeConfig, startedAt)
        }
        guard let activeStream, let config else {
            throw ScreenRecorderError.notRecording
        }

        updateState(.finalizing)
        try? await activeStream.stopCapture()

        let duration = startDate.map { Date().timeIntervalSince($0) } ?? 0

        if config.mode == .mp4 {
            let (writer, vInput, aInput, mInput, frameCount, pixelSize) = stateLock.withLock {
                (assetWriter, videoInput, audioInput, micAudioInput, capturedFrameCount, resolvedPixelSize)
            }
            defer { resetSessionState() }

            guard frameCount > 0, let writer else {
                updateState(.failed("No video frames captured"))
                throw ScreenRecorderError.noFramesCaptured
            }

            vInput?.markAsFinished()
            aInput?.markAsFinished()
            mInput?.markAsFinished()
            await writer.finishWriting()

            if writer.status == .failed {
                let message = writer.error?.localizedDescription ?? "AVAssetWriter finalization failed."
                updateState(.failed(message))
                throw ScreenRecorderError.exportFailed(message)
            }

            let result = ScreenRecordingResult(
                outputURL: config.outputURL,
                mode: .mp4,
                frameCount: frameCount,
                durationSeconds: duration,
                pixelSize: pixelSize
            )
            lastResult = result
            updateState(.completed(config.outputURL))
            return result
        } else {
            let frames = stateLock.withLock { gifFrames }
            let pixelSize = stateLock.withLock { resolvedPixelSize }
            resetSessionState()

            guard !frames.isEmpty else {
                updateState(.failed("No GIF frames captured"))
                throw ScreenRecorderError.noFramesCaptured
            }

            let options = GIFEncodingOptions(
                fps: Double(config.fps),
                loopCount: config.gifLoopCount,
                maxDimension: config.gifMaxWidth
            )
            let url = try GIFEncoder.encodeToFile(
                frames: frames,
                outputURL: config.outputURL,
                options: options
            )
            let result = ScreenRecordingResult(
                outputURL: url,
                mode: .gif,
                frameCount: frames.count,
                durationSeconds: duration,
                pixelSize: pixelSize
            )
            lastResult = result
            updateState(.completed(url))
            return result
        }
    }

    // MARK: Private Setup & Helpers

    private func setupAssetWriter(
        outputURL: URL,
        width: Int,
        height: Int,
        fps: Int,
        includeAudio: Bool,
        includeMicrophone: Bool = false
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: outputURL.path) {
            try fm.removeItem(at: outputURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw ScreenRecorderError.writerInitializationFailed(error.localizedDescription)
        }

        let vSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(1_500_000, width * height * 6),
                AVVideoExpectedSourceFrameRateKey: fps
            ]
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: vSettings)
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else {
            throw ScreenRecorderError.writerInitializationFailed("Cannot add video writer input.")
        }
        writer.add(vInput)

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000
        ]

        var aInput: AVAssetWriterInput?
        if includeAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                aInput = input
            }
        }

        // Dedicated AAC track for the microphone so its PTS / native format never
        // collides with the system-audio track.
        var mInput: AVAssetWriterInput?
        if includeMicrophone {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                mInput = input
            }
        }

        guard writer.startWriting() else {
            throw ScreenRecorderError.writerInitializationFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }

        stateLock.withLock {
            self.assetWriter = writer
            self.videoInput = vInput
            self.audioInput = aInput
            self.micAudioInput = mInput
        }
    }

    private func resolveFilterAndSize(
        target: RecordingCaptureTarget,
        content: SCShareableContent,
        excludingWindowIDs: Set<CGWindowID> = []
    ) throws -> (SCContentFilter, CGSize, CGDirectDisplayID) {
        let excludedWindows = excludingWindowIDs.isEmpty
            ? []
            : content.windows.filter { excludingWindowIDs.contains($0.windowID) }

        switch target {
        case .fullscreen(let displayID):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                throw ScreenRecorderError.targetUnavailable("No active SCDisplay available.")
            }
            return (
                SCContentFilter(display: display, excludingWindows: excludedWindows),
                CGSize(width: CGFloat(display.width), height: CGFloat(display.height)),
                display.displayID
            )

        case .region(let rect, let displayID):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                throw ScreenRecorderError.targetUnavailable("No active SCDisplay available.")
            }
            let clamped = rect.standardized
            guard clamped.width >= 8, clamped.height >= 8 else {
                throw ScreenRecorderError.targetUnavailable("Recording region too small.")
            }
            return (
                SCContentFilter(display: display, excludingWindows: excludedWindows),
                clamped.size,
                display.displayID
            )

        case .window(let windowID):
            guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
                throw ScreenRecorderError.targetUnavailable("Window \(windowID) not found.")
            }
            return (
                SCContentFilter(desktopIndependentWindow: scWindow),
                scWindow.frame.size,
                CGMainDisplayID()
            )
        }
    }

    private func resolveDisplayScale(displayID: CGDirectDisplayID) -> CGFloat {
        if let mode = CGDisplayCopyDisplayMode(displayID), mode.width > 0 {
            let scale = CGFloat(mode.pixelWidth) / CGFloat(mode.width)
            if scale >= 1.0 { return scale }
        }
        return 2.0
    }

    private func resetSessionState() {
        stateLock.withLock {
            stream = nil
            activeConfig = nil
            assetWriter = nil
            videoInput = nil
            audioInput = nil
            micAudioInput = nil
            sessionStarted = false
            isPaused = false
            startedAt = nil
            capturedFrameCount = 0
            gifFrames.removeAll()
        }
    }

    private func updateState(_ newState: RecordingState) {
        DispatchQueue.main.async {
            self.state = newState
        }
    }
}

// MARK: - SCStreamOutput & SCStreamDelegate

extension ScreenRecorderService: SCStreamOutput, SCStreamDelegate {
    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of outputType: SCStreamOutputType
    ) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }

        let (config, paused) = stateLock.withLock { (activeConfig, isPaused) }
        guard let config, !paused else { return }

        switch outputType {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let firstAttachment = attachments.first,
                  let statusRaw = firstAttachment[SCStreamFrameInfo.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete else {
                return
            }

            if config.mode == .mp4 {
                appendVideoSample(sampleBuffer)
            } else {
                appendGIFSample(sampleBuffer, fps: config.fps, maxFrames: config.maxGIFFrames)
            }

        case .audio:
            guard config.mode == .mp4 else { return }
            let (aInput, started) = stateLock.withLock { (audioInput, sessionStarted) }
            if started, let aInput, aInput.isReadyForMoreMediaData {
                aInput.append(sampleBuffer)
            }

        case .microphone:
            guard config.mode == .mp4 else { return }
            let (mInput, started) = stateLock.withLock { (micAudioInput, sessionStarted) }
            if started, let mInput, mInput.isReadyForMoreMediaData {
                mInput.append(sampleBuffer)
            }

        @unknown default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        updateState(.failed(error.localizedDescription))
        resetSessionState()
    }

    private func appendVideoSample(_ sampleBuffer: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        stateLock.lock()
        guard let writer = assetWriter, let vInput = videoInput else {
            stateLock.unlock()
            return
        }
        if !sessionStarted {
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }
        let ready = vInput.isReadyForMoreMediaData
        stateLock.unlock()

        if ready && vInput.append(sampleBuffer) {
            stateLock.withLock { capturedFrameCount += 1 }
        }
    }

    private func appendGIFSample(_ sampleBuffer: CMSampleBuffer, fps: Int, maxFrames: Int) {
        let now = CFAbsoluteTimeGetCurrent()
        let minInterval = 1.0 / Double(max(1, fps))

        let shouldAccept = stateLock.withLock { () -> Bool in
            guard gifFrames.count < maxFrames else { return false }
            if now - lastGIFFrameTimestamp >= minInterval * 0.85 {
                lastGIFFrameTimestamp = now
                return true
            }
            return false
        }
        guard shouldAccept, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = gifCIContext.createCGImage(ciImage, from: ciImage.extent) else {
            return
        }
        stateLock.lock()
        // Re-check the cap under the lock: conversion happened outside it.
        guard gifFrames.count < maxFrames else {
            stateLock.unlock()
            return
        }
        gifFrames.append(cgImage)
        capturedFrameCount += 1
        stateLock.unlock()
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
