import CoreGraphics
import Foundation

/// All 33 built-in Oribar Window Management presets.
public enum WindowLayoutPreset: String, Codable, Hashable, Sendable, CaseIterable {
    case leftHalf = "left-half"
    case rightHalf = "right-half"
    case topHalf = "top-half"
    case bottomHalf = "bottom-half"
    case topLeft = "top-left"
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case bottomRight = "bottom-right"
    case firstThird = "first-third"
    case centerThird = "center-third"
    case lastThird = "last-third"
    case firstTwoThirds = "first-two-thirds"
    case lastTwoThirds = "last-two-thirds"
    case firstThreeQuarters = "first-three-quarters"
    case lastThreeQuarters = "last-three-quarters"
    case topThreeQuarters = "top-three-quarters"
    case bottomThreeQuarters = "bottom-three-quarters"
    case firstFourFifths = "first-four-fifths"
    case lastFourFifths = "last-four-fifths"
    case topFourFifths = "top-four-fifths"
    case bottomFourFifths = "bottom-four-fifths"
    case maximize = "maximize"
    case almostMaximize = "almost-maximize"
    case center = "center"
    case topCenter = "top-center"
    case leftCenter = "left-center"
    case bottomCenter = "bottom-center"
    case rightCenter = "right-center"
    case larger = "larger"
    case smaller = "smaller"
    case restore = "restore"
    case previousDisplay = "previous-display"
    case nextDisplay = "next-display"

    public var displayName: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .firstThird: return "First Third"
        case .centerThird: return "Center Third"
        case .lastThird: return "Last Third"
        case .firstTwoThirds: return "First Two Thirds"
        case .lastTwoThirds: return "Last Two Thirds"
        case .firstThreeQuarters: return "First Three Quarters"
        case .lastThreeQuarters: return "Last Three Quarters"
        case .topThreeQuarters: return "Top Three Quarters"
        case .bottomThreeQuarters: return "Bottom Three Quarters"
        case .firstFourFifths: return "First Four Fifths"
        case .lastFourFifths: return "Last Four Fifths"
        case .topFourFifths: return "Top Four Fifths"
        case .bottomFourFifths: return "Bottom Four Fifths"
        case .maximize: return "Maximize"
        case .almostMaximize: return "Almost Maximize"
        case .center: return "Center"
        case .topCenter: return "Top Center"
        case .leftCenter: return "Left Center"
        case .bottomCenter: return "Bottom Center"
        case .rightCenter: return "Right Center"
        case .larger: return "Larger"
        case .smaller: return "Smaller"
        case .restore: return "Restore"
        case .previousDisplay: return "Previous Display"
        case .nextDisplay: return "Next Display"
        }
    }

    /// Computes target window frame in screen coordinates (`visibleFrame` uses top-left origin here for pure geometry consistency).
    public func targetFrame(
        current: CGRect,
        visibleFrame: CGRect,
        gaps: WindowGapConfiguration = .zero,
        previousFrame: CGRect? = nil
    ) -> CGRect {
        let insetArea = CGRect(
            x: visibleFrame.minX + gaps.screenGapHorizontal,
            y: visibleFrame.minY + gaps.screenGapVertical,
            width: max(120, visibleFrame.width - gaps.screenGapHorizontal * 2),
            height: max(120, visibleFrame.height - gaps.screenGapVertical * 2)
        )
        let hg = gaps.windowGapHorizontal / 2.0
        let vg = gaps.windowGapVertical / 2.0

        func slice(xFrac: CGFloat, yFrac: CGFloat, wFrac: CGFloat, hFrac: CGFloat) -> CGRect {
            let x = insetArea.minX + insetArea.width * xFrac + (xFrac > 0 ? hg : 0)
            let y = insetArea.minY + insetArea.height * yFrac + (yFrac > 0 ? vg : 0)
            let rightEdge = insetArea.minX + insetArea.width * (xFrac + wFrac) - (xFrac + wFrac < 1 ? hg : 0)
            let bottomEdge = insetArea.minY + insetArea.height * (yFrac + hFrac) - (yFrac + hFrac < 1 ? vg : 0)
            return CGRect(x: x, y: y, width: max(80, rightEdge - x), height: max(80, bottomEdge - y))
        }

        switch self {
        case .leftHalf: return slice(xFrac: 0, yFrac: 0, wFrac: 0.5, hFrac: 1)
        case .rightHalf: return slice(xFrac: 0.5, yFrac: 0, wFrac: 0.5, hFrac: 1)
        case .topHalf: return slice(xFrac: 0, yFrac: 0, wFrac: 1, hFrac: 0.5)
        case .bottomHalf: return slice(xFrac: 0, yFrac: 0.5, wFrac: 1, hFrac: 0.5)
        case .topLeft: return slice(xFrac: 0, yFrac: 0, wFrac: 0.5, hFrac: 0.5)
        case .topRight: return slice(xFrac: 0.5, yFrac: 0, wFrac: 0.5, hFrac: 0.5)
        case .bottomLeft: return slice(xFrac: 0, yFrac: 0.5, wFrac: 0.5, hFrac: 0.5)
        case .bottomRight: return slice(xFrac: 0.5, yFrac: 0.5, wFrac: 0.5, hFrac: 0.5)
        case .firstThird: return slice(xFrac: 0, yFrac: 0, wFrac: 1.0 / 3.0, hFrac: 1)
        case .centerThird: return slice(xFrac: 1.0 / 3.0, yFrac: 0, wFrac: 1.0 / 3.0, hFrac: 1)
        case .lastThird: return slice(xFrac: 2.0 / 3.0, yFrac: 0, wFrac: 1.0 / 3.0, hFrac: 1)
        case .firstTwoThirds: return slice(xFrac: 0, yFrac: 0, wFrac: 2.0 / 3.0, hFrac: 1)
        case .lastTwoThirds: return slice(xFrac: 1.0 / 3.0, yFrac: 0, wFrac: 2.0 / 3.0, hFrac: 1)
        case .firstThreeQuarters: return slice(xFrac: 0, yFrac: 0, wFrac: 0.75, hFrac: 1)
        case .lastThreeQuarters: return slice(xFrac: 0.25, yFrac: 0, wFrac: 0.75, hFrac: 1)
        case .topThreeQuarters: return slice(xFrac: 0, yFrac: 0, wFrac: 1, hFrac: 0.75)
        case .bottomThreeQuarters: return slice(xFrac: 0, yFrac: 0.25, wFrac: 1, hFrac: 0.75)
        case .firstFourFifths: return slice(xFrac: 0, yFrac: 0, wFrac: 0.8, hFrac: 1)
        case .lastFourFifths: return slice(xFrac: 0.2, yFrac: 0, wFrac: 0.8, hFrac: 1)
        case .topFourFifths: return slice(xFrac: 0, yFrac: 0, wFrac: 1, hFrac: 0.8)
        case .bottomFourFifths: return slice(xFrac: 0, yFrac: 0.2, wFrac: 1, hFrac: 0.8)
        case .maximize: return insetArea
        case .almostMaximize:
            return insetArea.insetBy(dx: insetArea.width * 0.05, dy: insetArea.height * 0.05)
        case .center:
            return CGRect(
                x: insetArea.midX - current.width / 2,
                y: insetArea.midY - current.height / 2,
                width: min(current.width, insetArea.width),
                height: min(current.height, insetArea.height)
            )
        case .topCenter:
            return CGRect(
                x: insetArea.midX - current.width / 2,
                y: insetArea.minY,
                width: min(current.width, insetArea.width),
                height: min(current.height, insetArea.height)
            )
        case .leftCenter:
            return CGRect(
                x: insetArea.minX,
                y: insetArea.midY - current.height / 2,
                width: min(current.width, insetArea.width),
                height: min(current.height, insetArea.height)
            )
        case .bottomCenter:
            return CGRect(
                x: insetArea.midX - current.width / 2,
                y: insetArea.maxY - min(current.height, insetArea.height),
                width: min(current.width, insetArea.width),
                height: min(current.height, insetArea.height)
            )
        case .rightCenter:
            return CGRect(
                x: insetArea.maxX - min(current.width, insetArea.width),
                y: insetArea.midY - current.height / 2,
                width: min(current.width, insetArea.width),
                height: min(current.height, insetArea.height)
            )
        case .larger:
            let stepW = insetArea.width * 0.05
            let stepH = insetArea.height * 0.05
            let grown = current.insetBy(dx: -stepW, dy: -stepH)
            return grown.intersection(insetArea)
        case .smaller:
            let stepW = insetArea.width * 0.05
            let stepH = insetArea.height * 0.05
            let shrunkWidth = max(240, current.width - stepW * 2)
            let shrunkHeight = max(180, current.height - stepH * 2)
            return CGRect(
                x: current.midX - shrunkWidth / 2,
                y: current.midY - shrunkHeight / 2,
                width: shrunkWidth,
                height: shrunkHeight
            )
        case .restore:
            return previousFrame ?? current
        case .previousDisplay, .nextDisplay:
            let w = min(current.width, insetArea.width)
            let h = min(current.height, insetArea.height)
            return CGRect(
                x: insetArea.midX - w / 2,
                y: insetArea.midY - h / 2,
                width: w,
                height: h
            )
        }
    }
}

public enum WindowCyclingMode: String, Codable, Hashable, Sendable {
    case disabled
    case halvesAndThirds
}

public struct WindowGapConfiguration: Codable, Hashable, Sendable {
    public var windowGapHorizontal: Double
    public var windowGapVertical: Double
    public var screenGapHorizontal: Double
    public var screenGapVertical: Double
    public var cycling: WindowCyclingMode

    public static let zero = WindowGapConfiguration()

    public init(
        windowGapHorizontal: Double = 0,
        windowGapVertical: Double = 0,
        screenGapHorizontal: Double = 0,
        screenGapVertical: Double = 0,
        cycling: WindowCyclingMode = .disabled
    ) {
        self.windowGapHorizontal = windowGapHorizontal
        self.windowGapVertical = windowGapVertical
        self.screenGapHorizontal = screenGapHorizontal
        self.screenGapVertical = screenGapVertical
        self.cycling = cycling
    }
}

public enum WindowLayoutUnit: String, Codable, Hashable, Sendable {
    case percentage
    case fixedPoints
}

public enum WindowScreenReference: String, Codable, Hashable, Sendable {
    case visibleArea
    case entireScreen
}

public enum WindowLayoutOperationType: String, Codable, Hashable, Sendable, CaseIterable {
    case moveHorizontally
    case moveVertically
    case alignLeft
    case alignRight
    case alignTop
    case alignBottom
    case centerHorizontally
    case centerVertically
    case resizeWidth
    case resizeHeight
}

public struct WindowLayoutOperation: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var type: WindowLayoutOperationType
    public var unit: WindowLayoutUnit
    public var value: Double
    public var offset: Double

    public init(
        id: String = UUID().uuidString,
        type: WindowLayoutOperationType,
        unit: WindowLayoutUnit = .percentage,
        value: Double = 50,
        offset: Double = 0
    ) {
        self.id = id
        self.type = type
        self.unit = unit
        self.value = value
        self.offset = offset
    }
}

/// Custom user-authored multi-step window layout.
public struct CustomWindowLayout: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var alias: String?
    public var screenReference: WindowScreenReference
    public var operations: [WindowLayoutOperation]

    public init(
        id: String = UUID().uuidString,
        name: String,
        alias: String? = nil,
        screenReference: WindowScreenReference = .visibleArea,
        operations: [WindowLayoutOperation]
    ) {
        self.id = id
        self.name = name
        self.alias = alias
        self.screenReference = screenReference
        self.operations = operations
    }

    public func resolvedFrame(
        current: CGRect,
        visibleArea: CGRect,
        entireScreen: CGRect
    ) -> CGRect? {
        guard !operations.isEmpty else { return nil }
        let ref = (screenReference == .visibleArea) ? visibleArea : entireScreen
        var frame = current

        for op in operations {
            guard op.value.isFinite, op.value >= 0, op.offset.isFinite else { return nil }
            if op.unit == .percentage && op.value > 100 { return nil }

            let spanX = (op.unit == .percentage) ? ref.width * (op.value / 100.0) : op.value
            let spanY = (op.unit == .percentage) ? ref.height * (op.value / 100.0) : op.value

            switch op.type {
            case .resizeWidth:
                guard spanX > 0 else { return nil }
                frame.size.width = spanX - op.offset
            case .resizeHeight:
                guard spanY > 0 else { return nil }
                frame.size.height = spanY - op.offset
            case .moveHorizontally:
                frame.origin.x = ref.minX + spanX + op.offset
            case .moveVertically:
                frame.origin.y = ref.minY + spanY + op.offset
            case .alignLeft:
                frame.origin.x = ref.minX + op.offset
            case .alignRight:
                frame.origin.x = ref.maxX - frame.width - op.offset
            case .alignTop:
                frame.origin.y = ref.minY + op.offset
            case .alignBottom:
                frame.origin.y = ref.maxY - frame.height - op.offset
            case .centerHorizontally:
                frame.origin.x = ref.midX - frame.width / 2.0 + op.offset
            case .centerVertically:
                frame.origin.y = ref.midY - frame.height / 2.0 + op.offset
            }
        }

        guard frame.width > 0, frame.height > 0 else { return nil }
        return frame
    }
}
