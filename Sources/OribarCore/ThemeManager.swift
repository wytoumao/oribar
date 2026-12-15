import AppKit
import Combine
import Foundation
import SwiftUI

/// Manages active `ThemeID` and `ThemeStyle` (Classic vibrancy vs macOS 26+ Liquid Glass),
/// reacts to system appearance changes, and vends resolved `ThemeTokens`.
public final class ThemeManager: ObservableObject, @unchecked Sendable {
    public static let shared = ThemeManager()

    @Published public private(set) var tokens: ThemeTokens
    @Published public private(set) var themeID: ThemeID
    @Published public private(set) var themeStyle: ThemeStyle

    private var settingsCancellable: AnyCancellable?
    private var appearanceObserver: NSObjectProtocol?

    public init(settingsStore: SettingsStore = .shared) {
        let initial = settingsStore.snapshot
        let systemDark = Self.detectSystemDarkMode()
        self.themeID = initial.themeID
        self.themeStyle = initial.themeStyle
        self.tokens = ThemeTokens.resolve(
            themeID: initial.themeID,
            style: initial.themeStyle,
            systemIsDark: systemDark
        )

        self.settingsCancellable = settingsStore.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                self?.apply(themeID: snap.themeID, style: snap.themeStyle)
            }

        self.appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.apply(themeID: self.themeID, style: self.themeStyle)
        }
    }

    deinit {
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
    }

    public func apply(themeID: ThemeID, style: ThemeStyle) {
        let systemDark = Self.detectSystemDarkMode()
        self.themeID = themeID
        self.themeStyle = style
        self.tokens = ThemeTokens.resolve(themeID: themeID, style: style, systemIsDark: systemDark)
    }

    public static var isLiquidGlassSupported: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    public static func detectSystemDarkMode() -> Bool {
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        return style?.caseInsensitiveCompare("Dark") == .orderedSame
    }
}

/// AppKit NSVisualEffectView wrapper for macOS 14/15 and Classic blur themes.
public struct OribarVisualEffectBackdrop: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let isDark: Bool

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        isDark: Bool
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.isDark = isDark
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.material = material
        view.blendingMode = blendingMode
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
}

/// SwiftUI background modifier applying macOS 26+ Liquid Glass when `ThemeStyle.glass` is active,
/// or Classic vibrancy / solid / gradient theme backgrounds on macOS 14+ and Classic style.
/// Automatically uses pure SwiftUI material/gradient rendering during offscreen `SelfTestImageRenderer` capture.
public struct OribarSurfaceModifier: ViewModifier {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let tokens: ThemeTokens
    public let cornerRadius: CGFloat

    public init(tokens: ThemeTokens, cornerRadius: CGFloat? = nil) {
        self.tokens = tokens
        self.cornerRadius = cornerRadius ?? tokens.outerCornerRadius
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Group {
            if isOffscreenSnapshot {
                content
                    .background(offscreenSnapshotBackdrop(shape: shape))
                    .overlay(
                        shape.strokeBorder(
                            tokens.style == .glass
                                ? Color.white.opacity(tokens.isDark ? 0.22 : 0.65)
                                : tokens.divider.swiftUIColor.opacity(0.6),
                            lineWidth: tokens.style == .glass ? 1.0 : 0.75
                        )
                    )
                    .clipShape(shape)
            } else if tokens.style == .glass {
                if #available(macOS 26.0, *) {
                    content
                        .background(tintedLayer(shape: shape, opacityMultiplier: 0.35))
                        .glassEffect(.regular, in: shape)
                } else {
                    content
                        .background(classicBackdrop(shape: shape))
                        .clipShape(shape)
                }
            } else {
                content
                    .background(classicBackdrop(shape: shape))
                    .clipShape(shape)
            }
        }
        .environment(\.colorScheme, tokens.isDark ? .dark : .light)
    }

    @ViewBuilder
    private func offscreenSnapshotBackdrop(shape: RoundedRectangle) -> some View {
        ZStack {
            if !tokens.gradientStops.isEmpty {
                LinearGradient(
                    colors: tokens.gradientStops.map(\.swiftUIColor),
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                shape
                    .fill(tokens.isDark ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial))
                    .environment(\.colorScheme, tokens.isDark ? .dark : .light)
                shape
                    .fill(tokens.leftListBackground.swiftUIColor.opacity(
                        tokens.style == .glass ? 0.45 : (tokens.resolvedThemeID == .light || tokens.resolvedThemeID == .dark ? 0.85 : 0.96)
                    ))
            }
        }
    }

    @ViewBuilder
    private func tintedLayer(shape: RoundedRectangle, opacityMultiplier: Double) -> some View {
        if !tokens.gradientStops.isEmpty {
            shape.fill(
                LinearGradient(
                    colors: tokens.gradientStops.map { $0.swiftUIColor.opacity(opacityMultiplier) },
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        } else {
            shape.fill(tokens.searchBarBackground.swiftUIColor.opacity(opacityMultiplier))
        }
    }

    @ViewBuilder
    private func classicBackdrop(shape: RoundedRectangle) -> some View {
        ZStack {
            if !tokens.gradientStops.isEmpty {
                LinearGradient(
                    colors: tokens.gradientStops.map(\.swiftUIColor),
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                OribarVisualEffectBackdrop(
                    material: tokens.isDark ? .hudWindow : .popover,
                    blendingMode: .behindWindow,
                    isDark: tokens.isDark
                )
                tokens.leftListBackground.swiftUIColor
                    .opacity(tokens.resolvedThemeID == .light || tokens.resolvedThemeID == .dark ? 0.88 : 0.94)
            }
        }
        .clipShape(shape)
    }
}

public extension View {
    func oribarSurface(tokens: ThemeTokens, cornerRadius: CGFloat? = nil) -> some View {
        modifier(OribarSurfaceModifier(tokens: tokens, cornerRadius: cornerRadius))
    }
}
