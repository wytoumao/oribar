import AppKit
import Combine
import Foundation
import OribarCore
import SwiftUI

// MARK: - Command Confirmation Modal & Keyboard Clean Overlay

public struct CommandConfirmationModalView: View {
    public let commandTitle: String
    public let tokens: ThemeTokens
    public let language: String
    public let onCancel: () -> Void
    public let onConfirm: () -> Void

    public init(
        commandTitle: String,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.commandTitle = commandTitle
        self.tokens = tokens
        self.language = language
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.32)
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.orange)

                Text(
                    OribarL10n.isChinese(language)
                        ? "是否确定执行「\(commandTitle)」"
                        : "Confirm executing \"\(commandTitle)\"?"
                )
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundColor(tokens.primaryText.swiftUIColor)

                Text(
                    OribarL10n.pick(
                        en: "Once confirmed, this system command cannot be undone.",
                        zh: "一旦确定，中途无法终止。",
                        language: language
                    )
                )
                .font(.system(size: 12))
                .foregroundColor(tokens.secondaryText.swiftUIColor)

                HStack(spacing: 12) {
                    OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language), isCompact: false, action: onCancel)
                    OribarPillButton(OribarL10n.pick(en: "Confirm", zh: "确定", language: language), isProminent: true, tint: tokens.accent.swiftUIColor, isCompact: false, action: onConfirm)
                }
                .padding(.top, 4)
            }
            .padding(22)
            .frame(width: 320)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tokens.cardBackground.swiftUIColor)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 18, x: 0, y: 10)
        }
    }
}

public struct KeyboardCleanOverlayView: View {
    public var holdProgress: Double
    public var onExit: (() -> Void)?

    public init(holdProgress: Double = 0.0, onExit: (() -> Void)? = nil) {
        self.holdProgress = holdProgress
        self.onExit = onExit
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.84)
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 5)
                        .frame(width: 84, height: 84)
                    Circle()
                        .trim(from: 0, to: holdProgress)
                        .stroke(
                            LinearGradient(
                                colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .frame(width: 84, height: 84)
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "keyboard")
                        .font(.system(size: 32))
                        .foregroundColor(.white)
                }

                Text("Screen & Keyboard Clean Mode")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white)

                Text("Input is locked while cleaning. Hold Esc for 2 seconds to unlock.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.75))

                if let onExit {
                    OribarPillButton("Unlock Now", isCompact: false, action: onExit)
                }
            }
        }
    }
}

// MARK: - Keyboard Clean Overlay Controller (key-capable panel, input lock, 2 s hold-Esc unlock)

/// Observable hold-Esc progress (`0.0 … 1.0`) for the live keyboard-clean overlay.
@MainActor
public final class KeyboardCleanOverlayModel: ObservableObject {
    @Published public var holdProgress: Double = 0.0
    public init() {}
}

private struct KeyboardCleanOverlayLiveView: View {
    @ObservedObject var model: KeyboardCleanOverlayModel
    let onExit: () -> Void

    var body: some View {
        KeyboardCleanOverlayView(holdProgress: model.holdProgress, onExit: onExit)
    }
}

/// Borderless full-screen panel that **can** become key, so keystrokes are delivered to Oribar
/// (and swallowed) instead of leaking into the previously focused app while cleaning.
public final class KeyboardCleanOverlayPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
}

@MainActor
public final class KeyboardCleanOverlayController {
    public static let holdToUnlockDuration: TimeInterval = 2.0

    public let model = KeyboardCleanOverlayModel()
    public private(set) var panel: KeyboardCleanOverlayPanel?
    private var eventMonitor: Any?
    private var holdTimer: Timer?
    private var escHoldStartedAt: Date?
    private var previousFrontmostApp: NSRunningApplication?

    public init() {}

    public var isActive: Bool { panel?.isVisible ?? false }

    public func present(on screen: NSScreen? = NSScreen.main ?? NSScreen.screens.first) {
        guard let screen else { return }
        let frame = screen.frame
        let p = panel ?? KeyboardCleanOverlayPanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.setFrame(frame, display: true)
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.level = .screenSaver // isFloatingPanel resets level; re-apply.
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        model.holdProgress = 0
        p.contentView = NSHostingView(
            rootView: KeyboardCleanOverlayLiveView(model: model) { [weak self] in
                self?.dismiss()
            }
        )
        panel = p

        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }
        installEventMonitor()
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
    }

    public func dismiss() {
        cancelHold()
        removeEventMonitor()
        panel?.orderOut(nil)
        let previous = previousFrontmostApp
        previousFrontmostApp = nil
        if let previous, !previous.isTerminated {
            previous.activate()
        }
    }

    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, self.isActive else { return event }
            self.handle(event)
            return nil // Input is locked: every key event is swallowed while cleaning.
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func handle(_ event: NSEvent) {
        guard event.keyCode == 53 else { return }
        switch event.type {
        case .keyDown:
            guard escHoldStartedAt == nil else { return } // auto-repeat while held
            beginHold()
        case .keyUp:
            cancelHold()
        default:
            break
        }
    }

    private func beginHold() {
        escHoldStartedAt = Date()
        model.holdProgress = 0
        holdTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tickHold()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    private func tickHold() {
        guard let started = escHoldStartedAt else { return }
        let progress = min(1.0, Date().timeIntervalSince(started) / Self.holdToUnlockDuration)
        model.holdProgress = progress
        if progress >= 1.0 {
            dismiss()
        }
    }

    private func cancelHold() {
        holdTimer?.invalidate()
        holdTimer = nil
        escHoldStartedAt = nil
        model.holdProgress = 0
    }
}

// MARK: - Onboarding Wizard (686 × 490 pt)

public struct OnboardingWizardView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject private var permissionMonitor = SystemPermissionMonitor.shared
    public let tokens: ThemeTokens
    public let launchHotkey: HotkeyDescriptor
    public let language: String
    public let appIconVariant: Int
    public let onFinish: () -> Void

    public init(
        tokens: ThemeTokens,
        launchHotkey: HotkeyDescriptor? = nil,
        preferredLanguage: String? = nil,
        appIconVariant: Int? = nil,
        onFinish: @escaping () -> Void = {}
    ) {
        self.tokens = tokens
        self.launchHotkey = launchHotkey ?? SettingsStore.shared.snapshot.launchHotkey
        self.language = preferredLanguage ?? SettingsStore.shared.snapshot.preferredLanguage
        self.appIconVariant = appIconVariant ?? SettingsStore.shared.snapshot.appIconVariant
        self.onFinish = onFinish
    }

    private var lang: String { language }

    public var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#34D399").opacity(0.26), Color(hex: "#0284C7").opacity(0.10), .clear],
                            center: .center,
                            startRadius: 12,
                            endRadius: 72
                        )
                    )
                    .frame(width: 136, height: 136)

                OribarBrandIcon(size: 88, variant: appIconVariant)
            }
            .padding(.top, 14)

            VStack(spacing: 6) {
                Text(OribarL10n.pick(en: "Welcome to Oribar", zh: "欢迎使用 Oribar（折羽）", language: lang))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                Text(OribarL10n.pick(
                    en: "Instant App & Pinyin Search · Clipboard History · Aggregate Translate · Capture & AI",
                    zh: "极速拼音启动 · 历史剪贴板 · 聚合翻译 · 截图标注 OCR 与 AI 对话",
                    language: lang
                ))
                .font(.system(size: 13))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
            }

            HStack(spacing: 12) {
                permissionCard("Accessibility", detail: "Window Mgmt & Paste", granted: permissionMonitor.accessibilityGranted)
                permissionCard("Screen Recording", detail: "Capture & OCR", granted: permissionMonitor.screenRecordingGranted)
                permissionCard("Full Disk Access", detail: "Bookmarks & Files", granted: permissionMonitor.fullDiskAccessGranted)
            }
            .padding(.horizontal, 28)
            .onAppear {
                if !isOffscreenSnapshot {
                    permissionMonitor.refreshAsync()
                }
            }

            HStack(spacing: 10) {
                Text("Launch anytime with")
                    .font(.system(size: 13))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Text(launchHotkey.displayString)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: "#0284C7"))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: "#0284C7").opacity(0.14)))
            }

            Spacer()

            Button(action: onFinish) {
                Text("Get Started")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 180, height: 38)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    )
                    .shadow(color: Color(hex: "#0284C7").opacity(0.28), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 26)
        }
        .frame(width: SecondaryPanelGeometry.onboardingSize.width, height: SecondaryPanelGeometry.onboardingSize.height)
        .background(tokens.isDark ? Color(hex: "#1E1E20") : Color(hex: "#F8F8FA"))
    }

    private func permissionCard(_ title: String, detail: String, granted: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.seal.fill" : "shield.lefthalf.filled")
                .font(.system(size: 24))
                .foregroundColor(granted ? .green : .orange)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tokens.primaryText.swiftUIColor)
            Text(detail)
                .font(.system(size: 11))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tokens.cardBackground.swiftUIColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tokens.divider.swiftUIColor.opacity(0.7), lineWidth: 0.75)
        )
    }
}

@MainActor
public final class OnboardingWindowController {
    private var window: NSWindow?

    public init() {}

    public func show(tokens: ThemeTokens = ThemeManager.shared.tokens) {
        let size = SecondaryPanelGeometry.onboardingSize
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let win = window ?? NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "Welcome to Oribar"
        win.appearance = NSAppearance(named: tokens.isDark ? .darkAqua : .aqua)
        win.contentView = NSHostingView(rootView: OnboardingWizardView(tokens: tokens) { [weak win] in
            win?.close()
        })
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Menu Bar Popover & NSStatusItem Controller

public enum MenuBarAction: Sendable {
    case openSearch
    case openClipboard
    case openSnippets
    case openScreenshot
    case openScreenRecord
    case openGIFRecord
    case toggleDragShelf
    case openTranslate
    case openOCR
    case openAIChat
    case openNotes
    case openVault
    case openSettings
    case quit
}

public struct MenuBarPopoverView: View {
    public let tokens: ThemeTokens
    public let settings: SettingsSnapshot
    public let milestone: Int
    public let onAction: (MenuBarAction) -> Void

    public init(
        tokens: ThemeTokens,
        settings: SettingsSnapshot = SettingsStore.shared.snapshot,
        milestone: Int = 100,
        onAction: @escaping (MenuBarAction) -> Void = { _ in }
    ) {
        self.tokens = tokens
        self.settings = settings
        self.milestone = milestone
        self.onAction = onAction
    }

    private var lang: String { settings.preferredLanguage }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                OribarBrandIcon(size: 32, variant: settings.appIconVariant)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Oribar")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Text(OribarL10n.pick(en: "v1.0.6 · Ready", zh: "折羽 · v1.0.6 · 就绪", language: lang))
                        .font(.system(size: 10.5))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                Spacer()
                UsageMedalBadge(milestone: milestone, isSearching: false, tokens: tokens)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            VStack(spacing: 2) {
                menuRow(icon: "magnifyingglass", title: OribarL10n.pick(en: "Open Search", zh: "打开搜索", language: lang), shortcut: settings.launchHotkey.displayString, action: .openSearch)
                menuRow(icon: "doc.on.clipboard", title: OribarL10n.pick(en: "Open Clipboard", zh: "打开剪贴板", language: lang), shortcut: settings.clipboardHotkey.displayString, action: .openClipboard)
                menuRow(icon: "scissors", title: OribarL10n.pick(en: "Snippets Manager", zh: "文本片段", language: lang), shortcut: settings.snippetHotkey.displayString, action: .openSnippets)

                Divider().padding(.vertical, 4)

                menuRow(icon: "camera.viewfinder", title: OribarL10n.pick(en: "Open Screenshot", zh: "截图与标注", language: lang), shortcut: settings.screenshotHotkey.displayString, action: .openScreenshot)
                menuRow(icon: "video", title: OribarL10n.pick(en: "Screen Recording", zh: "录制屏幕", language: lang), shortcut: settings.screenRecordHotkey.displayString, action: .openScreenRecord)
                menuRow(icon: "photo.on.rectangle", title: OribarL10n.pick(en: "GIF Recording", zh: "GIF 录制", language: lang), shortcut: nil, action: .openGIFRecord)
                menuRow(icon: "tray.and.arrow.down", title: OribarL10n.pick(en: "Drag Shelf", zh: "拖放暂存架", language: lang), shortcut: settings.dragShelfHotkey.displayString, action: .toggleDragShelf)

                Divider().padding(.vertical, 4)

                menuRow(icon: "character.book.closed", title: OribarL10n.pick(en: "Input Translate", zh: "Oribar 速译", language: lang), shortcut: settings.translateHotkey.displayString, action: .openTranslate)
                menuRow(icon: "text.viewfinder", title: OribarL10n.pick(en: "Open OCR / QR", zh: "文本识别 OCR", language: lang), shortcut: settings.ocrHotkey.displayString, action: .openOCR)
                menuRow(icon: "sparkles", title: OribarL10n.pick(en: "Open GPT AI", zh: "GPT AI 对话", language: lang), shortcut: settings.gptAIHotkey.displayString, action: .openAIChat)
                menuRow(icon: "note.text", title: OribarL10n.pick(en: "Oribar Notes", zh: "Oribar 笔记", language: lang), shortcut: settings.quickNoteHotkey.displayString, action: .openNotes)
                menuRow(icon: "lock.shield", title: OribarL10n.pick(en: "Local Vault", zh: "本地加密保险库", language: lang), shortcut: settings.vaultHotkey.displayString, action: .openVault)

                Divider().padding(.vertical, 4)

                menuRow(icon: "gearshape", title: OribarL10n.pick(en: "Open Settings…", zh: "打开设置…", language: lang), shortcut: "⌘,", action: .openSettings)
                menuRow(icon: "power", title: OribarL10n.pick(en: "Quit Oribar", zh: "退出 Oribar", language: lang), shortcut: "⌘Q", action: .quit)
            }
            .padding(.top, 6)
            .padding(.bottom, 10)
            .padding(.horizontal, 6)
        }
        .frame(width: 268)
        .oribarSurface(tokens: tokens, cornerRadius: 12)
    }

    private func menuRow(icon: String, title: String, shortcut: String?, action: MenuBarAction) -> some View {
        MenuBarActionRow(icon: icon, title: title, shortcut: shortcut, tokens: tokens) {
            onAction(action)
        }
    }
}

private struct MenuBarActionRow: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    let icon: String
    let title: String
    let shortcut: String?
    let tokens: ThemeTokens
    let action: () -> Void

    @UIState private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.accent.swiftUIColor)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill((isHovered && !isOffscreenSnapshot) ? tokens.primaryText.swiftUIColor.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

@MainActor
public final class MenuBarController: NSObject, NSPopoverDelegate {
    public let themeManager: ThemeManager
    public let settingsStore: SettingsStore
    public var onAction: ((MenuBarAction) -> Void)?
    public var milestoneProvider: (() -> Int)?

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var cachedMilestone: Int = 0
    private var globalDismissMonitor: Any?
    private var localDismissMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?

    public var isPopoverShown: Bool { popover?.isShown ?? false }

    public init(
        themeManager: ThemeManager = .shared,
        settingsStore: SettingsStore = .shared,
        onAction: ((MenuBarAction) -> Void)? = nil
    ) {
        self.themeManager = themeManager
        self.settingsStore = settingsStore
        self.onAction = onAction
        super.init()

        settingsStore.$snapshot
            .map(\.hideMenubarIcon)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hidden in
                self?.updateVisibility(hidden: hidden)
            }
            .store(in: &cancellables)
    }

    public func install() {
        updateVisibility(hidden: settingsStore.snapshot.hideMenubarIcon)
        refreshMilestoneAsync()
    }

    private func refreshMilestoneAsync() {
        guard let provider = milestoneProvider else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.cachedMilestone = provider()
        }
    }

    private func updateVisibility(hidden: Bool) {
        if hidden {
            closePopover()
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = OribarMenuBarTemplateIcon.makeImage()
        item.button?.toolTip = "Oribar（折羽）"
        item.button?.setAccessibilityLabel("Oribar")
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        statusItem = item
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if isPopoverShown {
            closePopover()
            return
        }
        showPopover(relativeTo: button.bounds, of: button)
    }

    public func showPopover(relativeTo positioningRect: NSRect, of positioningView: NSView) {
        closePopover()
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = false
        pop.delegate = self
        pop.appearance = NSAppearance(named: themeManager.tokens.isDark ? .darkAqua : .aqua)
        let host = NSHostingController(
            rootView: MenuBarPopoverView(
                tokens: themeManager.tokens,
                settings: settingsStore.snapshot,
                milestone: cachedMilestone
            ) { [weak self] action in
                self?.closePopover()
                self?.onAction?(action)
            }
        )
        pop.contentViewController = host
        // Size the popover before showing it. Otherwise AppKit places it for its 320×320 default and then grows it
        // from a fixed bottom edge, which pushes the top of the menu above the screen (BUG-O38).
        pop.contentSize = host.view.fittingSize
        popover = pop
        pop.show(relativeTo: positioningRect, of: positioningView, preferredEdge: .minY)
        // AppKit lets the arrow margin overlap the menu bar by a few points; keep the window below it.
        if let window = host.view.window,
           let visible = positioningView.window?.screen?.visibleFrame,
           window.frame.maxY > visible.maxY {
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.maxY - window.frame.height))
        }
        NSApp.activate(ignoringOtherApps: true)
        pop.contentViewController?.view.window?.makeKey()
        installDismissMonitors(for: pop)
        refreshMilestoneAsync()
    }

    public func closePopover() {
        removeDismissMonitors()
        if let active = popover {
            active.delegate = nil
            if active.isShown {
                active.performClose(nil)
            }
            popover = nil
        }
    }

    @discardableResult
    internal func handleLocalDismissEvent(_ event: NSEvent) -> NSEvent? {
        guard let pop = popover, pop.isShown else { return event }
        if event.type == .keyDown {
            if event.keyCode == 53 {
                closePopover()
                return nil
            }
            return event
        }
        if let popWindow = pop.contentViewController?.view.window {
            if event.window !== popWindow && event.window !== statusItem?.button?.window {
                closePopover()
            }
        } else {
            closePopover()
        }
        return event
    }

    private func installDismissMonitors(for pop: NSPopover) {
        removeDismissMonitors()
        let expectedPopoverID = ObjectIdentifier(pop)

        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            let close: @MainActor () -> Void = { [weak self] in
                guard let self, let active = self.popover, ObjectIdentifier(active) == expectedPopoverID else { return }
                self.closePopover()
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated(close)
            } else {
                Task { @MainActor in close() }
            }
        }

        localDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            self?.handleLocalDismissEvent(event) ?? event
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            let close: @MainActor () -> Void = { [weak self] in
                guard let self, let active = self.popover, ObjectIdentifier(active) == expectedPopoverID else { return }
                self.closePopover()
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated(close)
            } else {
                Task { @MainActor in close() }
            }
        }
    }

    private func removeDismissMonitors() {
        if let monitor = globalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            globalDismissMonitor = nil
        }
        if let monitor = localDismissMonitor {
            NSEvent.removeMonitor(monitor)
            localDismissMonitor = nil
        }
        if let observer = resignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            resignActiveObserver = nil
        }
    }

    nonisolated public func popoverDidClose(_ notification: Notification) {
        let closedID = (notification.object as AnyObject?).map { ObjectIdentifier($0) }
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            if let closedID,
               let active = self.popover,
               ObjectIdentifier(active) == closedID,
               !active.isShown {
                self.removeDismissMonitors()
                self.popover = nil
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(finish)
        } else {
            Task { @MainActor in finish() }
        }
    }
}
