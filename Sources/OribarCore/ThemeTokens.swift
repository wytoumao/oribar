import AppKit
import Foundation
import SwiftUI

public enum ThemeID: String, Codable, Hashable, Sendable, CaseIterable {
    case light
    case dark
    case system
    case beigeYellow
    case peaGreen
    case skyBlue
    case greenGradient
    case blueGradient
    case purpleGradient

    public var displayName: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        case .beigeYellow: return "Beige Yellow"
        case .peaGreen: return "Pea Green"
        case .skyBlue: return "Sky Blue"
        case .greenGradient: return "Green Gradient"
        case .blueGradient: return "Blue Gradient"
        case .purpleGradient: return "Purple Gradient"
        }
    }

    public var chineseDisplayName: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "跟随系统"
        case .beigeYellow: return "米黄色"
        case .peaGreen: return "豆绿色"
        case .skyBlue: return "天蓝色"
        case .greenGradient: return "绿色渐变"
        case .blueGradient: return "蓝色渐变"
        case .purpleGradient: return "紫色渐变"
        }
    }

    public var isGradient: Bool {
        switch self {
        case .greenGradient, .blueGradient, .purpleGradient: return true
        default: return false
        }
    }
}

public enum ThemeStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case classic
    case glass

    public var displayName: String {
        switch self {
        case .classic: return "Classic"
        case .glass: return "Glass"
        }
    }
}

/// Platform-independent RGBA color value with exact hex parsing.
public struct ColorRGBA: Codable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: String, alpha overrideAlpha: Double? = nil) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 8 {
            self.red = Double((value >> 24) & 0xFF) / 255.0
            self.green = Double((value >> 16) & 0xFF) / 255.0
            self.blue = Double((value >> 8) & 0xFF) / 255.0
            self.alpha = overrideAlpha ?? (Double(value & 0xFF) / 255.0)
        } else {
            self.red = Double((value >> 16) & 0xFF) / 255.0
            self.green = Double((value >> 8) & 0xFF) / 255.0
            self.blue = Double(value & 0xFF) / 255.0
            self.alpha = overrideAlpha ?? 1.0
        }
    }

    public var hexString: String {
        let r = Int((red * 255.0).rounded())
        let g = Int((green * 255.0).rounded())
        let b = Int((blue * 255.0).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Pixel geometry constants for Oribar's UI design tokens.
public enum LauncherGeometry {
    public static let mainSize = CGSize(width: 800, height: 600)
    public static let minimalSize = CGSize(width: 800, height: 61)
    public static let searchBarHeight: CGFloat = 61
    public static let leftListWidth: CGFloat = 480
    public static let dividerThickness: CGFloat = 1
    public static let rightPreviewWidth: CGFloat = 319
    public static let dockCollapsedHeight: CGFloat = 72
    public static let dockExpandedHeight: CGFloat = 136
    public static let rowHeight: CGFloat = 52
    public static let rowHorizontalInset: CGFloat = 10
    public static let sectionHeaderHeight: CGFloat = 24
    public static let previewHeaderHeight: CGFloat = 56
    public static let metadataRowHeight: CGFloat = 42
    public static let keycapBadgeSize: CGFloat = 16
    public static let keycapCornerRadius: CGFloat = 4
}

public enum ClipboardGeometry {
    public static let searchPillSize = CGSize(width: 400, height: 40)
    public static let groupPillSize = CGSize(width: 400, height: 34)
    public static let stackGap: CGFloat = 8
    public static let listPanelSize = CGSize(width: 400, height: 542)
    public static let previewPopoverSize = CGSize(width: 332, height: 265)
    public static let fixedRowHeight: CGFloat = 48
    public static let cardStripSize = CGSize(width: 830, height: 207)
    public static let cardSize = CGSize(width: 156, height: 150)
    public static let cardSpacing: CGFloat = 10
    /// Height of the stack that sits above the list panel (search pill + gap + group bar + gap).
    public static let listStackTopReserve: CGFloat = searchPillSize.height + stackGap + groupPillSize.height + 6

    /// Keeps a user-chosen (remembered) panel origin fully reachable: the panel body plus `topReserve`
    /// (auxiliary panels stacked above it) must stay inside the visible frame of the screen that holds
    /// most of it. Falls back to the first screen; returns `origin` untouched when no screen is known.
    public static func clampedOrigin(
        _ origin: CGPoint,
        size: CGSize,
        topReserve: CGFloat = 0,
        in visibleFrames: [CGRect]
    ) -> CGPoint {
        guard let first = visibleFrames.first else { return origin }
        let stack = CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height + topReserve)
        let target = visibleFrames.max { lhs, rhs in
            let l = lhs.intersection(stack)
            let r = rhs.intersection(stack)
            return (l.isNull ? 0 : l.width * l.height) < (r.isNull ? 0 : r.width * r.height)
        } ?? first
        let maxX = max(target.minX, target.maxX - size.width)
        let maxY = max(target.minY, target.maxY - size.height - topReserve)
        return CGPoint(
            x: min(max(origin.x, target.minX), maxX),
            y: min(max(origin.y, target.minY), maxY)
        )
    }
}

public enum TranslateGeometry {
    public static let width: CGFloat = 560
    public static let initialHeight: CGFloat = 340
    public static let maxHeightRatio: CGFloat = 0.8
    public static let menuBarTopOffset: CGFloat = 34
}

public enum SecondaryPanelGeometry {
    public static let notesSize = CGSize(width: 480, height: 360)
    public static let vaultSize = CGSize(width: 680, height: 480)
    public static let aiChatSize = CGSize(width: 680, height: 520)
    public static let ocrSize = CGSize(width: 520, height: 360)
    public static let settingsSize = CGSize(width: 760, height: 560)
    public static let onboardingSize = CGSize(width: 686, height: 490)
}

/// Resolved palette & radius tokens consumed by all `OribarUI` views.
public struct ThemeTokens: Codable, Hashable, Sendable {
    public let resolvedThemeID: ThemeID
    public let style: ThemeStyle
    public let isDark: Bool

    public let searchBarBackground: ColorRGBA
    public let leftListBackground: ColorRGBA
    public let rightPreviewBackground: ColorRGBA
    public let dockBackground: ColorRGBA
    public let cardBackground: ColorRGBA

    public let gradientStops: [ColorRGBA]

    public let activeSelectionBackground: ColorRGBA
    public let activeSelectionText: ColorRGBA
    public let activeSelectionSubtitle: ColorRGBA
    public let accent: ColorRGBA

    public let primaryText: ColorRGBA
    public let secondaryText: ColorRGBA
    public let divider: ColorRGBA

    public let keycapBackground: ColorRGBA
    public let keycapText: ColorRGBA

    public let outerCornerRadius: CGFloat
    public let rowCornerRadius: CGFloat
    public let cardCornerRadius: CGFloat
    public let controlCornerRadius: CGFloat

    public static func resolve(themeID: ThemeID, style: ThemeStyle, systemIsDark: Bool) -> ThemeTokens {
        let effective: ThemeID = (themeID == .system) ? (systemIsDark ? .dark : .light) : themeID
        let outerRadius: CGFloat = (style == .glass) ? 18 : 12
        let rowRadius: CGFloat = (style == .glass) ? 10 : 8
        let cardRadius: CGFloat = (style == .glass) ? 14 : 10
        let controlRadius: CGFloat = (style == .glass) ? 8 : 6

        switch effective {
        case .light, .system:
            return ThemeTokens(
                resolvedThemeID: .light,
                style: style,
                isDark: false,
                searchBarBackground: ColorRGBA(hex: "#ECECEC", alpha: style == .glass ? 0.55 : 0.92),
                leftListBackground: ColorRGBA(hex: "#EAE9E4", alpha: style == .glass ? 0.50 : 0.90),
                rightPreviewBackground: ColorRGBA(hex: "#ECECEC", alpha: style == .glass ? 0.52 : 0.92),
                dockBackground: ColorRGBA(hex: "#E6E8E7", alpha: style == .glass ? 0.60 : 0.95),
                cardBackground: ColorRGBA(hex: "#FFFFFF", alpha: style == .glass ? 0.72 : 0.96),
                gradientStops: [],
                activeSelectionBackground: ColorRGBA(hex: "#0284C7"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#FFFFFF", alpha: 0.85),
                accent: ColorRGBA(hex: "#0284C7"),
                primaryText: ColorRGBA(hex: "#1D1D1F"),
                secondaryText: ColorRGBA(hex: "#6E6E73"),
                divider: ColorRGBA(hex: "#D8D9D8"),
                keycapBackground: ColorRGBA(hex: "#1C1C1E"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .dark:
            return ThemeTokens(
                resolvedThemeID: .dark,
                style: style,
                isDark: true,
                searchBarBackground: ColorRGBA(hex: "#313131", alpha: style == .glass ? 0.55 : 0.92),
                leftListBackground: ColorRGBA(hex: "#383731", alpha: style == .glass ? 0.50 : 0.90),
                rightPreviewBackground: ColorRGBA(hex: "#3A3A3A", alpha: style == .glass ? 0.52 : 0.92),
                dockBackground: ColorRGBA(hex: "#3A3A3A", alpha: style == .glass ? 0.62 : 0.95),
                cardBackground: ColorRGBA(hex: "#2C2C2E", alpha: style == .glass ? 0.72 : 0.96),
                gradientStops: [],
                activeSelectionBackground: ColorRGBA(hex: "#0EA5E9"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#FFFFFF", alpha: 0.85),
                accent: ColorRGBA(hex: "#0EA5E9"),
                primaryText: ColorRGBA(hex: "#F5F5F7"),
                secondaryText: ColorRGBA(hex: "#A1A1A6"),
                divider: ColorRGBA(hex: "#4A4A4D"),
                keycapBackground: ColorRGBA(hex: "#111111"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .beigeYellow:
            return ThemeTokens(
                resolvedThemeID: .beigeYellow,
                style: style,
                isDark: false,
                searchBarBackground: ColorRGBA(hex: "#FAEDBE"),
                leftListBackground: ColorRGBA(hex: "#FAEDBE"),
                rightPreviewBackground: ColorRGBA(hex: "#FAEDBE"),
                dockBackground: ColorRGBA(hex: "#F7E8B0"),
                cardBackground: ColorRGBA(hex: "#FFF8DC"),
                gradientStops: [],
                activeSelectionBackground: ColorRGBA(hex: "#ECCA7C"),
                activeSelectionText: ColorRGBA(hex: "#2B2518"),
                activeSelectionSubtitle: ColorRGBA(hex: "#5A4D33"),
                accent: ColorRGBA(hex: "#C79732"),
                primaryText: ColorRGBA(hex: "#2B2518"),
                secondaryText: ColorRGBA(hex: "#7A6C4F"),
                divider: ColorRGBA(hex: "#E5D69E"),
                keycapBackground: ColorRGBA(hex: "#1C1C1E"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .peaGreen:
            return ThemeTokens(
                resolvedThemeID: .peaGreen,
                style: style,
                isDark: false,
                searchBarBackground: ColorRGBA(hex: "#C5E3C8"),
                leftListBackground: ColorRGBA(hex: "#C5E3C8"),
                rightPreviewBackground: ColorRGBA(hex: "#C5E3C8"),
                dockBackground: ColorRGBA(hex: "#B8DBBB"),
                cardBackground: ColorRGBA(hex: "#DCF0DE"),
                gradientStops: [],
                activeSelectionBackground: ColorRGBA(hex: "#6CAA6C"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#FFFFFF", alpha: 0.88),
                accent: ColorRGBA(hex: "#4D8E4D"),
                primaryText: ColorRGBA(hex: "#1A2E1C"),
                secondaryText: ColorRGBA(hex: "#4E6E52"),
                divider: ColorRGBA(hex: "#A9CFAF"),
                keycapBackground: ColorRGBA(hex: "#1C1C1E"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .skyBlue:
            return ThemeTokens(
                resolvedThemeID: .skyBlue,
                style: style,
                isDark: false,
                searchBarBackground: ColorRGBA(hex: "#C9E1F6"),
                leftListBackground: ColorRGBA(hex: "#C9E1F6"),
                rightPreviewBackground: ColorRGBA(hex: "#C9E1F6"),
                dockBackground: ColorRGBA(hex: "#BCD8F2"),
                cardBackground: ColorRGBA(hex: "#E3F0FC"),
                gradientStops: [],
                activeSelectionBackground: ColorRGBA(hex: "#6DA3E1"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#FFFFFF", alpha: 0.90),
                accent: ColorRGBA(hex: "#3982D6"),
                primaryText: ColorRGBA(hex: "#18293A"),
                secondaryText: ColorRGBA(hex: "#526E8A"),
                divider: ColorRGBA(hex: "#B0CDE8"),
                keycapBackground: ColorRGBA(hex: "#1C1C1E"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .greenGradient:
            return ThemeTokens(
                resolvedThemeID: .greenGradient,
                style: style,
                isDark: true,
                searchBarBackground: ColorRGBA(hex: "#2DA4A1"),
                leftListBackground: ColorRGBA(hex: "#338894"),
                rightPreviewBackground: ColorRGBA(hex: "#37778D"),
                dockBackground: ColorRGBA(hex: "#3B4E79"),
                cardBackground: ColorRGBA(hex: "#29697C", alpha: 0.90),
                gradientStops: [ColorRGBA(hex: "#2DA4A1"), ColorRGBA(hex: "#37778D"), ColorRGBA(hex: "#3B4E79")],
                activeSelectionBackground: ColorRGBA(hex: "#268182"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#E0F5F6"),
                accent: ColorRGBA(hex: "#5CE1DF"),
                primaryText: ColorRGBA(hex: "#FFFFFF"),
                secondaryText: ColorRGBA(hex: "#D3ECEF"),
                divider: ColorRGBA(hex: "#4E92A4"),
                keycapBackground: ColorRGBA(hex: "#111111"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .blueGradient:
            return ThemeTokens(
                resolvedThemeID: .blueGradient,
                style: style,
                isDark: true,
                searchBarBackground: ColorRGBA(hex: "#2D7AC8"),
                leftListBackground: ColorRGBA(hex: "#295FA8"),
                rightPreviewBackground: ColorRGBA(hex: "#275096"),
                dockBackground: ColorRGBA(hex: "#223A78"),
                cardBackground: ColorRGBA(hex: "#234987", alpha: 0.90),
                gradientStops: [ColorRGBA(hex: "#2D7AC8"), ColorRGBA(hex: "#275096"), ColorRGBA(hex: "#223A78")],
                activeSelectionBackground: ColorRGBA(hex: "#3B8BE6"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#D6EAFF"),
                accent: ColorRGBA(hex: "#6CB8FF"),
                primaryText: ColorRGBA(hex: "#FFFFFF"),
                secondaryText: ColorRGBA(hex: "#CFE2FA"),
                divider: ColorRGBA(hex: "#3E74BA"),
                keycapBackground: ColorRGBA(hex: "#111111"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        case .purpleGradient:
            return ThemeTokens(
                resolvedThemeID: .purpleGradient,
                style: style,
                isDark: true,
                searchBarBackground: ColorRGBA(hex: "#5D4DB8"),
                leftListBackground: ColorRGBA(hex: "#4E3E9E"),
                rightPreviewBackground: ColorRGBA(hex: "#44348B"),
                dockBackground: ColorRGBA(hex: "#352870"),
                cardBackground: ColorRGBA(hex: "#423285", alpha: 0.90),
                gradientStops: [ColorRGBA(hex: "#5D4DB8"), ColorRGBA(hex: "#44348B"), ColorRGBA(hex: "#352870")],
                activeSelectionBackground: ColorRGBA(hex: "#7B66E0"),
                activeSelectionText: ColorRGBA(hex: "#FFFFFF"),
                activeSelectionSubtitle: ColorRGBA(hex: "#E6DFFF"),
                accent: ColorRGBA(hex: "#B59EFF"),
                primaryText: ColorRGBA(hex: "#FFFFFF"),
                secondaryText: ColorRGBA(hex: "#DDD6FA"),
                divider: ColorRGBA(hex: "#6856B8"),
                keycapBackground: ColorRGBA(hex: "#111111"),
                keycapText: ColorRGBA(hex: "#FFFFFF"),
                outerCornerRadius: outerRadius,
                rowCornerRadius: rowRadius,
                cardCornerRadius: cardRadius,
                controlCornerRadius: controlRadius
            )
        }
    }
}
