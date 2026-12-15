import AppKit
import Foundation
import OribarCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Screenshot Selection, Magnifier & Annotation Canvas

public struct ScreenshotOverlayView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let showLoupe: Bool
    public let canvasSize: CGSize
    public let language: String

    private enum SelectionHandle: CaseIterable {
        case topLeft, top, topRight
        case left, right
        case bottomLeft, bottom, bottomRight
    }

    private enum OverlayInteractionMode: Equatable {
        case none
        case drawingSelection(start: CGPoint)
        case movingSelection(start: CGPoint, initialRect: CGRect)
        case resizingSelection(handle: SelectionHandle, start: CGPoint, initialRect: CGRect)
        case drawingAnnotation(tool: AnnotationToolKind, start: CGPoint, current: CGPoint, points: [CGPoint])
        case erasing
    }

    @UIState private var interactionMode: OverlayInteractionMode = .none
    @UIState private var lastClickTime: TimeInterval = 0
    @UIState private var lastClickPoint: CGPoint = .zero
    @UIState private var hoveredModeChip: CaptureOverlayMode?

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        showLoupe: Bool = true,
        canvasSize: CGSize = CGSize(width: 960, height: 600),
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.showLoupe = showLoupe
        self.canvasSize = canvasSize
        self.language = language
    }

    private var hasSelection: Bool {
        viewModel.selectionRect.width >= 4 && viewModel.selectionRect.height >= 4
    }

    private var activeVisualCutoutRect: CGRect? {
        if hasSelection {
            return viewModel.selectionRect
        }
        if viewModel.capturePhase == .selecting, let hovered = viewModel.hoveredWindowRect {
            return hovered
        }
        return nil
    }

    private var shouldShowLoupe: Bool {
        guard showLoupe else { return false }
        if isOffscreenSnapshot { return true }
        if viewModel.capturePhase == .selecting { return true }
        switch interactionMode {
        case .drawingSelection, .resizingSelection: return true
        default: return false
        }
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            // Backdrop image or studio wallpaper
            backdropLayer

            // Dark scrim outside selection marquee (or hovered window highlight)
            Canvas { ctx, size in
                var outer = Path(CGRect(origin: .zero, size: size))
                if let cutout = activeVisualCutoutRect {
                    outer.addRect(cutout)
                }
                ctx.fill(outer, with: .color(Color.black.opacity(0.42)), style: FillStyle(eoFill: true))
            }
            .allowsHitTesting(false)

            // Hovered window dashed outline before dragging a region
            if !hasSelection, viewModel.capturePhase == .selecting, let hovered = viewModel.hoveredWindowRect {
                let outlineColor = viewModel.overlayMode == .recording ? Color(hex: "#FF3B30") : Color(hex: "#06B6D4")
                Rectangle()
                    .stroke(outlineColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .frame(width: hovered.width, height: hovered.height)
                    .offset(x: hovered.minX, y: hovered.minY)
                    .allowsHitTesting(false)

                Text("\(Int(hovered.width)) × \(Int(hovered.height)) · \(OribarL10n.pick(en: "Click to select window", zh: "单击选中窗口", language: language))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.75)))
                    .offset(x: hovered.minX + 6, y: max(viewModel.topSafeInset, hovered.minY - 26))
                    .allowsHitTesting(false)
            }

            // Beautify border preview when enabled
            if hasSelection && viewModel.beautifyEnabled {
                RoundedRectangle(cornerRadius: max(4, viewModel.beautyCornerRadius), style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 3
                    )
                    .frame(width: viewModel.selectionRect.width, height: viewModel.selectionRect.height)
                    .offset(x: viewModel.selectionRect.minX, y: viewModel.selectionRect.minY)
                    .allowsHitTesting(false)
            }

            // Vector annotations clipped inside selection rect (includes live drag preview)
            if hasSelection {
                annotationCanvas
                    .frame(width: viewModel.selectionRect.width, height: viewModel.selectionRect.height)
                    .clipShape(Rectangle())
                    .offset(x: viewModel.selectionRect.minX, y: viewModel.selectionRect.minY)
                    .allowsHitTesting(false)
            }

            // Unified non-conflicting canvas pointer controller (select / move / resize / annotate)
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            handleCanvasDragChanged(value)
                        }
                        .onEnded { value in
                            handleCanvasDragEnded(value)
                        }
                )

            // Top-center Lark-style mode switcher & notch-safe guidance banner
            if !isOffscreenSnapshot {
                VStack(spacing: 8) {
                    if (!hasSelection || viewModel.capturePhase == .selecting) && viewModel.pendingOverlayAction == nil {
                        larkModeSwitcherPill
                    }
                    phaseGuidancePill
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.top, max(viewModel.topSafeInset, 0) + 12)
            }

            // Selection Border & 8 Resize Handles
            if hasSelection {
                selectionMarqueeFrame

                // Dimension Telemetry Badge
                Text("\(Int(viewModel.selectionRect.width)) × \(Int(viewModel.selectionRect.height))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.75)))
                    .offset(x: viewModel.selectionRect.minX + 6, y: max(viewModel.topSafeInset, viewModel.selectionRect.minY - 26))
                    .allowsHitTesting(false)
            }

            // Pixel Magnifier Loupe (auto-flip left/top when near canvas edges)
            if shouldShowLoupe {
                let loupeW: CGFloat = 136
                let loupeH: CGFloat = 132
                let lx = (viewModel.cursorPoint.x + 18 + loupeW > canvasSize.width - 8)
                    ? max(8, viewModel.cursorPoint.x - loupeW - 18)
                    : max(8, viewModel.cursorPoint.x + 18)
                let ly = (viewModel.cursorPoint.y + 18 + loupeH > canvasSize.height - 8)
                    ? max(viewModel.topSafeInset, viewModel.cursorPoint.y - loupeH - 18)
                    : max(viewModel.topSafeInset, viewModel.cursorPoint.y + 18)
                pixelMagnifierLoupe
                    .offset(x: lx, y: ly)
                    .allowsHitTesting(false)
            }

            // Two-row Floating Annotation Toolbar or Recording Selection Toolbar positioned smartly around selection
            if hasSelection {
                if !isOffscreenSnapshot && viewModel.overlayMode == .recording {
                    let recPos = smartToolbarOrigin(estWidth: viewModel.recordingFormat == .mp4 ? 390 : 320, estHeight: 46)
                    RecordingSelectionToolbarView(viewModel: viewModel, tokens: tokens, language: language)
                        .offset(x: recPos.x, y: recPos.y)
                } else {
                    let toolbarPos = smartToolbarOrigin(estWidth: 650, estHeight: 94)
                    ScreenshotAnnotationToolbarView(viewModel: viewModel, tokens: tokens, language: language)
                        .offset(x: toolbarPos.x, y: toolbarPos.y)
                }
            }

            // Inline Text / Callout Input Popover
            if let textLocal = viewModel.pendingTextLocation, hasSelection {
                inlineTextEditorPopover(at: textLocal)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .ignoresSafeArea()
    }

    private var larkModeSwitcherPill: some View {
        HStack(spacing: 2) {
            modeChip(mode: .screenshot, icon: "camera.viewfinder", title: OribarL10n.pick(en: "Screenshot", zh: "截图", language: language))
            modeChip(mode: .recording, icon: "video.fill", title: OribarL10n.pick(en: "Record", zh: "录屏", language: language))
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.76)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.26), radius: 8, y: 3)
    }

    private func modeChip(mode: CaptureOverlayMode, icon: String, title: String) -> some View {
        let active = (viewModel.overlayMode == mode)
        let hovered = (hoveredModeChip == mode)
        let activeFill = (mode == .recording) ? Color(hex: "#FF3B30") : Color(hex: "#0284C7")
        let chipFill = active ? activeFill : (hovered ? Color.white.opacity(0.14) : Color.clear)
        return Button {
            viewModel.pendingOverlayAction = nil
            viewModel.overlayMode = mode
            if mode == .recording {
                viewModel.activeAnnotationTool = nil
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(active ? .white : .white.opacity(hovered ? 0.96 : 0.78))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(chipFill))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHover in
            hoveredModeChip = isHover ? mode : (hoveredModeChip == mode ? nil : hoveredModeChip)
        }
    }

    private var phaseGuidancePill: some View {
        let msg: String = {
            if viewModel.pendingOverlayAction == "ocr" {
                return OribarL10n.pick(
                    en: "Drag region or click window to recognize text · Esc cancel",
                    zh: "拖拽框选或单击窗口识别文字 · Esc 取消",
                    language: language
                )
            }
            if viewModel.pendingOverlayAction == "screenshotTranslate" {
                return OribarL10n.pick(
                    en: "Drag region or click window to translate · Esc cancel",
                    zh: "拖拽框选或单击窗口截图翻译 · Esc 取消",
                    language: language
                )
            }
            if viewModel.overlayMode == .recording {
                if !hasSelection || viewModel.capturePhase == .selecting {
                    return OribarL10n.pick(
                        en: "Drag region or click window to record · R restore last · Switch mode above · Esc cancel",
                        zh: "拖拽框选或单击窗口选择录屏区域 · R 恢复上次选区 · 上方可切回截图 · Esc 取消",
                        language: language
                    )
                }
                return OribarL10n.pick(
                    en: "Drag edges to resize · Choose MP4/GIF & Audio below · Enter start recording · Esc cancel",
                    zh: "拖动边框调整录屏范围 · 下方切换 MP4/GIF 与音频 · Enter 开始录制 · Esc 取消",
                    language: language
                )
            }
            if !hasSelection || viewModel.capturePhase == .selecting {
                return OribarL10n.pick(
                    en: "Drag to select region · Click to pick window · R restore last · C copy color · ⌥ format · Esc cancel",
                    zh: "拖拽框选区域 · 单击选中窗口 · R 恢复上次选区 · C 复制色值 · ⌥ 切换格式 · Esc 取消",
                    language: language
                )
            }
            if viewModel.activeAnnotationTool != nil {
                return OribarL10n.pick(
                    en: "Drag inside selection to annotate · Drag handles to resize · ⌘Z undo · ⌘S save · Enter copy · Esc cancel",
                    zh: "在选区内拖拽标注 · 拖动边角可调大小 · ⌘Z 撤销 · ⌘S 保存 · Enter 复制 · Esc 取消",
                    language: language
                )
            }
            return OribarL10n.pick(
                en: "Drag inside to move · Drag corners to resize · Pick tool below · Double-click or Enter copy · ⌘S save",
                zh: "拖动选区可移动 · 边角可调大小 · 点击下方工具标注 · 双击或 Enter 复制 · ⌘S 保存",
                language: language
            )
        }()
        return Text(msg)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.black.opacity(0.72)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(0.22), radius: 6, y: 2)
    }

    private func inlineTextEditorPopover(at localPt: CGPoint) -> some View {
        let absX = max(16, min(canvasSize.width - 260, viewModel.selectionRect.minX + localPt.x))
        let absY = max(16, min(canvasSize.height - 64, viewModel.selectionRect.minY + localPt.y - 16))
        return HStack(spacing: 6) {
            TextField(
                OribarL10n.pick(en: "Enter text…", zh: "输入标注文字…", language: language),
                text: $viewModel.pendingTextDraft
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 170)
            .onSubmit {
                commitPendingText(at: localPt)
            }

            Button {
                commitPendingText(at: localPt)
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundColor(Color(hex: "#0284C7"))
            }
            .buttonStyle(.plain)

            Button {
                viewModel.pendingTextLocation = nil
                viewModel.pendingTextDraft = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .oribarSurface(tokens: tokens, cornerRadius: 10)
        .shadow(color: Color.black.opacity(0.24), radius: 8, y: 3)
        .offset(x: absX, y: absY)
    }

    private func commitPendingText(at localPt: CGPoint) {
        let trimmed = viewModel.pendingTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.pendingTextLocation = nil
        viewModel.pendingTextDraft = ""
        guard !trimmed.isEmpty else { return }
        let width = max(80, CGFloat(trimmed.count) * 11 + 20)
        viewModel.pushAnnotation(
            AnnotationShapeDTO(
                tool: viewModel.pendingTextTool,
                rect: CGRect(x: localPt.x, y: localPt.y, width: width, height: 30),
                startPoint: localPt,
                endPoint: CGPoint(x: localPt.x + width, y: localPt.y + 30),
                colorHex: viewModel.activeColorHex,
                lineWidth: viewModel.strokeWidth,
                text: trimmed
            )
        )
    }

    private func smartToolbarOrigin(estWidth: CGFloat = 650, estHeight: CGFloat = 94) -> CGPoint {
        let minTop = max(12, viewModel.topSafeInset)
        let x = max(12, min(canvasSize.width - estWidth - 12, viewModel.selectionRect.midX - estWidth / 2))
        let belowY = viewModel.selectionRect.maxY + 10
        if belowY + estHeight <= canvasSize.height - 10 {
            return CGPoint(x: x, y: max(minTop, belowY))
        }
        let aboveY = viewModel.selectionRect.minY - estHeight - 10
        if aboveY >= minTop {
            return CGPoint(x: x, y: aboveY)
        }
        let insideBottomY = max(minTop, min(canvasSize.height - estHeight - 12, viewModel.selectionRect.maxY - estHeight - 12))
        return CGPoint(x: x, y: insideBottomY)
    }

    // MARK: - Pointer State Machine

    private func clampPoint(_ pt: CGPoint, to size: CGSize) -> CGPoint {
        CGPoint(
            x: max(0, min(size.width, pt.x)),
            y: max(0, min(size.height, pt.y))
        )
    }

    private func handleCanvasDragChanged(_ value: DragGesture.Value) {
        let clampedLoc = clampPoint(value.location, to: canvasSize)
        viewModel.cursorPoint = clampedLoc

        if interactionMode == .none {
            beginInteraction(at: clampPoint(value.startLocation, to: canvasSize))
        }

        switch interactionMode {
        case .none:
            break
        case .drawingSelection(let start):
            var target = clampedLoc
            if NSEvent.modifierFlags.contains(.shift) {
                let dx = target.x - start.x
                let dy = target.y - start.y
                let side = max(abs(dx), abs(dy))
                target = clampPoint(
                    CGPoint(x: start.x + (dx >= 0 ? side : -side), y: start.y + (dy >= 0 ? side : -side)),
                    to: canvasSize
                )
            }
            viewModel.selectionRect = CGRect(
                x: min(start.x, target.x),
                y: min(start.y, target.y),
                width: abs(target.x - start.x),
                height: abs(target.y - start.y)
            )
        case .movingSelection(let start, let initial):
            let dx = clampedLoc.x - start.x
            let dy = clampedLoc.y - start.y
            let nx = max(0, min(canvasSize.width - initial.width, initial.minX + dx))
            let ny = max(0, min(canvasSize.height - initial.height, initial.minY + dy))
            viewModel.selectionRect = CGRect(x: nx, y: ny, width: initial.width, height: initial.height)
        case .resizingSelection(let handle, _, let initial):
            viewModel.selectionRect = resizedRect(from: initial, handle: handle, to: clampedLoc)
        case .drawingAnnotation(let tool, let start, _, var points):
            let localCur = clampPoint(
                CGPoint(x: clampedLoc.x - viewModel.selectionRect.minX, y: clampedLoc.y - viewModel.selectionRect.minY),
                to: viewModel.selectionRect.size
            )
            if tool == .freehand {
                if let last = points.last {
                    if hypot(localCur.x - last.x, localCur.y - last.y) >= 2.0 {
                        points.append(localCur)
                    }
                } else {
                    points.append(localCur)
                }
            }
            interactionMode = .drawingAnnotation(tool: tool, start: start, current: localCur, points: points)
        case .erasing:
            let localCur = CGPoint(x: clampedLoc.x - viewModel.selectionRect.minX, y: clampedLoc.y - viewModel.selectionRect.minY)
            _ = viewModel.eraseAnnotations(near: localCur)
        }
    }

    private func handleCanvasDragEnded(_ value: DragGesture.Value) {
        let clampedLoc = clampPoint(value.location, to: canvasSize)
        viewModel.cursorPoint = clampedLoc
        if interactionMode == .none {
            beginInteraction(at: clampPoint(value.startLocation, to: canvasSize))
        }

        let currentMode = interactionMode
        interactionMode = .none

        switch currentMode {
        case .none:
            break
        case .drawingSelection(let start):
            let dist = hypot(clampedLoc.x - start.x, clampedLoc.y - start.y)
            if dist < 4 {
                if viewModel.capturePhase == .selecting,
                   let winRect = viewModel.hoveredWindowRect ?? viewModel.detectedWindowRects.first(where: { $0.contains(clampedLoc) }) {
                    let clampedWin = winRect.intersection(CGRect(origin: .zero, size: canvasSize))
                    if clampedWin.width >= 8 && clampedWin.height >= 8 {
                        viewModel.selectionRect = clampedWin
                        viewModel.lastCommittedSelectionRect = clampedWin
                        viewModel.capturePhase = .ready
                        viewModel.activeAnnotationTool = nil
                        if let pending = viewModel.pendingOverlayAction {
                            viewModel.pendingOverlayAction = nil
                            viewModel.service?.confirmCapture(rect: clampedWin, annotations: [], action: pending)
                        }
                        return
                    }
                }
                if viewModel.capturePhase == .selecting {
                    viewModel.selectionRect = .zero
                }
            } else if viewModel.selectionRect.width >= 8 && viewModel.selectionRect.height >= 8 {
                viewModel.lastCommittedSelectionRect = viewModel.selectionRect
                viewModel.capturePhase = .ready
                viewModel.activeAnnotationTool = nil
                if let pending = viewModel.pendingOverlayAction {
                    let chosenRect = viewModel.selectionRect
                    viewModel.pendingOverlayAction = nil
                    viewModel.service?.confirmCapture(rect: chosenRect, annotations: [], action: pending)
                }
            } else if viewModel.capturePhase == .selecting {
                viewModel.selectionRect = .zero
            }
        case .movingSelection(_, let initial):
            let dragDist = hypot(clampedLoc.x - (initial.minX + (clampedLoc.x - value.location.x)), clampedLoc.y - (initial.minY + (clampedLoc.y - value.location.y)))
            _ = dragDist
            let moveDist = hypot(value.translation.width, value.translation.height)
            if moveDist < 4 {
                viewModel.selectionRect = initial
                let now = ProcessInfo.processInfo.systemUptime
                if (now - lastClickTime) < 0.35 && hypot(clampedLoc.x - lastClickPoint.x, clampedLoc.y - lastClickPoint.y) < 12 {
                    lastClickTime = 0
                    if let onDoubleClick = viewModel.onDoubleClickSelection {
                        onDoubleClick()
                    } else {
                        viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "copy")
                    }
                } else {
                    lastClickTime = now
                    lastClickPoint = clampedLoc
                }
            } else {
                viewModel.lastCommittedSelectionRect = viewModel.selectionRect
            }
        case .resizingSelection:
            viewModel.lastCommittedSelectionRect = viewModel.selectionRect
        case .drawingAnnotation(let tool, let start, let current, let points):
            commitDrawnAnnotation(tool: tool, start: start, current: current, points: points)
        case .erasing:
            break
        }
    }

    private func beginInteraction(at start: CGPoint) {
        if viewModel.pendingTextLocation != nil {
            viewModel.pendingTextLocation = nil
            viewModel.pendingTextDraft = ""
        }

        if hasSelection {
            if let handle = hitHandle(at: start, in: viewModel.selectionRect) {
                interactionMode = .resizingSelection(handle: handle, start: start, initialRect: viewModel.selectionRect)
                return
            }

            if viewModel.selectionRect.contains(start) {
                let localStart = CGPoint(x: start.x - viewModel.selectionRect.minX, y: start.y - viewModel.selectionRect.minY)
                if let tool = viewModel.activeAnnotationTool {
                    if tool == .eraser {
                        interactionMode = .erasing
                        _ = viewModel.eraseAnnotations(near: localStart)
                    } else {
                        interactionMode = .drawingAnnotation(tool: tool, start: localStart, current: localStart, points: [localStart])
                    }
                } else {
                    interactionMode = .movingSelection(start: start, initialRect: viewModel.selectionRect)
                }
                return
            }
        }

        if viewModel.capturePhase == .selecting || viewModel.activeAnnotationTool == nil {
            interactionMode = .drawingSelection(start: start)
        }
    }

    private func commitDrawnAnnotation(tool: AnnotationToolKind, start: CGPoint, current: CGPoint, points: [CGPoint]) {
        switch tool {
        case .counter:
            let num = viewModel.nextCounterNumber
            viewModel.nextCounterNumber = num + 1
            viewModel.pushAnnotation(
                AnnotationShapeDTO(
                    tool: .counter,
                    rect: CGRect(x: current.x - 13, y: current.y - 13, width: 26, height: 26),
                    startPoint: current,
                    endPoint: current,
                    colorHex: viewModel.activeColorHex,
                    counterNumber: num
                )
            )
        case .text, .callout:
            viewModel.pendingTextTool = tool
            viewModel.pendingTextLocation = current
            viewModel.pendingTextDraft = ""
        case .freehand:
            let finalPts = points.count >= 2 ? points : [start, current]
            guard hypot(
                (finalPts.last ?? current).x - (finalPts.first ?? start).x,
                (finalPts.last ?? current).y - (finalPts.first ?? start).y
            ) >= 2 || finalPts.count >= 3 else { return }
            viewModel.pushAnnotation(
                AnnotationShapeDTO(
                    tool: .freehand,
                    rect: Self.boundingRect(of: finalPts),
                    startPoint: finalPts.first ?? start,
                    endPoint: finalPts.last ?? current,
                    points: finalPts,
                    colorHex: viewModel.activeColorHex,
                    lineWidth: viewModel.strokeWidth
                )
            )
        case .line, .arrow:
            guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }
            let r = CGRect(
                x: min(start.x, current.x),
                y: min(start.y, current.y),
                width: abs(current.x - start.x),
                height: abs(current.y - start.y)
            )
            viewModel.pushAnnotation(
                AnnotationShapeDTO(
                    tool: tool,
                    rect: r,
                    startPoint: start,
                    endPoint: current,
                    colorHex: viewModel.activeColorHex,
                    lineWidth: viewModel.strokeWidth
                )
            )
        case .rectangle, .ellipse, .highlighter, .mosaic, .spotlight:
            let r = CGRect(
                x: min(start.x, current.x),
                y: min(start.y, current.y),
                width: abs(current.x - start.x),
                height: abs(current.y - start.y)
            )
            guard r.width >= 4 && r.height >= 4 else { return }
            viewModel.pushAnnotation(
                AnnotationShapeDTO(
                    tool: tool,
                    rect: r,
                    startPoint: start,
                    endPoint: current,
                    colorHex: viewModel.activeColorHex,
                    lineWidth: viewModel.strokeWidth,
                    highlighterVariant: viewModel.highlighterVariant,
                    mosaicVariant: viewModel.mosaicVariant
                )
            )
        default:
            break
        }
    }

    private func hitHandle(at pt: CGPoint, in r: CGRect) -> SelectionHandle? {
        let handles: [(SelectionHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.top, CGPoint(x: r.midX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.left, CGPoint(x: r.minX, y: r.midY)),
            (.right, CGPoint(x: r.maxX, y: r.midY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.bottom, CGPoint(x: r.midX, y: r.maxY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY))
        ]
        for (handle, center) in handles {
            if hypot(pt.x - center.x, pt.y - center.y) <= 13 {
                return handle
            }
        }
        return nil
    }

    private func resizedRect(from initial: CGRect, handle: SelectionHandle, to pt: CGPoint) -> CGRect {
        let minSize: CGFloat = 10
        var minX = initial.minX
        var maxX = initial.maxX
        var minY = initial.minY
        var maxY = initial.maxY

        switch handle {
        case .topLeft:
            minX = min(pt.x, maxX - minSize)
            minY = min(pt.y, maxY - minSize)
        case .top:
            minY = min(pt.y, maxY - minSize)
        case .topRight:
            maxX = max(pt.x, minX + minSize)
            minY = min(pt.y, maxY - minSize)
        case .left:
            minX = min(pt.x, maxX - minSize)
        case .right:
            maxX = max(pt.x, minX + minSize)
        case .bottomLeft:
            minX = min(pt.x, maxX - minSize)
            maxY = max(pt.y, minY + minSize)
        case .bottom:
            maxY = max(pt.y, minY + minSize)
        case .bottomRight:
            maxX = max(pt.x, minX + minSize)
            maxY = max(pt.y, minY + minSize)
        }
        minX = max(0, minX)
        minY = max(0, minY)
        maxX = min(canvasSize.width, maxX)
        maxY = min(canvasSize.height, maxY)
        return CGRect(x: minX, y: minY, width: max(minSize, maxX - minX), height: max(minSize, maxY - minY))
    }

    private static func boundingRect(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(4, maxX - minX), height: max(4, maxY - minY))
    }

    private var inProgressPreviewShape: AnnotationShapeDTO? {
        guard case .drawingAnnotation(let tool, let start, let current, let points) = interactionMode else {
            return nil
        }
        switch tool {
        case .counter, .text, .callout, .eraser, .watermark, .beauty, .ocr, .removeBackground:
            return nil
        case .freehand:
            return AnnotationShapeDTO(
                tool: .freehand,
                rect: Self.boundingRect(of: points),
                startPoint: start,
                endPoint: current,
                points: points,
                colorHex: viewModel.activeColorHex,
                lineWidth: viewModel.strokeWidth
            )
        default:
            let r = CGRect(
                x: min(start.x, current.x),
                y: min(start.y, current.y),
                width: abs(current.x - start.x),
                height: abs(current.y - start.y)
            )
            return AnnotationShapeDTO(
                tool: tool,
                rect: r,
                startPoint: start,
                endPoint: current,
                colorHex: viewModel.activeColorHex,
                lineWidth: viewModel.strokeWidth,
                highlighterVariant: viewModel.highlighterVariant,
                mosaicVariant: viewModel.mosaicVariant
            )
        }
    }

    @ViewBuilder
    private var backdropLayer: some View {
        if let img = viewModel.originalImage {
            if abs(img.size.width - canvasSize.width) < 1 && abs(img.size.height - canvasSize.height) < 1 {
                Image(nsImage: img)
                    .resizable()
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    .ignoresSafeArea()
            } else {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    .clipped()
                    .ignoresSafeArea()
            }
        } else {
            OribarStudioBackdrop(showOrigamiFacets: true)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.95))
                    .frame(width: viewModel.selectionRect.width, height: viewModel.selectionRect.height)
                    .overlay(
                        VStack(spacing: 12) {
                            HStack(spacing: 10) {
                                OribarBrandIcon(size: 44)
                                Text("Oribar 折羽")
                                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                                    .foregroundColor(.black)
                            }
                            Text("Capture · Annotate · OCR · Translate")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                    )
                    .position(x: viewModel.selectionRect.midX, y: viewModel.selectionRect.midY)
            )
        }
    }

    private var annotationCanvas: some View {
        ZStack(alignment: .topLeading) {
            if viewModel.showWatermark {
                WatermarkPatternOverlay(text: viewModel.watermarkText)
            }

            Canvas { ctx, size in
                for shape in viewModel.annotations {
                    drawShape(shape, in: &ctx, canvasSize: size)
                }
                if let preview = inProgressPreviewShape {
                    drawShape(preview, in: &ctx, canvasSize: size)
                }
            }
        }
    }

    private func drawShape(_ shape: AnnotationShapeDTO, in ctx: inout GraphicsContext, canvasSize: CGSize) {
        let color = Color(hex: shape.colorHex)
        switch shape.tool {
        case .rectangle:
            let p = Path(roundedRect: shape.rect, cornerRadius: 4)
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: shape.lineWidth, dash: shape.isDashed ? [6, 4] : []))
        case .ellipse:
            ctx.stroke(Path(ellipseIn: shape.rect), with: .color(color), lineWidth: shape.lineWidth)
        case .line:
            var p = Path()
            p.move(to: shape.startPoint)
            p.addLine(to: shape.endPoint)
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round))
        case .arrow:
            var p = Path()
            p.move(to: shape.startPoint)
            p.addLine(to: shape.endPoint)
            let angle = atan2(shape.endPoint.y - shape.startPoint.y, shape.endPoint.x - shape.startPoint.x)
            let headLen: CGFloat = 14
            p.move(to: shape.endPoint)
            p.addLine(to: CGPoint(x: shape.endPoint.x - headLen * cos(angle - .pi / 6), y: shape.endPoint.y - headLen * sin(angle - .pi / 6)))
            p.move(to: shape.endPoint)
            p.addLine(to: CGPoint(x: shape.endPoint.x - headLen * cos(angle + .pi / 6), y: shape.endPoint.y - headLen * sin(angle + .pi / 6)))
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .freehand:
            guard shape.points.count >= 2 else { return }
            var p = Path()
            p.addLines(shape.points)
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .highlighter:
            // Translucent marker band + vertical boundary lines + endpoint dots
            ctx.fill(Path(shape.rect), with: .color(color.opacity(0.36)))
            var leftLine = Path()
            leftLine.move(to: CGPoint(x: shape.rect.minX, y: shape.rect.minY))
            leftLine.addLine(to: CGPoint(x: shape.rect.minX, y: shape.rect.maxY))
            ctx.stroke(leftLine, with: .color(color), lineWidth: 2)
            var rightLine = Path()
            rightLine.move(to: CGPoint(x: shape.rect.maxX, y: shape.rect.minY))
            rightLine.addLine(to: CGPoint(x: shape.rect.maxX, y: shape.rect.maxY))
            ctx.stroke(rightLine, with: .color(color), lineWidth: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: shape.rect.minX - 5, y: shape.rect.minY - 5, width: 10, height: 10)), with: .color(color))
            ctx.fill(Path(ellipseIn: CGRect(x: shape.rect.maxX - 5, y: shape.rect.maxY - 5, width: 10, height: 10)), with: .color(color))
        case .mosaic:
            drawMosaicStamp(shape, in: &ctx)
        case .counter:
            let circleRect = CGRect(x: shape.startPoint.x - 13, y: shape.startPoint.y - 13, width: 26, height: 26)
            ctx.fill(Path(ellipseIn: circleRect), with: .color(color))
            let txt = Text("\(shape.counterNumber)").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
            ctx.draw(txt, at: shape.startPoint)
        case .text:
            let txt = Text(shape.text.isEmpty ? "Note" : shape.text)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
            ctx.draw(txt, at: shape.rect.origin, anchor: .topLeading)
        case .callout:
            let labelText = shape.text.isEmpty ? "Note" : shape.text
            let w = max(shape.rect.width, CGFloat(max(4, labelText.count)) * 10 + 18)
            let bubbleRect = CGRect(x: shape.rect.minX, y: shape.rect.minY, width: w, height: max(28, shape.rect.height))
            let bubble = Path(roundedRect: bubbleRect, cornerRadius: 7)
            ctx.fill(bubble, with: .color(color.opacity(0.16)))
            ctx.stroke(bubble, with: .color(color), lineWidth: 1.5)
            let txt = Text(labelText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(color)
            ctx.draw(txt, at: CGPoint(x: bubbleRect.minX + 9, y: bubbleRect.minY + 6), anchor: .topLeading)
        case .spotlight:
            var dim = Path(CGRect(origin: .zero, size: canvasSize))
            dim.addRoundedRect(in: shape.rect, cornerSize: CGSize(width: 8, height: 8))
            ctx.fill(dim, with: .color(Color.black.opacity(0.45)), style: FillStyle(eoFill: true))
        default:
            break
        }
    }

    private func drawMosaicStamp(_ shape: AnnotationShapeDTO, in ctx: inout GraphicsContext) {
        let r = shape.rect
        switch shape.mosaicVariant {
        case .pixelate:
            let cell: CGFloat = 10
            let cols = max(1, Int(r.width / cell))
            let rows = max(1, Int(r.height / cell))
            for row in 0..<rows {
                for col in 0..<cols {
                    let tile = CGRect(x: r.minX + CGFloat(col) * cell, y: r.minY + CGFloat(row) * cell, width: cell, height: cell)
                    let shade = ((row + col) % 3 == 0) ? 0.85 : (((row + col) % 2 == 0) ? 0.65 : 0.45)
                    ctx.fill(Path(tile), with: .color(Color(white: shade).opacity(0.85)))
                }
            }
        case .blur:
            ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(Color.gray.opacity(0.55)))
        case .dotPattern, .heartPattern, .flagPattern:
            let bgColor: Color = {
                switch shape.mosaicVariant {
                case .flagPattern: return Color(hex: "#B59CE8")
                case .heartPattern: return Color(hex: "#F6A8B8")
                default: return Color.white
                }
            }()
            ctx.fill(Path(r), with: .color(bgColor))
            let step: CGFloat = 18
            let symbolName: String = {
                switch shape.mosaicVariant {
                case .flagPattern: return "flag.fill"
                case .heartPattern: return "heart.fill"
                default: return "circle.fill"
                }
            }()
            let cols = max(1, Int(r.width / step))
            let rows = max(1, Int(r.height / step))
            for row in 0..<rows {
                for col in 0..<cols {
                    let pt = CGPoint(x: r.minX + CGFloat(col) * step + 9, y: r.minY + CGFloat(row) * step + 9)
                    let tint: Color = (shape.mosaicVariant == .dotPattern)
                        ? (((row + col) % 3 == 0) ? Color(hex: "#FF8A3D") : Color(hex: "#3B82F6"))
                        : .white
                    var resolved = ctx.resolve(Image(systemName: symbolName).renderingMode(.template))
                    resolved.shading = .color(tint)
                    ctx.draw(resolved, at: pt)
                }
            }
        }
    }

    private var selectionMarqueeFrame: some View {
        let r = viewModel.selectionRect
        let isRecordingMode = (!isOffscreenSnapshot && viewModel.overlayMode == .recording)
        let borderColor = isRecordingMode ? Color(hex: "#FF3B30") : Color(hex: "#0284C7")
        let handleOffsets: [CGPoint] = [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)
        ]
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(
                    borderColor,
                    style: isRecordingMode ? StrokeStyle(lineWidth: 2, dash: [6, 4]) : StrokeStyle(lineWidth: 1.5)
                )
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)

            ForEach(Array(handleOffsets.enumerated()), id: \.offset) { _, pt in
                Circle()
                    .fill(.white)
                    .overlay(Circle().stroke(borderColor, lineWidth: 1.5))
                    .frame(width: 8, height: 8)
                    .offset(x: pt.x - 4, y: pt.y - 4)
            }
        }
        .allowsHitTesting(false)
    }

    private var pixelMagnifierLoupe: some View {
        let readout = viewModel.formattedColorReadout(at: viewModel.cursorPoint, canvasSize: canvasSize)
        return VStack(spacing: 0) {
            ZStack {
                Canvas { ctx, size in
                    let step: CGFloat = 10
                    let cols = Int(ceil(size.width / step))
                    let rows = Int(ceil(size.height / step))
                    let centerCol = cols / 2
                    let centerRow = rows / 2
                    let sampledPatch = sampleLoupeColors(cols: cols, rows: rows)

                    for row in 0..<rows {
                        for col in 0..<cols {
                            let cellRect = CGRect(x: CGFloat(col) * step, y: CGFloat(row) * step, width: step, height: step)
                            let cellColor: Color
                            if let sampledPatch, row < sampledPatch.count, col < sampledPatch[row].count {
                                cellColor = sampledPatch[row][col]
                            } else if row == centerRow && col == centerCol {
                                cellColor = Color(hex: "#06B6D4")
                            } else if abs(row - centerRow) <= 1 && abs(col - centerCol) <= 1 {
                                cellColor = Color(hex: "#34D399")
                            } else {
                                let t = Double(col + row) / Double(max(1, cols + rows))
                                cellColor = Color(red: 0.08 + 0.16 * t, green: 0.45 + 0.30 * t, blue: 0.72 + 0.22 * t)
                            }
                            ctx.fill(Path(cellRect), with: .color(cellColor))
                        }
                    }

                    for x in stride(from: 0, through: size.width, by: step) {
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: 0))
                        p.addLine(to: CGPoint(x: x, y: size.height))
                        ctx.stroke(p, with: .color(Color.black.opacity(0.14)), lineWidth: 0.5)
                    }
                    for y in stride(from: 0, through: size.height, by: step) {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(p, with: .color(Color.black.opacity(0.14)), lineWidth: 0.5)
                    }
                }
                Rectangle()
                    .stroke(Color.white, lineWidth: 1.5)
                    .overlay(Rectangle().stroke(Color(hex: "#06B6D4"), lineWidth: 1))
                    .frame(width: 10, height: 10)
            }
            .frame(width: 136, height: 76)

            VStack(alignment: .leading, spacing: 2) {
                Text("XY: \(Int(viewModel.cursorPoint.x)), \(Int(viewModel.cursorPoint.y))")
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: readout.hex)).frame(width: 10, height: 10)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                    Text(readout.label)
                        .lineLimit(1)
                }
                Text("C Copy · ⌥ Format")
                    .foregroundColor(.white.opacity(0.65))
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(.white)
            .padding(6)
            .frame(width: 136, alignment: .leading)
            .background(Color.black.opacity(0.84))
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.4), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.28), radius: 8, x: 0, y: 4)
    }

    private func sampleLoupeColors(cols: Int, rows: Int) -> [[Color]]? {
        guard let rep = viewModel.ensureBitmapRep(),
              rep.pixelsWide > 0, rep.pixelsHigh > 0,
              canvasSize.width > 0, canvasSize.height > 0 else {
            return nil
        }
        let imgW = CGFloat(rep.pixelsWide)
        let imgH = CGFloat(rep.pixelsHigh)
        let displayScale = max(canvasSize.width / imgW, canvasSize.height / imgH)
        let offsetX = (imgW * displayScale - canvasSize.width) / 2.0
        let offsetY = (imgH * displayScale - canvasSize.height) / 2.0

        let cx = Int(((viewModel.cursorPoint.x + offsetX) / displayScale).rounded(.down))
        let cy = Int(((viewModel.cursorPoint.y + offsetY) / displayScale).rounded(.down))
        var grid: [[Color]] = []
        grid.reserveCapacity(rows)
        for r in 0..<rows {
            var rowColors: [Color] = []
            rowColors.reserveCapacity(cols)
            let py = max(0, min(rep.pixelsHigh - 1, cy + (r - rows / 2)))
            for c in 0..<cols {
                let px = max(0, min(rep.pixelsWide - 1, cx + (c - cols / 2)))
                if let color = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                    rowColors.append(Color(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent))
                } else {
                    rowColors.append(Color(hex: "#2563EB"))
                }
            }
            grid.append(rowColors)
        }
        return grid
    }
}

public struct WatermarkPatternOverlay: View {
    public let text: String

    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        GeometryReader { geo in
            let cols = Int(geo.size.width / 130) + 2
            let rows = Int(geo.size.height / 76) + 2
            ZStack {
                ForEach(0..<rows, id: \.self) { row in
                    ForEach(0..<cols, id: \.self) { col in
                        Text(text)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color(hex: "#FF3B30").opacity(0.28))
                            .rotationEffect(.degrees(-28))
                            .position(
                                x: CGFloat(col) * 130 + (row.isMultiple(of: 2) ? 30 : 0),
                                y: CGFloat(row) * 76
                            )
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 2-Row Floating Annotation Toolbar

public struct ScreenshotAnnotationToolbarView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String

    private let colorSwatches = ["#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#0284C7", "#06B6D4", "#1C1C1E"]

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    private var highlightedTool: AnnotationToolKind? {
        isOffscreenSnapshot ? viewModel.activeTool : viewModel.activeAnnotationTool
    }

    private var shouldShowSecondaryBar: Bool {
        if isOffscreenSnapshot {
            return viewModel.activeTool != .removeBackground
                && viewModel.activeTool != .ocr
                && viewModel.activeTool != .eraser
        }
        guard let tool = viewModel.activeAnnotationTool else {
            return viewModel.beautifyEnabled || viewModel.showWatermark
        }
        return tool != .ocr && tool != .removeBackground && tool != .eraser
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Primary Tool Pill
            HStack(spacing: 2) {
                if !isOffscreenSnapshot {
                    Button {
                        viewModel.activeAnnotationTool = nil
                        viewModel.overlayMode = .recording
                    } label: {
                        Image(systemName: "video.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(hex: "#FF3B30"))
                            .frame(width: 26, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(hex: "#FF3B30").opacity(0.12))
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(OribarL10n.pick(en: "Switch to Screen Recording", zh: "切换到录屏模式", language: language))

                    Divider().frame(height: 18).padding(.horizontal, 2)
                }

                let primaryTools: [AnnotationToolKind] = [
                    .rectangle, .ellipse, .line, .arrow, .freehand,
                    .callout, .text, .counter, .mosaic, .eraser,
                    .highlighter, .watermark, .beauty, .ocr, .removeBackground
                ]
                ForEach(primaryTools, id: \.self) { tool in
                    let isSelected: Bool = {
                        if tool == .beauty {
                            return highlightedTool == .beauty || (!isOffscreenSnapshot && viewModel.beautifyEnabled)
                        }
                        if tool == .watermark {
                            return highlightedTool == .watermark || (!isOffscreenSnapshot && viewModel.showWatermark)
                        }
                        return highlightedTool == tool
                    }()
                    Button {
                        handleToolTap(tool)
                    } label: {
                        Image(systemName: tool.symbolName)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(isSelected ? tokens.accent.swiftUIColor : tokens.primaryText.swiftUIColor)
                            .frame(width: 25, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? tokens.accent.swiftUIColor.opacity(0.18) : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(tooltip(for: tool))
                }

                Divider().frame(height: 18).padding(.horizontal, 3)

                Button { viewModel.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13))
                        .foregroundColor(viewModel.undoStack.isEmpty ? tokens.secondaryText.swiftUIColor.opacity(0.45) : tokens.primaryText.swiftUIColor)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.undoStack.isEmpty && !isOffscreenSnapshot)
                .help(OribarL10n.pick(en: "Undo (⌘Z)", zh: "撤销上一步 (⌘Z)", language: language))

                Button { viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "pin") } label: {
                    Image(systemName: "pin")
                        .font(.system(size: 13))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(OribarL10n.pick(en: "Pin to Screen", zh: "将截图钉在屏幕", language: language))

                Button { viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "save") } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 13))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(OribarL10n.pick(en: "Save to File (⌘S)", zh: "保存为图片文件 (⌘S)", language: language))

                Button { viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "cancel") } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(Color(hex: "#FF3B30"))
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(OribarL10n.pick(en: "Cancel (Esc)", zh: "取消截图 (Esc)", language: language))

                Button { viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "copy") } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                        Text(OribarL10n.pick(en: "Copy", zh: "复制", language: language))
                            .font(.system(size: 12, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(tokens.accent.swiftUIColor))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(OribarL10n.pick(en: "Copy to Clipboard & Finish (Enter)", zh: "复制到剪贴板并完成 (Enter)", language: language))
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .oribarSurface(tokens: tokens, cornerRadius: 12)

            // Secondary Context Sub-Toolbar
            if shouldShowSecondaryBar {
                secondarySubToolbar
            }
        }
    }

    private func handleToolTap(_ tool: AnnotationToolKind) {
        switch tool {
        case .ocr:
            viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "ocr")
        case .removeBackground:
            viewModel.service?.confirmCapture(rect: viewModel.selectionRect, annotations: viewModel.annotations, action: "removeBackground")
        case .watermark:
            viewModel.showWatermark.toggle()
            viewModel.activeTool = .watermark
            viewModel.activeAnnotationTool = viewModel.showWatermark ? .watermark : nil
            viewModel.capturePhase = viewModel.activeAnnotationTool == nil ? .ready : .annotating
        case .beauty:
            viewModel.beautifyEnabled.toggle()
            viewModel.activeTool = .beauty
            viewModel.activeAnnotationTool = viewModel.beautifyEnabled ? .beauty : nil
            viewModel.capturePhase = viewModel.activeAnnotationTool == nil ? .ready : .annotating
        default:
            if viewModel.activeAnnotationTool == tool {
                viewModel.activeAnnotationTool = nil
                viewModel.capturePhase = .ready
            } else {
                viewModel.activeTool = tool
                viewModel.activeAnnotationTool = tool
                viewModel.capturePhase = .annotating
            }
        }
    }

    private func tooltip(for tool: AnnotationToolKind) -> String {
        switch tool {
        case .rectangle: return OribarL10n.pick(en: "Rectangle", zh: "矩形框", language: language)
        case .ellipse: return OribarL10n.pick(en: "Ellipse", zh: "椭圆", language: language)
        case .line: return OribarL10n.pick(en: "Line", zh: "直线", language: language)
        case .arrow: return OribarL10n.pick(en: "Arrow", zh: "箭头", language: language)
        case .freehand: return OribarL10n.pick(en: "Pen", zh: "画笔涂鸦", language: language)
        case .callout: return OribarL10n.pick(en: "Callout", zh: "带框备注", language: language)
        case .text: return OribarL10n.pick(en: "Text", zh: "文字标注", language: language)
        case .counter: return OribarL10n.pick(en: "Step Counter", zh: "序号标签", language: language)
        case .mosaic: return OribarL10n.pick(en: "Mosaic / Blur", zh: "马赛克 / 模糊", language: language)
        case .eraser: return OribarL10n.pick(en: "Eraser (Click annotation)", zh: "橡皮擦 (点击移除标注)", language: language)
        case .highlighter: return OribarL10n.pick(en: "Highlighter", zh: "荧光笔", language: language)
        case .watermark: return OribarL10n.pick(en: "Watermark", zh: "水印平铺", language: language)
        case .beauty: return OribarL10n.pick(en: "Beautify Frame", zh: "背景美化套壳", language: language)
        case .ocr: return OribarL10n.pick(en: "Recognize Text (OCR)", zh: "提取文字 (OCR)", language: language)
        case .removeBackground: return OribarL10n.pick(en: "Remove Background", zh: "智能抠图", language: language)
        default: return tool.rawValue
        }
    }

    @ViewBuilder
    private var secondarySubToolbar: some View {
        let currentTool = highlightedTool ?? (viewModel.beautifyEnabled ? .beauty : .watermark)
        HStack(spacing: 8) {
            if currentTool == .mosaic {
                OribarSegmentedControl(
                    selection: $viewModel.mosaicVariant,
                    items: [
                        (.pixelate, "", "square.grid.2x2"),
                        (.blur, "", "aqi.medium"),
                        (.dotPattern, "", "circle.grid.3x3"),
                        (.heartPattern, "", "heart.fill"),
                        (.flagPattern, "", "flag.fill")
                    ],
                    tokens: tokens
                )

                OribarSlider(value: Binding(get: { Double(viewModel.strokeWidth) }, set: { viewModel.strokeWidth = CGFloat($0) }), in: 2...20)
                    .frame(width: 90)
            } else if currentTool == .highlighter {
                colorDotsRow
                OribarSegmentedControl(
                    selection: $viewModel.highlighterVariant,
                    items: [
                        (.line, "", "minus"),
                        (.textSnap, "", "text.justify.left"),
                        (.freehand, "", "scribble")
                    ],
                    tokens: tokens
                )

                OribarSlider(value: Binding(get: { Double(viewModel.strokeWidth) }, set: { viewModel.strokeWidth = CGFloat($0) }), in: 4...28)
                    .frame(width: 80)
            } else if currentTool == .watermark {
                colorDotsRow
                OribarTextField("Watermark", text: $viewModel.watermarkText, isRoundedBorder: true)
                    .frame(width: 120)
                OribarSlider(value: Binding(get: { Double(viewModel.opacity) }, set: { viewModel.opacity = CGFloat($0) }), in: 0.1...1.0)
                    .frame(width: 80)
                OribarPillButton("", systemImage: viewModel.showWatermark ? "eye" : "eye.slash") {
                    viewModel.showWatermark.toggle()
                }
            } else if currentTool == .beauty {
                Text(OribarL10n.pick(en: "Padding", zh: "边距", language: language))
                    .font(.system(size: 11.5))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                OribarSlider(value: Binding(get: { Double(viewModel.beautyPadding) }, set: { viewModel.beautyPadding = CGFloat($0) }), in: 12...72)
                    .frame(width: 100)
                Text(OribarL10n.pick(en: "Radius", zh: "圆角", language: language))
                    .font(.system(size: 11.5))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                OribarSlider(value: Binding(get: { Double(viewModel.beautyCornerRadius) }, set: { viewModel.beautyCornerRadius = CGFloat($0) }), in: 0...28)
                    .frame(width: 90)
            } else {
                colorDotsRow
                OribarSlider(value: Binding(get: { Double(viewModel.strokeWidth) }, set: { viewModel.strokeWidth = CGFloat($0) }), in: 1...16)
                    .frame(width: 90)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .oribarSurface(tokens: tokens, cornerRadius: 10)
    }

    private var colorDotsRow: some View {
        HStack(spacing: 5) {
            ForEach(colorSwatches, id: \.self) { hex in
                Button {
                    viewModel.activeColorHex = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: viewModel.activeColorHex == hex ? 2 : 0)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Background Removal Comparison Split View

public struct BackgroundRemovalCompareView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 12) {
            ZStack {
                // Checkerboard transparency backdrop on right half
                Canvas { ctx, size in
                    let cell: CGFloat = 12
                    for r in 0..<Int(size.height / cell) + 1 {
                        for c in 0..<Int(size.width / cell) + 1 {
                            let isDark = (r + c).isMultiple(of: 2)
                            ctx.fill(
                                Path(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell)),
                                with: .color(isDark ? Color(white: 0.84) : Color.white)
                            )
                        }
                    }
                }

                // Original backdrop on left side
                GeometryReader { geo in
                    let splitX = geo.size.width * viewModel.removeBgSplitRatio
                    ZStack(alignment: .leading) {
                        if let orig = viewModel.originalImage, !isOffscreenSnapshot {
                            Image(nsImage: orig)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .mask(
                                    Rectangle()
                                        .frame(width: splitX, height: geo.size.height)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                )
                        } else {
                            OribarStudioBackdrop(showOrigamiFacets: true)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .mask(
                                    Rectangle()
                                        .frame(width: splitX, height: geo.size.height)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                )
                        }

                        // Subject illustration / cutout
                        if let img = viewModel.cutoutImage ?? viewModel.originalImage {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            OribarOrigamiBirdCutout(size: 210)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }

                        if viewModel.isOCRLoading && !isOffscreenSnapshot {
                            ProgressView()
                                .controlSize(.large)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }

                        // Vertical Split Line + Oribar Handle
                        Rectangle()
                            .fill(Color(hex: "#0284C7"))
                            .frame(width: 2, height: geo.size.height)
                            .offset(x: splitX - 1)

                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 28, height: 28)
                            .overlay(
                                Image(systemName: "arrow.left.and.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.white)
                            )
                            .shadow(radius: 3)
                            .offset(x: splitX - 14, y: geo.size.height / 2 - 14)
                    }
                    .gesture(
                        DragGesture()
                            .onChanged { val in
                                viewModel.removeBgSplitRatio = max(0.05, min(0.95, val.location.x / max(1, geo.size.width)))
                            }
                    )
                }
            }
            .frame(width: 560, height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1))

            if isOffscreenSnapshot {
                ScreenshotAnnotationToolbarView(viewModel: viewModel, tokens: tokens, language: language)
            } else {
                HStack(spacing: 10) {
                    Text(OribarL10n.pick(en: "Drag slider to compare", zh: "左右拖动对比抠图效果", language: language))
                        .font(.system(size: 12))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Spacer()
                    OribarPillButton(OribarL10n.pick(en: "Close", zh: "关闭", language: language)) {
                        viewModel.service?.confirmCapture(rect: .zero, annotations: [], action: "cancel")
                    }
                    OribarPillButton(OribarL10n.pick(en: "Save PNG", zh: "保存透明图", language: language)) {
                        viewModel.service?.confirmCapture(rect: .zero, annotations: [], action: "saveCutout")
                    }
                    OribarPillButton(
                        OribarL10n.pick(en: "Copy Cutout", zh: "复制抠图", language: language),
                        isProminent: true,
                        tint: tokens.accent.swiftUIColor
                    ) {
                        viewModel.service?.confirmCapture(rect: .zero, annotations: [], action: "copyCutout")
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(16)
        .oribarSurface(tokens: tokens)
    }
}

// MARK: - OCR & QR Result Popover (520 × 360 pt) & Screenshot Translate

public struct OCRResultPopoverView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String
    public var onDismiss: (() -> Void)?

    @UIState private var copied = false

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        onDismiss: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(OribarL10n.pick(en: "Oribar Text Recognition", zh: "Oribar 文本识别", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                Spacer()
                if isOffscreenSnapshot {
                    Text(OribarL10n.pick(en: "Format ▾", zh: "格式 ▾", language: language))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 78)
                } else {
                    Menu {
                        Button(OribarL10n.pick(en: "Original Text", zh: "原文", language: language)) { copyFormatted(viewModel.ocrRecognizedText) }
                        ForEach(TranslateViewModel.IdentifierCaseStyle.allCases, id: \.self) { style in
                            Button("\(OribarL10n.pick(en: "Copy as", zh: "复制为", language: language)) \(style.rawValue)") {
                                copyFormatted(TranslateViewModel.formatIdentifier(viewModel.ocrRecognizedText, style: style))
                            }
                        }
                    } label: {
                        Text(OribarL10n.pick(en: "Format ▾", zh: "格式 ▾", language: language))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 78)
                }

                HeaderCircleIconButton(systemName: "pin", tokens: tokens, tooltip: OribarL10n.pick(en: "Pin OCR Result", zh: "钉住识别结果", language: language)) {
                    viewModel.onPinText?(viewModel.ocrRecognizedText, viewModel.originalImage)
                }

                HeaderCircleIconButton(systemName: "xmark", tokens: tokens, tooltip: OribarL10n.pick(en: "Close (Esc)", zh: "关闭 (Esc)", language: language)) {
                    onDismiss?()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack(spacing: 12) {
                // Capture Thumbnail with overlaid clickable boxes
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tokens.cardBackground.swiftUIColor)
                    if viewModel.isOCRLoading {
                        VStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.regular)
                            Text(OribarL10n.pick(en: "Recognizing text…", zh: "正在识别...", language: language))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                        }
                    } else if let img = viewModel.originalImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(viewModel.ocrBlocks) { blk in
                                Text(blk.text)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(tokens.accent.swiftUIColor.opacity(0.14)))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(tokens.accent.swiftUIColor, lineWidth: 1))
                            }
                        }
                        .padding(10)
                    }
                }
                .frame(width: 210)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                // Editable Recognized Text
                VStack(alignment: .leading, spacing: 8) {
                    OribarTextEditor(text: $viewModel.ocrRecognizedText, font: .system(size: 12.5), foregroundColor: tokens.primaryText.swiftUIColor)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(tokens.cardBackground.swiftUIColor.opacity(0.8)))

                    HStack(spacing: 8) {
                        OribarPillButton(OribarL10n.pick(en: "Translate", zh: "翻译", language: language), systemImage: "character.book.closed") {
                            viewModel.onTranslateText?(viewModel.ocrRecognizedText)
                        }

                        OribarPillButton("", systemImage: "arrow.clockwise") {
                            Task {
                                viewModel.isOCRLoading = true
                                if let svc = viewModel.service {
                                    viewModel.ocrBlocks = await svc.runOCR(on: viewModel.originalImage)
                                }
                                viewModel.isOCRLoading = false
                            }
                        }

                        Spacer()

                        OribarPillButton(
                            copied
                                ? OribarL10n.pick(en: "Copied", zh: "已复制", language: language)
                                : OribarL10n.pick(en: "Copy", zh: "复制", language: language),
                            isProminent: true,
                            tint: tokens.accent.swiftUIColor
                        ) {
                            copyFormatted(viewModel.ocrRecognizedText)
                        }
                    }
                }
            }
            .padding(12)
        }
        .frame(width: SecondaryPanelGeometry.ocrSize.width, height: SecondaryPanelGeometry.ocrSize.height)
        .oribarSurface(tokens: tokens)
    }

    private func copyFormatted(_ str: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(str, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }
}

public struct ScreenshotTranslateOverlayView: View {
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String
    public var onDismiss: (() -> Void)?

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        onDismiss: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(OribarL10n.pick(en: "Screenshot Translate", zh: "截图翻译", language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                Spacer()
                OribarSegmentedControl(
                    selection: $viewModel.screenshotTranslateOverlayMode,
                    items: [
                        (true, OribarL10n.pick(en: "Image Overlay", zh: "图像覆盖", language: language), nil),
                        (false, OribarL10n.pick(en: "Side-by-Side Text", zh: "对照文本", language: language), nil)
                    ],
                    tokens: tokens
                )
                HeaderCircleIconButton(systemName: "xmark", tokens: tokens, tooltip: OribarL10n.pick(en: "Close (Esc)", zh: "关闭 (Esc)", language: language)) {
                    onDismiss?()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            if viewModel.isOCRLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text(OribarL10n.pick(en: "Translating screenshot…", zh: "正在识别并翻译...", language: language))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.screenshotTranslateOverlayMode {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(tokens.cardBackground.swiftUIColor)
                    if let composited = viewModel.translatedCompositedImage {
                        Image(nsImage: composited)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(6)
                    } else if let original = viewModel.originalImage {
                        Image(nsImage: original)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .overlay {
                                GeometryReader { geo in
                                    ForEach(viewModel.ocrBlocks) { blk in
                                        let rect = blk.normalizedRect
                                        let hasBox = rect.width > 0.001 && rect.height > 0.001
                                        let boxW = hasBox ? max(48, rect.width * geo.size.width) : geo.size.width * 0.85
                                        let boxH = hasBox ? max(22, rect.height * geo.size.height) : 28
                                        let xPos = hasBox ? (rect.minX * geo.size.width + boxW / 2) : geo.size.width / 2
                                        let yPos = hasBox ? ((1.0 - rect.maxY) * geo.size.height + boxH / 2) : geo.size.height / 2
                                        let bgColor = blk.backdropColorHex.map { Color(hex: $0) } ?? tokens.cardBackground.swiftUIColor
                                        let fgColor = blk.textColorHex.map { Color(hex: $0) } ?? tokens.primaryText.swiftUIColor
                                        Text(blk.translatedText ?? blk.text)
                                            .font(.system(size: min(14, max(10, boxH * 0.55)), weight: .medium))
                                            .foregroundColor(fgColor)
                                            .lineLimit(2)
                                            .minimumScaleFactor(0.6)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .frame(minWidth: boxW, minHeight: boxH, alignment: .leading)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(bgColor))
                                            .position(x: xPos, y: yPos)
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(6)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(viewModel.ocrBlocks) { blk in
                                let bgColor = blk.backdropColorHex.map { Color(hex: $0) } ?? tokens.leftListBackground.swiftUIColor
                                let fgColor = blk.textColorHex.map { Color(hex: $0) } ?? tokens.primaryText.swiftUIColor
                                Text(blk.translatedText ?? blk.text)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(fgColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(bgColor))
                            }
                        }
                        .padding(16)
                    }
                }
                .padding(14)
            } else {
                HStack(spacing: 12) {
                    OribarScrollArea {
                        Text(viewModel.ocrBlocks.map(\.text).joined(separator: "\n"))
                            .font(.system(size: 12.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .background(RoundedRectangle(cornerRadius: 8).fill(tokens.cardBackground.swiftUIColor))

                    OribarScrollArea {
                        Text(viewModel.ocrBlocks.map { $0.translatedText ?? $0.text }.joined(separator: "\n"))
                            .font(.system(size: 12.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .background(RoundedRectangle(cornerRadius: 8).fill(tokens.cardBackground.swiftUIColor))
                }
                .padding(14)
            }
        }
        .frame(width: 560, height: 340)
        .oribarSurface(tokens: tokens)
    }
}

// MARK: - Pin Image to Desktop + Drag Shelf + Clothesline

public struct PinImageWindowView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let title: String
    public let image: NSImage?
    public let pinnedText: String?
    @UIState private var showBorder = true
    @UIState private var isThumbnailMode = false
    @UIState private var opacityValue: Double = 1.0
    public var onClose: (() -> Void)?

    public init(title: String = "Pinned Capture", image: NSImage? = nil, pinnedText: String? = nil, onClose: (() -> Void)? = nil) {
        self.title = title
        self.image = image
        self.pinnedText = pinnedText
        self.onClose = onClose
    }

    public var body: some View {
        Group {
            if isThumbnailMode {
                HStack(spacing: 8) {
                    OribarBrandIcon(size: 28, variant: isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Button { isThumbnailMode = false } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
            } else {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        } else if let pinnedText {
                            Text(pinnedText)
                                .font(.system(size: 13))
                                .padding(14)
                                .frame(minWidth: 240, minHeight: 120, alignment: .topLeading)
                                .background(Color(hex: "#FFFDF5"))
                        } else {
                            VStack(spacing: 8) {
                                OribarBrandIcon(size: 64, variant: isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant)
                                Text(title)
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .frame(width: 260, height: 180)
                            .background(Color.white)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(showBorder ? Color(hex: "#0284C7").opacity(0.65) : Color.clear, lineWidth: 1.5)
                    )
                    .opacity(opacityValue)
                    .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 5)

                    HStack(spacing: 4) {
                        Button { showBorder.toggle() } label: {
                            Image(systemName: "square")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        Button { isThumbnailMode = true } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        Button { onClose?() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundColor(.white)
                    .padding(6)
                    .background(Capsule().fill(Color.black.opacity(0.65)))
                    .padding(8)
                }
            }
        }
    }
}

public struct DragShelfView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let mode: DragShelfMode
    public let tokens: ThemeTokens
    public let language: String
    public var onExpandMini: (() -> Void)?

    @UIState private var isDropTargeted = false

    public init(
        viewModel: CaptureSessionViewModel,
        mode: DragShelfMode = .regular,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        onExpandMini: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.mode = mode
        self.tokens = tokens
        self.language = language
        self.onExpandMini = onExpandMini
    }

    public var body: some View {
        switch mode {
        case .mini:
            Button {
                onExpandMini?()
            } label: {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tokens.cardBackground.swiftUIColor)
                    .frame(width: 22, height: 64)
                    .overlay(
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 4)
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(en: "Expand Drag Shelf", zh: "展开拖放架", language: language))
        case .hanging:
            ClotheslineShelfView(
                items: viewModel.shelfItems,
                ropeStyle: isOffscreenSnapshot ? .classic : SettingsStore.shared.snapshot.dragShelfRopeStyle,
                tokens: tokens
            )
        case .regular, .off:
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    Text("\(OribarL10n.pick(en: "Drag Shelf", zh: "拖放架", language: language)) (\(viewModel.shelfItems.count))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Spacer()
                    if !viewModel.shelfItems.isEmpty {
                        Button(OribarL10n.pick(en: "Clear", zh: "清空", language: language)) {
                            if let onClear = viewModel.onClearShelf {
                                onClear()
                            } else {
                                viewModel.shelfItems.removeAll()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundColor(tokens.accent.swiftUIColor)
                    }
                    if !isOffscreenSnapshot {
                        Button {
                            viewModel.onCloseShelf?()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(tokens.secondaryText.swiftUIColor.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .help(OribarL10n.pick(en: "Hide Drag Shelf (⇧⌘D)", zh: "隐藏拖放架 (⇧⌘D)", language: language))
                    }
                }
                if viewModel.shelfItems.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 24))
                            .foregroundColor(isDropTargeted ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                        Text(OribarL10n.pick(
                            en: "Drop files or captures here",
                            zh: "拖拽文件到此暂存 · 按住标题栏可移动",
                            language: language
                        ))
                        .font(.system(size: 11))
                        .multilineTextAlignment(.center)
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    OribarScrollArea(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(viewModel.shelfItems) { item in
                                ZStack(alignment: .topTrailing) {
                                    applyLiveItemDrag(
                                        VStack(spacing: 4) {
                                            if let data = item.thumbnailData, let nsImage = NSImage(data: data) {
                                                Image(nsImage: nsImage)
                                                    .resizable()
                                                    .aspectRatio(contentMode: .fit)
                                                    .frame(width: 64, height: 34)
                                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                            .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.75)
                                                    )
                                            } else {
                                                OribarBrandIcon(size: 44, variant: isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant)
                                            }
                                            Text(item.title)
                                                .font(.system(size: 10))
                                                .lineLimit(1)
                                        }
                                        .frame(width: 70)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            viewModel.onCopyShelfItem?(item)
                                        },
                                        item: item
                                    )

                                    if !isOffscreenSnapshot {
                                        Button {
                                            viewModel.onRemoveShelfItem?(item.id)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 11))
                                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                                        }
                                        .buttonStyle(.plain)
                                        .offset(x: 2, y: -3)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
            .frame(width: 252, height: 160)
            .oribarSurface(tokens: tokens, cornerRadius: 14)
            .modifier(DropTargetGuard(isOffscreenSnapshot: isOffscreenSnapshot, isDropTargeted: $isDropTargeted, accentColor: tokens.accent.swiftUIColor) { providers in
                handleDropProviders(providers)
            })
        }
    }

    @ViewBuilder
    private func applyLiveItemDrag<Content: View>(_ content: Content, item: ShelfItemDTO) -> some View {
        if isOffscreenSnapshot {
            content
        } else {
            content.onDrag {
                if let path = item.filePath {
                    return NSItemProvider(object: URL(fileURLWithPath: path) as NSURL)
                }
                if let data = item.thumbnailData, let img = NSImage(data: data) {
                    return NSItemProvider(object: img)
                }
                return NSItemProvider(object: item.title as NSString)
            }
        }
    }

    private func handleDropProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = {
                    if let url = item as? URL { return url }
                    if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                        return URL(string: str)
                    }
                    return nil
                }()
                guard let url = resolvedURL else { return }
                Task { @MainActor in
                    viewModel.onDropShelfURLs?([url])
                }
            }
        }
        return accepted
    }
}

private struct DropTargetGuard: ViewModifier {
    let isOffscreenSnapshot: Bool
    @Binding var isDropTargeted: Bool
    let accentColor: Color
    let onDrop: ([NSItemProvider]) -> Bool

    func body(content: Content) -> some View {
        if isOffscreenSnapshot {
            content
        } else {
            content
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isDropTargeted ? accentColor : Color.clear, lineWidth: 2)
                )
                .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted, perform: onDrop)
        }
    }
}

/// Top-edge Clothesline (`晾衣架`).
public struct ClotheslineShelfView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let items: [ShelfItemDTO]
    public let ropeStyle: DragShelfRopeStyle
    public let tokens: ThemeTokens

    public init(items: [ShelfItemDTO], ropeStyle: DragShelfRopeStyle = .classic, tokens: ThemeTokens) {
        self.items = items
        self.ropeStyle = ropeStyle
        self.tokens = tokens
    }

    public var body: some View {
        ZStack(alignment: .top) {
            // Subtle curved clothesline wire across the top
            Canvas { ctx, size in
                var wire = Path()
                wire.move(to: CGPoint(x: 0, y: 12))
                wire.addQuadCurve(
                    to: CGPoint(x: size.width, y: 12),
                    control: CGPoint(x: size.width / 2, y: 34)
                )
                let color: Color = {
                    switch ropeStyle {
                    case .candyCane: return Color(hex: "#FF3B30")
                    case .christmasLights: return Color(hex: "#FFD60A")
                    case .snow: return .white
                    case .classic: return Color.white.opacity(0.85)
                    }
                }()
                ctx.stroke(wire, with: .color(color), lineWidth: 2)
            }
            .frame(height: 44)

            HStack(spacing: 18) {
                ForEach(Array(items.prefix(5).enumerated()), id: \.element.id) { idx, item in
                    let yDip: CGFloat = idx == 2 ? 14 : (idx == 1 || idx == 3 ? 11 : 7)
                    VStack(spacing: 0) {
                        // Silver clothespin
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.92), Color(white: 0.65)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: 7, height: 22)
                            .shadow(color: Color.black.opacity(0.25), radius: 1.5, y: 1)
                            .zIndex(2)

                        // Hanging capture card
                        VStack(spacing: 4) {
                            if let data = item.thumbnailData, let nsImage = NSImage(data: data) {
                                Image(nsImage: nsImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 112, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.75)
                                    )
                            } else {
                                OribarBrandIcon(size: 38, variant: isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant)
                            }
                            Text(item.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                        }
                        .padding(.top, 8)
                        .frame(width: 132, height: 84)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(0.96))
                        )
                        .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 4)
                        .offset(y: -6)
                    }
                    .offset(y: yDip)
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(width: 800, height: 148)
    }
}

// MARK: - Screen & GIF Recorder Control Card

public struct ScreenRecorderControlView: View {
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        VStack(spacing: 14) {
            // 3 Click Ring Animation Previews above card
            HStack(spacing: 36) {
                clickRingOption(.darkRing)
                clickRingOption(.blueRing)
                clickRingOption(.burstRays)
            }

            VStack(spacing: 10) {
                HStack {
                    Label(
                        OribarL10n.pick(en: "Record Screen", zh: "录制屏幕", language: language),
                        systemImage: "video.fill"
                    )
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                    Spacer()

                    OribarSegmentedControl(
                        selection: $viewModel.recordingFormat,
                        items: RecordingOutputFormat.allCases.map { ($0, $0.rawValue, nil) },
                        tokens: tokens
                    )
                }

                configRow(icon: "rectangle.dashed", title: "\(Int(viewModel.recordingSize.width)) × \(Int(viewModel.recordingSize.height))", trailing: "Any")
                configRow(icon: "video.slash", title: viewModel.selectedCamera, trailing: nil)
                configRow(icon: "mic.slash", title: viewModel.selectedMic, trailing: nil)
                configRow(icon: "cursorarrow.rays", title: OribarL10n.pick(en: "Click Animation", zh: "点击动画", language: language), trailing: nil)

                HStack(spacing: 8) {
                    HStack {
                        Image(systemName: "waveform")
                            .font(.system(size: 13))
                        Spacer()
                        OribarSwitchToggle(isOn: $viewModel.recordSystemAudio, tint: tokens.accent.swiftUIColor, isMini: true)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1))

                    HStack {
                        Image(systemName: "command")
                            .font(.system(size: 13))
                        Spacer()
                        OribarSwitchToggle(isOn: $viewModel.showKeystrokeHUD, tint: tokens.accent.swiftUIColor, isMini: true)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1))
                }

                Button {
                    if viewModel.isRecording {
                        viewModel.isRecording = false
                        viewModel.service?.stopRecording()
                    } else {
                        viewModel.isRecording = true
                        viewModel.service?.startRecording(
                            region: viewModel.recordingRect,
                            displayID: viewModel.selectionDisplayID,
                            format: viewModel.recordingFormat,
                            includeAudio: viewModel.recordSystemAudio,
                            showKeystrokes: viewModel.showKeystrokeHUD,
                            clickStyle: viewModel.clickRingStyle
                        )
                    }
                } label: {
                    Label(
                        viewModel.isRecording
                            ? OribarL10n.pick(en: "Stop Recording", zh: "停止录制", language: language)
                            : OribarL10n.pick(en: "Start Recording", zh: "开始录制", language: language),
                        systemImage: viewModel.isRecording ? "stop.circle.fill" : "record.circle"
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(
                        Capsule().fill(
                            viewModel.isRecording
                                ? AnyShapeStyle(Color(hex: "#FF3B30"))
                                : AnyShapeStyle(LinearGradient(colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")], startPoint: .leading, endPoint: .trailing))
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(width: 280)
            .oribarSurface(tokens: tokens, cornerRadius: 16)
        }
    }

    private func configRow(icon: String, title: String, trailing: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 12.5))
                .foregroundColor(tokens.primaryText.swiftUIColor)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1)
        )
    }

    private func clickRingOption(_ style: ClickRingStyle) -> some View {
        let selected = viewModel.clickRingStyle == style
        return Button {
            viewModel.clickRingStyle = style
        } label: {
            ZStack {
                if style == .burstRays {
                    Image(systemName: "sun.max")
                        .font(.system(size: 26))
                        .foregroundColor(Color(hex: "#0284C7"))
                } else {
                    Circle()
                        .stroke(style == .blueRing ? Color(hex: "#0284C7") : Color.black, lineWidth: selected ? 2.5 : 1.5)
                        .frame(width: 34, height: 34)
                }
                Image(systemName: "cursorarrow")
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                    .offset(x: 2, y: 2)
            }
            .frame(width: 42, height: 42)
            .background(Circle().fill(selected ? Color(hex: "#0284C7").opacity(0.12) : Color.clear))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Lark-style Recording Selection Bar, Live HUD, Region Border & Completion Card

public struct RecordingSelectionToolbarView: View {
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.overlayMode = .screenshot
            } label: {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#0284C7"))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(hex: "#0284C7").opacity(0.12))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(en: "Switch to Screenshot Mode", zh: "切换到截图模式", language: language))

            Divider().frame(height: 18)

            OribarSegmentedControl(
                selection: $viewModel.recordingFormat,
                items: RecordingOutputFormat.allCases.map { ($0, $0.rawValue, nil) },
                tokens: tokens
            )

            if viewModel.recordingFormat == .mp4 {
                iconToggle(
                    isOn: $viewModel.recordSystemAudio,
                    symbol: viewModel.recordSystemAudio ? "speaker.wave.2.fill" : "speaker.slash",
                    help: OribarL10n.pick(en: "Record System Audio", zh: "录制系统声音", language: language)
                )
                iconToggle(
                    isOn: $viewModel.recordMicrophone,
                    symbol: viewModel.recordMicrophone ? "mic.fill" : "mic.slash",
                    help: OribarL10n.pick(en: "Record Microphone", zh: "录制麦克风", language: language)
                )
            }

            Button {
                switch viewModel.clickRingStyle {
                case .darkRing: viewModel.clickRingStyle = .blueRing
                case .blueRing: viewModel.clickRingStyle = .burstRays
                case .burstRays: viewModel.clickRingStyle = .darkRing
                }
            } label: {
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 13))
                    .foregroundColor(viewModel.clickRingStyle == .blueRing ? Color(hex: "#0284C7") : tokens.primaryText.swiftUIColor)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tokens.accent.swiftUIColor.opacity(0.12))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(en: "Click Ring Animation", zh: "鼠标点击动画样式", language: language))

            iconToggle(
                isOn: $viewModel.showKeystrokeHUD,
                symbol: "command",
                help: OribarL10n.pick(en: "Show Keystroke HUD", zh: "显示按键提示", language: language)
            )

            Divider().frame(height: 18)

            Button {
                viewModel.service?.confirmCapture(rect: .zero, annotations: [], action: "cancel")
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Color(hex: "#FF3B30"))
                    .frame(width: 25, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(en: "Cancel (Esc)", zh: "取消 (Esc)", language: language))

            Button {
                viewModel.onStartRecordingSelection?(viewModel.selectionRect)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                    Text(OribarL10n.pick(en: "Record", zh: "开始录制", language: language))
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(Capsule().fill(Color(hex: "#FF3B30")))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(en: "Start Recording Selection (Enter)", zh: "开始录制选区 (Enter)", language: language))
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        .oribarSurface(tokens: tokens, cornerRadius: 12)
    }

    private func iconToggle(isOn: Binding<Bool>, symbol: String, help: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(isOn.wrappedValue ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isOn.wrappedValue ? tokens.accent.swiftUIColor.opacity(0.16) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

public struct RecordingRegionBorderView: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .stroke(Color(hex: "#FF3B30"), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .background(Color.clear)
            .allowsHitTesting(false)
    }
}

public struct RecordingActiveHUDView: View {
    @ObservedObject public var viewModel: CaptureSessionViewModel
    public let tokens: ThemeTokens
    public let language: String

    public init(
        viewModel: CaptureSessionViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    private var formattedDuration: String {
        let m = viewModel.recordingElapsedSeconds / 60
        let s = viewModel.recordingElapsedSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    public var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(viewModel.isRecordingPaused ? Color.orange : Color(hex: "#FF3B30"))
                .frame(width: 9, height: 9)

            Text(formattedDuration)
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundColor(tokens.primaryText.swiftUIColor)

            Text(viewModel.recordingFormat.rawValue)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(tokens.cardBackground.swiftUIColor))

            Divider().frame(height: 16)

            Button {
                viewModel.onPauseResumeRecording?()
            } label: {
                Image(systemName: viewModel.isRecordingPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(
                en: viewModel.isRecordingPaused ? "Resume Recording" : "Pause Recording",
                zh: viewModel.isRecordingPaused ? "继续录制" : "暂停录制",
                language: language
            ))

            Button {
                viewModel.onStopRecording?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(OribarL10n.pick(en: "Stop", zh: "停止", language: language))
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Color(hex: "#FF3B30")))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(OribarL10n.pick(en: "Stop Recording & Save", zh: "停止并完成录制", language: language))
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .oribarSurface(tokens: tokens, cornerRadius: 20)
    }
}

public struct RecordingCompletionView: View {
    public let completion: RecordingCompletionDTO
    public let tokens: ThemeTokens
    public let language: String
    public let onRevealInFinder: (URL) -> Void
    public let onCopyFile: (URL) -> Void
    public let onSaveAs: (URL) -> Void
    public let onOpenFile: (URL) -> Void
    public let onDismiss: () -> Void

    public init(
        completion: RecordingCompletionDTO,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        onRevealInFinder: @escaping (URL) -> Void,
        onCopyFile: @escaping (URL) -> Void,
        onSaveAs: @escaping (URL) -> Void,
        onOpenFile: @escaping (URL) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.completion = completion
        self.tokens = tokens
        self.language = language
        self.onRevealInFinder = onRevealInFinder
        self.onCopyFile = onCopyFile
        self.onSaveAs = onSaveAs
        self.onOpenFile = onOpenFile
        self.onDismiss = onDismiss
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: completion.fileSizeBytes, countStyle: .file)
    }

    private var formattedDuration: String {
        let total = max(1, Int(completion.durationSeconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(hex: "#FF3B30").opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: completion.format == .gif ? "photo.on.rectangle" : "video.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(Color(hex: "#FF3B30"))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(OribarL10n.pick(en: "Recording Saved", zh: "录屏已完成", language: language))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Text(completion.fileURL.lastPathComponent)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .lineLimit(1)
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                statChip(completion.format.rawValue)
                statChip(formattedDuration)
                statChip("\(Int(completion.pixelSize.width))×\(Int(completion.pixelSize.height))")
                statChip(formattedSize)
            }

            HStack(spacing: 8) {
                OribarPillButton(
                    OribarL10n.pick(en: "Reveal", zh: "在访达显示", language: language),
                    systemImage: "folder"
                ) { onRevealInFinder(completion.fileURL) }

                OribarPillButton(
                    OribarL10n.pick(en: "Save As…", zh: "另存为…", language: language),
                    systemImage: "square.and.arrow.down"
                ) { onSaveAs(completion.fileURL) }

                OribarPillButton(
                    OribarL10n.pick(en: "Open", zh: "播放预览", language: language),
                    systemImage: "play.circle"
                ) { onOpenFile(completion.fileURL) }

                Spacer()

                OribarPillButton(
                    OribarL10n.pick(en: "Copy File", zh: "复制文件", language: language),
                    systemImage: "doc.on.doc",
                    isProminent: true,
                    tint: tokens.accent.swiftUIColor
                ) { onCopyFile(completion.fileURL) }
            }
        }
        .padding(16)
        .frame(width: 440)
        .oribarSurface(tokens: tokens, cornerRadius: 14)
    }

    private func statChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundColor(tokens.primaryText.swiftUIColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
    }
}

// MARK: - Window Controllers for Pin, Drag Shelf & Capture Overlay

@MainActor
public final class PinImageWindowController {
    private var windows: [OribarFloatingPanel] = []

    public init() {}

    public func pin(title: String, image: NSImage? = nil, text: String? = nil) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = image?.size ?? CGSize(width: 300, height: 200)
        let frame = CGRect(
            x: visible.midX - min(size.width, 480) / 2,
            y: visible.midY - min(size.height, 360) / 2,
            width: max(220, min(size.width, 480)),
            height: max(140, min(size.height, 360))
        )
        let panel = OribarFloatingPanel(contentRect: frame, level: .floating)
        panel.contentView = NSHostingView(rootView: PinImageWindowView(title: title, image: image, pinnedText: text) { [weak panel] in
            panel?.close()
        })
        panel.orderFront(nil)
        windows.append(panel)
    }
}

@MainActor
public final class DragShelfWindowController {
    public let viewModel: CaptureSessionViewModel
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?
    private var lastOrigin: CGPoint?
    private var lastPresentedMode: DragShelfMode = .regular

    public var isVisible: Bool { panel?.isVisible ?? false }

    public init(viewModel: CaptureSessionViewModel, themeManager: ThemeManager = .shared) {
        self.viewModel = viewModel
        self.themeManager = themeManager
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    public func toggle(preferredMode: DragShelfMode = .regular) {
        if isVisible {
            hide()
        } else {
            let targetMode: DragShelfMode
            if preferredMode == .off {
                targetMode = (lastPresentedMode == .off) ? .regular : lastPresentedMode
            } else {
                targetMode = preferredMode
            }
            show(mode: targetMode)
        }
    }

    public func show(mode: DragShelfMode = SettingsStore.shared.snapshot.dragShelfMode) {
        guard mode != .off else {
            hide()
            return
        }
        lastPresentedMode = mode
        let lang = SettingsStore.shared.snapshot.preferredLanguage
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size: CGSize = {
            switch mode {
            case .mini: return CGSize(width: 22, height: 64)
            case .hanging: return CGSize(width: 800, height: 148)
            case .regular, .off: return CGSize(width: 252, height: 160)
            }
        }()
        let origin: CGPoint = {
            switch mode {
            case .mini:
                return CGPoint(x: frame.maxX - 24, y: frame.midY - size.height / 2)
            case .hanging:
                return CGPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height)
            case .regular, .off:
                if let saved = lastOrigin {
                    let clampedX = max(frame.minX, min(frame.maxX - size.width, saved.x))
                    let clampedY = max(frame.minY, min(frame.maxY - size.height, saved.y))
                    return CGPoint(x: clampedX, y: clampedY)
                }
                return CGPoint(x: frame.maxX - size.width - 20, y: frame.minY + 40)
            }
        }()
        let panelRect = CGRect(origin: origin, size: size)
        let p = panel ?? OribarFloatingPanel(contentRect: panelRect, level: .floating)
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.level = .floating
        p.isMovable = true
        p.isMovableByWindowBackground = (mode != .mini)
        p.onMoveEndedCallback = { [weak self] movedFrame in
            if mode == .regular {
                self?.lastOrigin = movedFrame.origin
            }
        }
        p.setFrame(panelRect, display: true)
        p.contentView = NSHostingView(rootView: DragShelfView(
            viewModel: viewModel,
            mode: mode,
            tokens: themeManager.tokens,
            language: lang,
            onExpandMini: { [weak self] in
                self?.show(mode: .regular)
            }
        ))
        panel = p
        p.orderFrontRegardless()
    }
}
