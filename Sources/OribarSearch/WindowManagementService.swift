import AppKit
import ApplicationServices
import Foundation
import OribarCore

/// Errors surfaced by `WindowManagementService` without bypassing Accessibility TCC.
public enum WindowManagementError: Error, LocalizedError, Equatable, Sendable {
    case accessibilityPermissionRequired
    case noFrontmostWindow
    case unsupportedWindow
    case noRestoreFrame
    case noAdjacentDisplay
    case invalidCustomLayout(String)

    public var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            return "Accessibility permission is required to arrange windows."
        case .noFrontmostWindow:
            return "No active window found."
        case .unsupportedWindow:
            return "This window cannot be moved or resized."
        case .noRestoreFrame:
            return "There is no previous window position to restore."
        case .noAdjacentDisplay:
            return "No other display is available."
        case .invalidCustomLayout(let reason):
            return reason
        }
    }
}

/// Screen descriptor in top-left AX coordinate space (`y = 0` at primary screen top).
public struct ManagedScreenFrame: Equatable, Sendable {
    public let id: String
    public let entireBounds: CGRect
    public let visibleArea: CGRect

    public init(id: String, entireBounds: CGRect, visibleArea: CGRect) {
        self.id = id
        self.entireBounds = entireBounds
        self.visibleArea = visibleArea
    }
}

public struct ManagedWindowSnapshot: Equatable, Sendable {
    public let windowKey: String
    public let frame: CGRect

    public init(windowKey: String, frame: CGRect) {
        self.windowKey = windowKey
        self.frame = frame
    }
}

/// Abstract system driver allowing real `AXUIElement` window control and deterministic unit tests.
public protocol WindowSystemDriver: Sendable {
    func isAccessibilityTrusted() -> Bool
    func availableScreens() -> [ManagedScreenFrame]
    func frontmostWindow() -> ManagedWindowSnapshot?
    func setFrontmostWindowFrame(_ frame: CGRect) -> Bool
}

/// Live macOS `AXUIElement` + `NSScreen` implementation.
public struct LiveAXWindowSystemDriver: WindowSystemDriver {
    public init() {}

    public func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public func availableScreens() -> [ManagedScreenFrame] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let primaryMaxY = primary.frame.maxY

        return screens.enumerated().map { idx, screen in
            let entireAX = Self.cocoaToAX(rect: screen.frame, primaryScreenHeight: primaryMaxY)
            let visibleAX = Self.cocoaToAX(rect: screen.visibleFrame, primaryScreenHeight: primaryMaxY)
            let screenNum = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "\(idx)"
            return ManagedScreenFrame(id: screenNum, entireBounds: entireAX, visibleArea: visibleAX)
        }
    }

    public func frontmostWindow() -> ManagedWindowSnapshot? {
        guard AXIsProcessTrusted(),
              let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return nil
        }

        let axApp = AXUIElementCreateApplication(frontApp.processIdentifier)
        guard let window = focusedOrFirstWindow(for: axApp),
              let frame = readFrame(of: window) else {
            return nil
        }

        let title = copyString(window, attr: kAXTitleAttribute as CFString) ?? ""
        let key = "\(frontApp.processIdentifier):\(frontApp.bundleIdentifier ?? "app"):\(title)"
        return ManagedWindowSnapshot(windowKey: key, frame: frame)
    }

    public func setFrontmostWindowFrame(_ frame: CGRect) -> Bool {
        guard AXIsProcessTrusted(),
              let frontApp = NSWorkspace.shared.frontmostApplication,
              let window = focusedOrFirstWindow(for: AXUIElementCreateApplication(frontApp.processIdentifier)) else {
            return false
        }

        var origin = frame.origin
        var size = frame.size
        guard let posVal = AXValueCreate(.cgPoint, &origin),
              let sizeVal = AXValueCreate(.cgSize, &size) else {
            return false
        }

        // Apply size -> position -> size so macOS minimum/maximum constraints settle accurately
        let s1 = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
        let p1 = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
        let s2 = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
        return p1 == .success && (s1 == .success || s2 == .success)
    }

    public static func cocoaToAX(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private func focusedOrFirstWindow(for axApp: AXUIElement) -> AXUIElement? {
        var focusedObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedObj) == .success,
           let focusedObj {
            return (focusedObj as! AXUIElement)
        }
        var windowsObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsObj) == .success,
           let list = windowsObj as? [AXUIElement] {
            return list.first
        }
        return nil
    }

    private func readFrame(of window: AXUIElement) -> CGRect? {
        var posObj: CFTypeRef?
        var sizeObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posObj) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeObj) == .success,
              let posObj, let sizeObj else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posObj as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeObj as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    private func copyString(_ element: AXUIElement, attr: CFString) -> String? {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &obj) == .success else { return nil }
        return obj as? String
    }
}

/// Executes all 33 `WindowLayoutPreset` actions, `halvesAndThirds` cycling, `restore` stack,
/// multi-display moves, and `CustomWindowLayout` CRUD + execution.
public final class WindowManagementService: @unchecked Sendable {
    private let settingsStore: SettingsStore
    private let driver: WindowSystemDriver
    private let lock = NSLock()
    private var restoreHistoryByWindow: [String: CGRect] = [:]
    private var lastAppliedPresetByWindow: [String: WindowLayoutPreset] = [:]

    public init(
        settingsStore: SettingsStore = .shared,
        driver: WindowSystemDriver = LiveAXWindowSystemDriver()
    ) {
        self.settingsStore = settingsStore
        self.driver = driver
    }

    @discardableResult
    public func applyPreset(_ preset: WindowLayoutPreset) throws -> CGRect {
        guard driver.isAccessibilityTrusted() else {
            throw WindowManagementError.accessibilityPermissionRequired
        }
        guard let window = driver.frontmostWindow() else {
            throw WindowManagementError.noFrontmostWindow
        }
        let screens = driver.availableScreens()
        guard !screens.isEmpty else {
            throw WindowManagementError.noAdjacentDisplay
        }

        let currentScreenIndex = screenIndex(containing: window.frame, in: screens)
        let currentScreen = screens[currentScreenIndex]
        let config = settingsStore.snapshot.windowGapConfig

        let effectivePreset: WindowLayoutPreset
        let targetScreen: ManagedScreenFrame

        switch preset {
        case .previousDisplay:
            guard screens.count > 1 else { throw WindowManagementError.noAdjacentDisplay }
            let prevIdx = (currentScreenIndex - 1 + screens.count) % screens.count
            targetScreen = screens[prevIdx]
            effectivePreset = .previousDisplay
        case .nextDisplay:
            guard screens.count > 1 else { throw WindowManagementError.noAdjacentDisplay }
            let nextIdx = (currentScreenIndex + 1) % screens.count
            targetScreen = screens[nextIdx]
            effectivePreset = .nextDisplay
        default:
            targetScreen = currentScreen
            effectivePreset = resolvedCyclingPreset(requested: preset, windowKey: window.windowKey, mode: config.cycling)
        }

        let targetFrame: CGRect
        if effectivePreset == .restore {
            lock.lock()
            let saved = restoreHistoryByWindow[window.windowKey]
            lock.unlock()
            guard let saved else {
                throw WindowManagementError.noRestoreFrame
            }
            targetFrame = saved
        } else {
            lock.lock()
            if restoreHistoryByWindow[window.windowKey] == nil {
                restoreHistoryByWindow[window.windowKey] = window.frame
            }
            lock.unlock()

            targetFrame = effectivePreset.targetFrame(
                current: window.frame,
                visibleFrame: targetScreen.visibleArea,
                gaps: config,
                previousFrame: nil
            )
        }

        guard driver.setFrontmostWindowFrame(targetFrame) else {
            throw WindowManagementError.unsupportedWindow
        }

        lock.lock()
        lastAppliedPresetByWindow[window.windowKey] = effectivePreset
        if effectivePreset == .restore {
            restoreHistoryByWindow.removeValue(forKey: window.windowKey)
        }
        lock.unlock()

        return targetFrame
    }

    @discardableResult
    public func applyCustomLayout(_ layout: CustomWindowLayout) throws -> CGRect {
        guard driver.isAccessibilityTrusted() else {
            throw WindowManagementError.accessibilityPermissionRequired
        }
        guard let window = driver.frontmostWindow() else {
            throw WindowManagementError.noFrontmostWindow
        }
        let screens = driver.availableScreens()
        guard !screens.isEmpty else {
            throw WindowManagementError.noAdjacentDisplay
        }

        let currentScreen = screens[screenIndex(containing: window.frame, in: screens)]
        guard let target = layout.resolvedFrame(
            current: window.frame,
            visibleArea: currentScreen.visibleArea,
            entireScreen: currentScreen.entireBounds
        ) else {
            throw WindowManagementError.invalidCustomLayout("These operations cannot produce a valid layout.")
        }

        lock.lock()
        if restoreHistoryByWindow[window.windowKey] == nil {
            restoreHistoryByWindow[window.windowKey] = window.frame
        }
        lock.unlock()

        guard driver.setFrontmostWindowFrame(target) else {
            throw WindowManagementError.unsupportedWindow
        }
        return target
    }

    // MARK: - Custom Layout CRUD & Validation

    public func customLayouts() -> [CustomWindowLayout] {
        settingsStore.snapshot.customWindowLayouts
    }

    public func saveCustomLayout(_ layout: CustomWindowLayout) throws {
        let trimmedName = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw WindowManagementError.invalidCustomLayout("Enter a name.")
        }
        guard !layout.operations.isEmpty else {
            throw WindowManagementError.invalidCustomLayout("Add at least one operation.")
        }
        let sampleBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        guard layout.resolvedFrame(current: CGRect(x: 100, y: 100, width: 600, height: 400), visibleArea: sampleBounds, entireScreen: sampleBounds) != nil else {
            throw WindowManagementError.invalidCustomLayout("These operations cannot produce a valid layout.")
        }

        let duplicate = settingsStore.snapshot.customWindowLayouts.contains {
            $0.id != layout.id && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame
        }
        if duplicate {
            throw WindowManagementError.invalidCustomLayout("This name is already in use.")
        }

        settingsStore.update { snap in
            if let idx = snap.customWindowLayouts.firstIndex(where: { $0.id == layout.id }) {
                snap.customWindowLayouts[idx] = layout
            } else {
                snap.customWindowLayouts.append(layout)
            }
        }
    }

    public func deleteCustomLayout(id: String) {
        settingsStore.update { snap in
            snap.customWindowLayouts.removeAll { $0.id == id }
        }
    }

    // MARK: - Helpers

    private func resolvedCyclingPreset(
        requested: WindowLayoutPreset,
        windowKey: String,
        mode: WindowCyclingMode
    ) -> WindowLayoutPreset {
        guard mode == .halvesAndThirds else { return requested }
        lock.lock()
        let prev = lastAppliedPresetByWindow[windowKey]
        lock.unlock()

        switch requested {
        case .leftHalf:
            if prev == .leftHalf { return .firstTwoThirds }
            if prev == .firstTwoThirds { return .firstThird }
            return .leftHalf
        case .rightHalf:
            if prev == .rightHalf { return .lastTwoThirds }
            if prev == .lastTwoThirds { return .lastThird }
            return .rightHalf
        default:
            return requested
        }
    }

    private func screenIndex(containing frame: CGRect, in screens: [ManagedScreenFrame]) -> Int {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if let idx = screens.firstIndex(where: { $0.entireBounds.contains(center) }) {
            return idx
        }
        var bestIdx = 0
        var bestArea: CGFloat = -1
        for (idx, screen) in screens.enumerated() {
            let area = screen.entireBounds.intersection(frame).width * screen.entireBounds.intersection(frame).height
            if area > bestArea {
                bestArea = area
                bestIdx = idx
            }
        }
        return bestIdx
    }
}

/// Exposes all 33 `WindowLayoutPreset` actions + user custom layouts in Oribar launcher search.
public final class WindowManagementProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.windowmanagement"
    public let displayName = "Window Management"
    public let supportedCategories: [SearchCategory] = [.windowLayout]
    public let triggerKeywords = ["window", "wm", "chuangkou"]

    public let service: WindowManagementService
    private let settingsStore: SettingsStore

    public static let chineseKeywordsByPreset: [WindowLayoutPreset: [String]] = [
        .leftHalf: ["左半屏", "zuobanping", "left"],
        .rightHalf: ["右半屏", "youbanping", "right"],
        .topHalf: ["上半屏", "shangbanping", "top"],
        .bottomHalf: ["下半屏", "xiabanping", "bottom"],
        .topLeft: ["左上角", "zuoshangjiao"],
        .topRight: ["右上角", "youshangjiao"],
        .bottomLeft: ["左下角", "zuoxiajiao"],
        .bottomRight: ["右下角", "youxiajiao"],
        .firstThird: ["左三分之一"],
        .centerThird: ["中三分之一"],
        .lastThird: ["右三分之一"],
        .firstTwoThirds: ["左三分之二"],
        .lastTwoThirds: ["右三分之二"],
        .maximize: ["最大化", "zuidahua", "max"],
        .almostMaximize: ["几乎最大化", "jihuzuidahua"],
        .center: ["居中", "juzhong"],
        .larger: ["放大", "fangda"],
        .smaller: ["缩小", "suoxiao"],
        .restore: ["恢复", "huifu", "undo"],
        .previousDisplay: ["上一显示器", "shangyixianshiqi"],
        .nextDisplay: ["下一显示器", "xiayixianshiqi"]
    ]

    public init(
        service: WindowManagementService? = nil,
        settingsStore: SettingsStore = .shared
    ) {
        self.settingsStore = settingsStore
        self.service = service ?? WindowManagementService(settingsStore: settingsStore)
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || query.activeExtensionID == "WINDOW" else {
            return []
        }

        let spec = ParsedQuerySpec(query: query)
        var results: [SearchItem] = []

        for preset in WindowLayoutPreset.allCases {
            let extraKeywords = (Self.chineseKeywordsByPreset[preset] ?? []) + [preset.rawValue, "window"]
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 480.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: preset.displayName,
                    subtitle: preset.rawValue,
                    keywords: extraKeywords,
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            results.append(SearchItem(
                id: "wm:preset:\(preset.rawValue)",
                title: preset.displayName,
                subtitle: "Window Management · \(preset.rawValue)",
                category: .windowLayout,
                iconName: iconName(for: preset),
                keywords: extraKeywords,
                score: eval.score - 25.0,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "applyWindowLayout", kind: .execute, title: "Apply Layout", iconName: "macwindow", commandBadge: "O", isPrimary: true)
                ],
                preview: .metadata(
                    title: preset.displayName,
                    subtitle: "Window Management Preset",
                    iconPath: nil,
                    rows: [
                        MetadataRow(label: "Preset", value: preset.rawValue),
                        MetadataRow(label: "Cycling", value: settingsStore.snapshot.windowGapConfig.cycling.rawValue)
                    ]
                ),
                metadata: ["presetID": preset.rawValue]
            ))
        }

        for custom in service.customLayouts() {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 520.0, matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: custom.name,
                    subtitle: "Custom Window Layout",
                    keywords: [custom.alias ?? "", "window", "custom"],
                    alias: custom.alias,
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            results.append(SearchItem(
                id: "wm:custom:\(custom.id)",
                title: custom.name,
                subtitle: "Custom Layout · \(custom.operations.count) operations",
                category: .windowLayout,
                iconName: "rectangle.3.group",
                alias: custom.alias,
                score: eval.score,
                matchRanges: eval.matchRanges,
                actions: [
                    ActionItem(id: "applyCustomWindowLayout", kind: .execute, title: "Apply Custom Layout", iconName: "macwindow", commandBadge: "O", isPrimary: true)
                ],
                metadata: ["customLayoutID": custom.id]
            ))
        }

        return results.sorted { $0.score > $1.score }
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if let presetRaw = item.metadata["presetID"], let preset = WindowLayoutPreset(rawValue: presetRaw) {
            do {
                _ = try service.applyPreset(preset)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Applied \(preset.displayName)")
            } catch {
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: error.localizedDescription)
            }
        }
        if let customID = item.metadata["customLayoutID"],
           let custom = service.customLayouts().first(where: { $0.id == customID }) {
            do {
                _ = try service.applyCustomLayout(custom)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Applied \(custom.name)")
            } catch {
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: error.localizedDescription)
            }
        }
        return ActionExecutionResult(shouldDismissLauncher: false)
    }

    private func iconName(for preset: WindowLayoutPreset) -> String {
        switch preset {
        case .leftHalf, .firstThird, .firstTwoThirds, .firstThreeQuarters, .firstFourFifths, .leftCenter:
            return "rectangle.lefthalf.filled"
        case .rightHalf, .lastThird, .lastTwoThirds, .lastThreeQuarters, .lastFourFifths, .rightCenter:
            return "rectangle.righthalf.filled"
        case .topHalf, .topThreeQuarters, .topFourFifths, .topCenter:
            return "rectangle.tophalf.filled"
        case .bottomHalf, .bottomThreeQuarters, .bottomFourFifths, .bottomCenter:
            return "rectangle.bottomhalf.filled"
        case .maximize, .almostMaximize:
            return "arrow.up.left.and.arrow.down.right.square"
        case .restore:
            return "arrow.uturn.backward.square"
        case .previousDisplay, .nextDisplay:
            return "display.2"
        default:
            return "macwindow"
        }
    }
}
