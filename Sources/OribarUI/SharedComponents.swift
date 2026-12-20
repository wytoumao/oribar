import AppKit
import Foundation
import OribarCore
import SwiftUI

/// Explicit alias to `SwiftUI.State` so `@UIState` resolves to the native `@propertyWrapper`
/// without invoking `SwiftUIMacros.StateMacro` (absent in Command Line Tools-only environments).
public typealias UIState<Value> = SwiftUI.State<Value>

// MARK: - Offscreen-Snapshot-Safe Pure SwiftUI Controls

/// Renders a standard `ScrollView` interactively, and an un-scrolled clipped container during
/// offscreen 2x Retina `ImageRenderer` snapshots (where `ScrollView` / `LazyVStack` render blank).
public struct OribarScrollArea<Content: View>: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let axes: Axis.Set
    public let showsIndicators: Bool
    public let expandToFill: Bool
    private let content: () -> Content

    public init(
        _ axes: Axis.Set = .vertical,
        showsIndicators: Bool = true,
        expandToFill: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.expandToFill = expandToFill
        self.content = content
    }

    public var body: some View {
        if isOffscreenSnapshot {
            TopLeadingScrollSnapshotLayout(axes: axes, expandToFill: expandToFill) {
                content()
            }
            .clipped()
        } else {
            ScrollView(axes, showsIndicators: showsIndicators) {
                content()
            }
        }
    }
}

/// Snapshot layout container for `OribarScrollArea` so overflowing offscreen content always
/// anchors at `topLeading` and never pushes adjacent toolbars/dividers out of bounds.
private struct TopLeadingScrollSnapshotLayout: Layout {
    let axes: Axis.Set
    let expandToFill: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let childProposal = ProposedViewSize(
            width: axes.contains(.horizontal) ? nil : proposal.width,
            height: axes.contains(.vertical) ? nil : proposal.height
        )
        let natural = subview.sizeThatFits(childProposal)

        let width: CGFloat
        if let pw = proposal.width, pw.isFinite {
            width = expandToFill ? pw : min(pw, natural.width)
        } else {
            width = natural.width
        }

        let height: CGFloat
        if let ph = proposal.height, ph.isFinite {
            height = expandToFill ? ph : min(ph, natural.height)
        } else {
            height = natural.height
        }

        return CGSize(width: max(0, width), height: max(0, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let childProposal = ProposedViewSize(
            width: axes.contains(.horizontal) ? nil : bounds.width,
            height: axes.contains(.vertical) ? nil : bounds.height
        )
        subview.place(at: bounds.origin, anchor: .topLeading, proposal: childProposal)
    }
}

/// Switches between `LazyVStack` interactively and eager `VStack` during offscreen snapshot rendering.
public struct OribarLazyVStack<Content: View>: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let alignment: HorizontalAlignment
    public let spacing: CGFloat?
    private let content: () -> Content

    public init(
        alignment: HorizontalAlignment = .center,
        spacing: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if isOffscreenSnapshot {
            VStack(alignment: alignment, spacing: spacing) {
                content()
            }
        } else {
            LazyVStack(alignment: alignment, spacing: spacing) {
                content()
            }
        }
    }
}

/// Offscreen-safe single-line text field (`TextField` live; crisp `Text` + caret in snapshots).
public struct OribarTextField: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let placeholder: String
    @Binding public var text: String
    public var font: Font
    public var foregroundColor: Color
    public var placeholderColor: Color
    public var caretColor: Color
    public var isRoundedBorder: Bool
    public var showCaretInSnapshot: Bool

    public init(
        _ placeholder: String,
        text: Binding<String>,
        font: Font = .system(size: 13.5),
        foregroundColor: Color = .primary,
        placeholderColor: Color = .secondary.opacity(0.65),
        caretColor: Color = Color(hex: "#0284C7"),
        isRoundedBorder: Bool = false,
        showCaretInSnapshot: Bool = true
    ) {
        self.placeholder = placeholder
        self._text = text
        self.font = font
        self.foregroundColor = foregroundColor
        self.placeholderColor = placeholderColor
        self.caretColor = caretColor
        self.isRoundedBorder = isRoundedBorder
        self.showCaretInSnapshot = showCaretInSnapshot
    }

    public var body: some View {
        Group {
            if isOffscreenSnapshot {
                HStack(spacing: 1.5) {
                    if text.isEmpty {
                        if showCaretInSnapshot {
                            RoundedRectangle(cornerRadius: 0.75)
                                .fill(caretColor)
                                .frame(width: 1.5, height: 16)
                        }
                        Text(placeholder)
                            .font(font)
                            .foregroundColor(placeholderColor)
                            .lineLimit(1)
                    } else {
                        Text(text)
                            .font(font)
                            .foregroundColor(foregroundColor)
                            .lineLimit(1)
                        if showCaretInSnapshot {
                            RoundedRectangle(cornerRadius: 0.75)
                                .fill(caretColor)
                                .frame(width: 1.5, height: 16)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, isRoundedBorder ? 8 : 0)
                .padding(.vertical, isRoundedBorder ? 4 : 0)
                .background(
                    Group {
                        if isRoundedBorder {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.85))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(Color.black.opacity(0.14), lineWidth: 0.75)
                                )
                        }
                    }
                )
            } else {
                TextField(placeholder, text: $text)
                    .font(font)
                    .foregroundColor(foregroundColor)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, isRoundedBorder ? 8 : 0)
                    .padding(.vertical, isRoundedBorder ? 4 : 0)
                    .background(
                        Group {
                            if isRoundedBorder {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                                    )
                            }
                        }
                    )
            }
        }
    }
}

/// Offscreen-safe masked secret field (`SecureField` live so AX exposes no plaintext; bullets in snapshots).
public struct OribarSecureField: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let placeholder: String
    @Binding public var text: String
    public var font: Font
    public var foregroundColor: Color
    public var placeholderColor: Color

    public init(
        _ placeholder: String,
        text: Binding<String>,
        font: Font = .system(size: 13.5),
        foregroundColor: Color = .primary,
        placeholderColor: Color = .secondary.opacity(0.65)
    ) {
        self.placeholder = placeholder
        self._text = text
        self.font = font
        self.foregroundColor = foregroundColor
        self.placeholderColor = placeholderColor
    }

    public var body: some View {
        Group {
            if isOffscreenSnapshot {
                HStack(spacing: 0) {
                    Text(text.isEmpty ? placeholder : String(repeating: "•", count: min(text.count, 24)))
                        .font(font)
                        .foregroundColor(text.isEmpty ? placeholderColor : foregroundColor)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            } else {
                SecureField(placeholder, text: $text)
                    .font(font)
                    .foregroundColor(foregroundColor)
                    .textFieldStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                )
        )
    }
}

/// Offscreen-safe multiline text editor (`TextEditor` or Enter-submitting `NSTextView` live; pure SwiftUI `Text` in snapshots).
public struct OribarTextEditor: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @Binding public var text: String
    public var placeholder: String
    public var font: Font
    public var foregroundColor: Color
    public var nsFontSize: CGFloat
    public var onSubmit: (() -> Void)?

    public init(
        text: Binding<String>,
        placeholder: String = "",
        font: Font = .system(size: 13),
        foregroundColor: Color = .primary,
        nsFontSize: CGFloat = 13,
        onSubmit: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.font = font
        self.foregroundColor = foregroundColor
        self.nsFontSize = nsFontSize
        self.onSubmit = onSubmit
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty && !placeholder.isEmpty {
                Text(placeholder)
                    .font(font)
                    .foregroundColor(foregroundColor.opacity(0.42))
                    .padding(.top, isOffscreenSnapshot ? 0 : 1)
                    .padding(.leading, isOffscreenSnapshot ? 0 : 5)
                    .allowsHitTesting(false)
            }
            if isOffscreenSnapshot {
                Text(text)
                    .font(font)
                    .foregroundColor(foregroundColor)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let onSubmit {
                SubmitInterceptingTextEditor(
                    text: $text,
                    fontSize: nsFontSize,
                    foregroundColor: foregroundColor,
                    onSubmit: onSubmit
                )
            } else {
                TextEditor(text: $text)
                    .font(font)
                    .foregroundColor(foregroundColor)
                    .scrollContentBackground(.hidden)
            }
        }
    }
}

private final class SubmitInterceptingNSTextView: NSTextView {
    var onSubmitHandler: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76) && !hasMarkedText() {
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if mods.isEmpty {
                onSubmitHandler?()
                return
            }
            if mods.contains(.command) || mods.contains(.shift) {
                super.insertNewline(nil)
                return
            }
        }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(NSResponder.insertNewline(_:)),
           !hasMarkedText(),
           let event = NSApp.currentEvent {
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if mods.isEmpty {
                onSubmitHandler?()
                return
            }
        }
        super.doCommand(by: selector)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            if window.firstResponder == nil || window.firstResponder === window {
                window.makeFirstResponder(self)
            }
        }
    }
}

private struct SubmitInterceptingTextEditor: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let foregroundColor: Color
    let onSubmit: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SubmitInterceptingTextEditor

        init(parent: SubmitInterceptingTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let tv = SubmitInterceptingNSTextView()
        tv.delegate = context.coordinator
        tv.onSubmitHandler = onSubmit
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.drawsBackground = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 2, height: 2)
        tv.font = NSFont.systemFont(ofSize: fontSize)
        let nsColor = NSColor(foregroundColor)
        tv.textColor = nsColor
        tv.insertionPointColor = nsColor
        tv.string = text

        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? SubmitInterceptingNSTextView else { return }
        tv.onSubmitHandler = onSubmit
        if tv.string != text {
            tv.string = text
        }
        tv.font = NSFont.systemFont(ofSize: fontSize)
        let nsColor = NSColor(foregroundColor)
        tv.textColor = nsColor
        tv.insertionPointColor = nsColor
    }
}

/// Pure SwiftUI pill button (replaces `.buttonStyle(.bordered)` / `.borderedProminent)` which fail in `ImageRenderer`).
public struct OribarPillButton: View {
    public let title: String
    public var systemImage: String?
    public var isProminent: Bool
    public var isDestructive: Bool
    public var tint: Color
    public var isCompact: Bool
    public let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        isProminent: Bool = false,
        isDestructive: Bool = false,
        tint: Color = Color(hex: "#0284C7"),
        isCompact: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isProminent = isProminent
        self.isDestructive = isDestructive
        self.tint = tint
        self.isCompact = isCompact
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: isCompact ? 11 : 12, weight: .semibold))
                }
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundColor(foregroundColor)
            .padding(.horizontal, title.isEmpty ? 7 : (isCompact ? 9 : 12))
            .padding(.vertical, isCompact ? 4 : 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isProminent ? 0 : 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var foregroundColor: Color {
        if isProminent { return .white }
        if isDestructive { return Color(hex: "#FF3B30") }
        return .primary
    }

    private var backgroundColor: Color {
        if isProminent { return isDestructive ? Color(hex: "#FF3B30") : tint }
        return Color.primary.opacity(0.06)
    }

    private var borderColor: Color {
        isDestructive ? Color(hex: "#FF3B30").opacity(0.35) : Color.primary.opacity(0.14)
    }
}

/// Pure SwiftUI macOS switch toggle (works identically live and in offscreen `ImageRenderer`).
public struct OribarSwitchToggle: View {
    @Binding public var isOn: Bool
    public var tint: Color
    public var isMini: Bool

    public init(isOn: Binding<Bool>, tint: Color = Color(hex: "#0284C7"), isMini: Bool = false) {
        self._isOn = isOn
        self.tint = tint
        self.isMini = isMini
    }

    public var body: some View {
        let w: CGFloat = isMini ? 28 : 36
        let h: CGFloat = isMini ? 16 : 20
        let knob: CGFloat = h - 4
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? tint : Color.gray.opacity(0.32))
                    .frame(width: w, height: h)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: Color.black.opacity(0.18), radius: 1, x: 0, y: 1)
                    .padding(2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Pure SwiftUI dropdown selector pill (`Menu` live, pure SwiftUI pill in snapshots).
public struct OribarDropdownPill: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let selectedTitle: String
    public let options: [String]
    public let tokens: ThemeTokens
    public var onSelect: (String) -> Void

    public init(
        selectedTitle: String,
        options: [String],
        tokens: ThemeTokens,
        onSelect: @escaping (String) -> Void
    ) {
        self.selectedTitle = selectedTitle
        self.options = options
        self.tokens = tokens
        self.onSelect = onSelect
    }

    public var body: some View {
        let pillLabel = HStack(spacing: 6) {
            Text(selectedTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(tokens.primaryText.swiftUIColor)
                .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .contentShape(Rectangle())

        Group {
            if isOffscreenSnapshot {
                pillLabel
            } else {
                Menu {
                    ForEach(options, id: \.self) { opt in
                        Button(opt) { onSelect(opt) }
                    }
                } label: {
                    pillLabel
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(tokens.cardBackground.swiftUIColor.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75)
        )
    }
}

/// Pure SwiftUI segmented control (works identically live and in snapshots).
public struct OribarSegmentedControl<Selection: Hashable>: View {
    @Binding public var selection: Selection
    public let items: [(value: Selection, label: String, symbol: String?)]
    public let tokens: ThemeTokens

    public init(
        selection: Binding<Selection>,
        items: [(value: Selection, label: String, symbol: String?)],
        tokens: ThemeTokens
    ) {
        self._selection = selection
        self.items = items
        self.tokens = tokens
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let isSelected = (item.value == selection)
                Button {
                    selection = item.value
                } label: {
                    HStack(spacing: 4) {
                        if let sym = item.symbol {
                            Image(systemName: sym)
                                .font(.system(size: 11, weight: .medium))
                        }
                        if !item.label.isEmpty {
                            Text(item.label)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                    }
                    .foregroundColor(isSelected ? tokens.primaryText.swiftUIColor : tokens.secondaryText.swiftUIColor)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSelected ? tokens.cardBackground.swiftUIColor : Color.clear)
                            .shadow(color: isSelected ? Color.black.opacity(0.10) : .clear, radius: 1, y: 0.5)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tokens.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
    }
}

/// Pure SwiftUI slider (works identically live and in snapshots).
public struct OribarSlider: View {
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public var accentColor: Color

    public init(value: Binding<Double>, in range: ClosedRange<Double>, accentColor: Color = Color(hex: "#0284C7")) {
        self._value = value
        self.range = range
        self.accentColor = accentColor
    }

    public var body: some View {
        GeometryReader { geo in
            let span = max(0.0001, range.upperBound - range.lowerBound)
            let fraction = CGFloat(max(0, min(1, (value - range.lowerBound) / span)))
            let trackW = max(1, geo.size.width)
            let knobSize: CGFloat = 14

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 4)
                Capsule()
                    .fill(accentColor)
                    .frame(width: max(4, trackW * fraction), height: 4)
                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: Color.black.opacity(0.22), radius: 2, y: 1)
                    .offset(x: max(0, min(trackW - knobSize, trackW * fraction - knobSize / 2)))
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let f = max(0, min(1, val.location.x / trackW))
                        value = range.lowerBound + Double(f) * span
                    }
            )
        }
        .frame(height: 18)
    }
}

// MARK: - Keycap Badges

/// Solid dark rounded-square keycap (`16 × 16 pt`, `4 pt` radius) for `⌘` / `⌥` overlay badges.
public struct KeycapBadgeView: View {
    public let text: String
    public let tokens: ThemeTokens
    public var size: CGFloat

    public init(_ text: String, tokens: ThemeTokens, size: CGFloat = LauncherGeometry.keycapBadgeSize) {
        self.text = text
        self.tokens = tokens
        self.size = size
    }

    public var body: some View {
        Text(text)
            .font(.system(size: max(9, size * 0.62), weight: .bold, design: .monospaced))
            .foregroundColor(tokens.keycapText.swiftUIColor)
            .frame(minWidth: size, minHeight: size)
            .padding(.horizontal, text.count > 1 ? 3 : 0)
            .background(
                RoundedRectangle(cornerRadius: LauncherGeometry.keycapCornerRadius, style: .continuous)
                    .fill(tokens.keycapBackground.swiftUIColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: LauncherGeometry.keycapCornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 1.5, x: 0, y: 1)
    }
}

/// Outlined keycap badge (`[1]..[9]`, `[⌘]`, `[C]`) used in Sequential Pasteboard & Web Search Suggestions.
public struct KeycapOutlineBadge: View {
    public let text: String
    public let tokens: ThemeTokens
    public var size: CGFloat

    public init(_ text: String, tokens: ThemeTokens, size: CGFloat = 18) {
        self.text = text
        self.tokens = tokens
        self.size = size
    }

    public var body: some View {
        Text(text)
            .font(.system(size: max(9.5, size * 0.58), weight: .semibold, design: .monospaced))
            .foregroundColor(tokens.secondaryText.swiftUIColor)
            .frame(minWidth: size, minHeight: size)
            .padding(.horizontal, text.count > 1 ? 4 : 0)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tokens.cardBackground.swiftUIColor.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(tokens.divider.swiftUIColor, lineWidth: 1)
            )
    }
}

// MARK: - Oribar（折羽）Brand Vector Artwork, Cutouts & Menu Bar Template

private struct OribarBirdPalette {
    let gradientColors: [Color]
    let innerRimColors: [Color]
    let topBloomOpacity: Double
    let trailEndColor: Color
    let farWingColors: [Color]
    let bellyFacetColors: [Color]
    let midBodyColors: [Color]
    let heroWingColors: [Color]
    let headUpperColor: Color
    let headLowerColor: Color
    let creaseColor: Color
    let shadowColor: Color

    static func palette(for variant: Int) -> OribarBirdPalette {
        switch variant {
        case 1:
            // Variant 1: Oribar Obsidian（暗夜折羽）
            return OribarBirdPalette(
                gradientColors: [Color(hex: "#243248"), Color(hex: "#0F172A"), Color(hex: "#070B14")],
                innerRimColors: [Color(hex: "#22D3EE", opacity: 0.45), .white.opacity(0.08), Color(hex: "#06B6D4", opacity: 0.24)],
                topBloomOpacity: 0.16,
                trailEndColor: Color(hex: "#22D3EE", opacity: 0.85),
                farWingColors: [Color(hex: "#38BDF8"), Color(hex: "#0284C7")],
                bellyFacetColors: [Color(hex: "#CBD5E1"), Color(hex: "#94A3B8")],
                midBodyColors: [Color(hex: "#ECFEFF"), Color(hex: "#A5F3FC")],
                heroWingColors: [.white, Color(hex: "#ECFEFF")],
                headUpperColor: .white,
                headLowerColor: Color(hex: "#A5F3FC"),
                creaseColor: Color(hex: "#0284C7", opacity: 0.28),
                shadowColor: Color(hex: "#020617", opacity: 0.50)
            )
        case 2:
            // Variant 2: Oribar Glacier（冰川折羽）
            return OribarBirdPalette(
                gradientColors: [Color(hex: "#F0FDFA"), Color(hex: "#E0F2FE"), Color(hex: "#BAE6FD")],
                innerRimColors: [.white.opacity(0.92), Color(hex: "#0284C7", opacity: 0.16), .white.opacity(0.65)],
                topBloomOpacity: 0.45,
                trailEndColor: Color(hex: "#10B981", opacity: 0.72),
                farWingColors: [Color(hex: "#1E3A8A"), Color(hex: "#0369A1")],
                bellyFacetColors: [Color(hex: "#06B6D4"), Color(hex: "#0284C7")],
                midBodyColors: [Color(hex: "#0EA5E9"), Color(hex: "#0284C7")],
                heroWingColors: [Color(hex: "#38BDF8"), Color(hex: "#0284C7")],
                headUpperColor: Color(hex: "#0EA5E9"),
                headLowerColor: Color(hex: "#0369A1"),
                creaseColor: .white.opacity(0.38),
                shadowColor: Color(hex: "#0369A1", opacity: 0.22)
            )
        default:
            // Variant 0: Oribar Teal（经典折羽）
            return OribarBirdPalette(
                gradientColors: [
                    Color(hex: "#34D399"),
                    Color(hex: "#06B6D4"),
                    Color(hex: "#0284C7"),
                    Color(hex: "#1E3A8A")
                ],
                innerRimColors: [.white.opacity(0.62), .white.opacity(0.12), .white.opacity(0.28)],
                topBloomOpacity: 0.30,
                trailEndColor: Color(hex: "#99F6E4", opacity: 0.78),
                farWingColors: [Color(hex: "#BAE6FD"), Color(hex: "#7DD3FC")],
                bellyFacetColors: [Color(hex: "#E2E8F0"), Color(hex: "#CBD5E1")],
                midBodyColors: [.white, Color(hex: "#E0F2FE")],
                heroWingColors: [.white, Color(hex: "#F0F9FF")],
                headUpperColor: .white,
                headLowerColor: Color(hex: "#E0F2FE"),
                creaseColor: Color(hex: "#0284C7", opacity: 0.22),
                shadowColor: Color(hex: "#091C54", opacity: 0.36)
            )
        }
    }
}

private struct OribarOrigamiBirdCanvas: View {
    let palette: OribarBirdPalette

    var body: some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height

            // Luminous diagonal flight trail
            var trail = Path()
            trail.move(to: CGPoint(x: w * 0.16, y: h * 0.76))
            trail.addQuadCurve(
                to: CGPoint(x: w * 0.56, y: h * 0.57),
                control: CGPoint(x: w * 0.34, y: h * 0.74)
            )
            ctx.stroke(
                trail,
                with: .linearGradient(
                    Gradient(colors: [palette.trailEndColor.opacity(0.0), palette.trailEndColor]),
                    startPoint: CGPoint(x: w * 0.16, y: h * 0.76),
                    endPoint: CGPoint(x: w * 0.56, y: h * 0.57)
                ),
                style: StrokeStyle(lineWidth: max(1.0, w * 0.014), lineCap: .round)
            )

            // Geometric origami swift facets centered neatly inside frame
            let tailTip = CGPoint(x: w * 0.19, y: h * 0.63)
            let chest = CGPoint(x: w * 0.44, y: h * 0.62)
            let belly = CGPoint(x: w * 0.64, y: h * 0.55)
            let beakTip = CGPoint(x: w * 0.84, y: h * 0.40)
            let crown = CGPoint(x: w * 0.71, y: h * 0.35)
            let neckFold = CGPoint(x: w * 0.58, y: h * 0.43)
            let topWingTip = CGPoint(x: w * 0.38, y: h * 0.17)
            let backWingTip = CGPoint(x: w * 0.24, y: h * 0.31)
            let spineMid = CGPoint(x: w * 0.47, y: h * 0.47)

            ctx.drawLayer { shadowLayer in
                shadowLayer.addFilter(.shadow(
                    color: palette.shadowColor,
                    radius: max(1.2, w * 0.028),
                    x: 0,
                    y: max(0.8, h * 0.018)
                ))

                var farWing = Path()
                farWing.move(to: neckFold)
                farWing.addLine(to: backWingTip)
                farWing.addLine(to: spineMid)
                farWing.closeSubpath()
                shadowLayer.fill(
                    farWing,
                    with: .linearGradient(
                        Gradient(colors: palette.farWingColors),
                        startPoint: backWingTip,
                        endPoint: spineMid
                    )
                )

                var bellyFacet = Path()
                bellyFacet.move(to: tailTip)
                bellyFacet.addLine(to: chest)
                bellyFacet.addLine(to: spineMid)
                bellyFacet.closeSubpath()
                shadowLayer.fill(
                    bellyFacet,
                    with: .linearGradient(
                        Gradient(colors: palette.bellyFacetColors),
                        startPoint: spineMid,
                        endPoint: tailTip
                    )
                )

                var midBody = Path()
                midBody.move(to: chest)
                midBody.addLine(to: belly)
                midBody.addLine(to: neckFold)
                midBody.addLine(to: spineMid)
                midBody.closeSubpath()
                shadowLayer.fill(
                    midBody,
                    with: .linearGradient(
                        Gradient(colors: palette.midBodyColors),
                        startPoint: neckFold,
                        endPoint: chest
                    )
                )

                var heroWing = Path()
                heroWing.move(to: topWingTip)
                heroWing.addLine(to: neckFold)
                heroWing.addLine(to: spineMid)
                heroWing.closeSubpath()
                shadowLayer.fill(
                    heroWing,
                    with: .linearGradient(
                        Gradient(colors: palette.heroWingColors),
                        startPoint: topWingTip,
                        endPoint: spineMid
                    )
                )

                var headUpper = Path()
                headUpper.move(to: neckFold)
                headUpper.addLine(to: crown)
                headUpper.addLine(to: beakTip)
                headUpper.closeSubpath()
                shadowLayer.fill(headUpper, with: .color(palette.headUpperColor))

                var headLower = Path()
                headLower.move(to: neckFold)
                headLower.addLine(to: beakTip)
                headLower.addLine(to: belly)
                headLower.closeSubpath()
                shadowLayer.fill(headLower, with: .color(palette.headLowerColor))
            }

            var crease = Path()
            crease.move(to: topWingTip); crease.addLine(to: spineMid)
            crease.move(to: spineMid); crease.addLine(to: neckFold)
            crease.move(to: neckFold); crease.addLine(to: beakTip)
            ctx.stroke(crease, with: .color(palette.creaseColor), lineWidth: max(0.5, w * 0.004))
        }
    }
}

/// Crisp vector rendering of the Oribar（折羽）faceted origami swift mascot inside a continuous squircle.
public struct OribarBrandIcon: View {
    public var size: CGFloat
    public var variant: Int
    public var showShadow: Bool

    public init(size: CGFloat = 32, variant: Int = 0, showShadow: Bool = true) {
        self.size = size
        self.variant = variant
        self.showShadow = showShadow
    }

    public var body: some View {
        let palette = OribarBirdPalette.palette(for: variant)
        let cornerRadius = size * 0.225

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: palette.gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [.white.opacity(palette.topBloomOpacity), .clear],
                        center: UnitPoint(x: 0.30, y: 0.14),
                        startRadius: max(1, size * 0.02),
                        endRadius: size * 0.68
                    )
                )

            OribarOrigamiBirdCanvas(palette: palette)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: palette.innerRimColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(0.75, size * 0.012)
                )
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(
            color: showShadow ? Color.black.opacity(0.16) : .clear,
            radius: showShadow ? size * 0.08 : 0,
            x: 0,
            y: showShadow ? size * 0.04 : 0
        )
    }
}

/// Standalone transparent origami swift cutout used for background-removal split previews.
public struct OribarOrigamiBirdCutout: View {
    public var size: CGFloat
    public var variant: Int

    public init(size: CGFloat = 180, variant: Int = 0) {
        self.size = size
        self.variant = variant
    }

    public var body: some View {
        OribarOrigamiBirdCanvas(palette: OribarBirdPalette.palette(for: variant))
            .frame(width: size, height: size)
    }
}

/// Oribar prism backdrop featuring the emerald-cyan-cobalt gradient and translucent folded-paper planes.
public struct OribarStudioBackdrop: View {
    public var variant: Int
    public var showOrigamiFacets: Bool

    public init(variant: Int = 0, showOrigamiFacets: Bool = true) {
        self.variant = variant
        self.showOrigamiFacets = showOrigamiFacets
    }

    public var body: some View {
        let palette = OribarBirdPalette.palette(for: variant)
        ZStack {
            LinearGradient(
                colors: palette.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if showOrigamiFacets {
                Canvas { ctx, size in
                    let w = size.width
                    let h = size.height

                    var upperWingFacet = Path()
                    upperWingFacet.move(to: CGPoint(x: 0, y: 0))
                    upperWingFacet.addLine(to: CGPoint(x: w * 0.62, y: 0))
                    upperWingFacet.addLine(to: CGPoint(x: w * 0.24, y: h * 0.56))
                    upperWingFacet.closeSubpath()
                    ctx.fill(upperWingFacet, with: .color(.white.opacity(0.08)))

                    var lowerFoldFacet = Path()
                    lowerFoldFacet.move(to: CGPoint(x: w, y: h * 0.14))
                    lowerFoldFacet.addLine(to: CGPoint(x: w, y: h))
                    lowerFoldFacet.addLine(to: CGPoint(x: w * 0.42, y: h))
                    lowerFoldFacet.closeSubpath()
                    ctx.fill(lowerFoldFacet, with: .color(Color(hex: "#06B6D4", opacity: 0.14)))

                    var horizonCrease = Path()
                    horizonCrease.move(to: CGPoint(x: w * 0.12, y: h))
                    horizonCrease.addLine(to: CGPoint(x: w * 0.55, y: h * 0.34))
                    horizonCrease.addLine(to: CGPoint(x: w, y: h * 0.62))
                    horizonCrease.closeSubpath()
                    ctx.fill(horizonCrease, with: .color(.white.opacity(0.05)))
                }
            }
        }
    }
}

/// Renders a crisp 18x18pt monochrome macOS menu bar template icon of the Oribar origami bird.
public enum OribarMenuBarTemplateIcon {
    @MainActor
    public static func makeImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            let w = rect.width
            let h = rect.height

            let bird = NSBezierPath()
            bird.move(to: NSPoint(x: w * 0.12, y: h * 0.68))
            bird.line(to: NSPoint(x: w * 0.36, y: h * 0.48))
            bird.line(to: NSPoint(x: w * 0.17, y: h * 0.26))
            bird.line(to: NSPoint(x: w * 0.48, y: h * 0.39))
            bird.line(to: NSPoint(x: w * 0.36, y: h * 0.11))
            bird.line(to: NSPoint(x: w * 0.61, y: h * 0.38))
            bird.line(to: NSPoint(x: w * 0.76, y: h * 0.29))
            bird.line(to: NSPoint(x: w * 0.92, y: h * 0.37))
            bird.line(to: NSPoint(x: w * 0.67, y: h * 0.58))
            bird.line(to: NSPoint(x: w * 0.41, y: h * 0.67))
            bird.close()

            NSColor.black.setFill()
            bird.fill()

            // Crisp translucent origami crease cut along spine
            let crease = NSBezierPath()
            crease.move(to: NSPoint(x: w * 0.47, y: h * 0.46))
            crease.line(to: NSPoint(x: w * 0.60, y: h * 0.40))
            crease.line(to: NSPoint(x: w * 0.86, y: h * 0.37))
            crease.lineWidth = 0.8
            NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
            crease.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Renders a standalone transparent HIG squircle NSImage of the selected Oribar icon variant.
public enum OribarAppIconRenderer {
    @MainActor
    public static func makeNSImage(variant: Int, pixelSize: Int = 512) -> NSImage? {
        let canvasSide = CGFloat(pixelSize)
        let squircleSide = canvasSide * (824.0 / 1024.0)
        let content = OribarBrandIcon(size: squircleSide, variant: variant, showShadow: false)
            .frame(width: canvasSide, height: canvasSide)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1.0
        renderer.colorMode = .nonLinear
        renderer.proposedSize = ProposedViewSize(width: canvasSide, height: canvasSide)
        guard let cg = renderer.cgImage else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: canvasSide / 2.0, height: canvasSide / 2.0))
    }
}

// MARK: - Unified Item Icon Resolver

@MainActor
internal enum IconCache {
    static var cache: [String: NSImage] = [:]
    private static let maxEntries = 512

    static func icon(forFile path: String) -> NSImage? {
        if let hit = cache[path] { return hit }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let raw = NSWorkspace.shared.icon(forFile: path)
        let normalized = normalizeToSRGB8Bit(raw, pixelDimension: 128) ?? raw
        if cache.count >= maxEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[path] = normalized
        return normalized
    }

    /// Clamps wide-gamut / HDR app icons into standard 8-bit sRGB so `ImageRenderer` never promotes
    /// snapshots to 16-bit Rec. 2100 PQ HDR (which washes out subtle light & glass surfaces).
    private static func normalizeToSRGB8Bit(_ image: NSImage, pixelDimension: Int) -> NSImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelDimension,
                height: pixelDimension,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: pixelDimension, height: pixelDimension)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: pixelDimension / 2, height: pixelDimension / 2))
    }
}

/// Renders app/file/extension/tool icons cleanly with optional corner squircle and badge fallback.
public struct ItemIconView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let item: SearchItem
    public var size: CGFloat

    public init(item: SearchItem, size: CGFloat = 30) {
        self.item = item
        self.size = size
    }

    public var body: some View {
        Group {
            let lower = item.title.lowercased()
            if item.id == "app-oribar" || lower == "oribar" {
                let iconVariant = isOffscreenSnapshot ? 0 : SettingsStore.shared.snapshot.appIconVariant
                OribarBrandIcon(size: size, variant: iconVariant)
            } else if let path = item.iconPath ?? item.filePath, let nsImage = IconCache.icon(forFile: path) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            } else {
                symbolBadge(symbol: resolvedSymbol, tint: resolvedTint)
            }
        }
        .frame(width: size, height: size)
    }

    private func symbolBadge(symbol: String, tint: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.95), tint.opacity(0.75)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundColor(.white)
        }
    }

    private var resolvedSymbol: String {
        if let iconName = item.iconName, !iconName.isEmpty {
            return iconName
        }
        switch item.category {
        case .app: return "app.fill"
        case .folder: return "folder.fill"
        case .file: return "doc.fill"
        case .extensionTool: return "puzzlepiece.extension.fill"
        case .systemCommand: return "gearshape.2.fill"
        case .directLink, .webSuggestion: return "link"
        case .bookmark: return "bookmark.fill"
        case .openTab: return "safari.fill"
        case .contact: return "person.crop.circle.fill"
        case .note: return "note.text"
        case .vault: return "lock.shield.fill"
        case .snippet: return "scissors"
        case .clipboard: return "doc.on.clipboard.fill"
        case .calculator: return "equal.square.fill"
        case .currency: return "dollarsign.arrow.circlepath"
        case .devTool: return "wrench.and.screwdriver.fill"
        case .windowLayout: return "macwindow.on.rectangle"
        case .systemSetting: return "gearshape.fill"
        case .appMenu: return "menubar.rectangle"
        case .shortcut: return "square.stack.3d.up.fill"
        }
    }

    private var resolvedTint: Color {
        switch item.category {
        case .app: return Color(hex: "#0284C7")
        case .folder: return Color(hex: "#3DA5F4")
        case .file: return Color(hex: "#6E7681")
        case .extensionTool: return Color(hex: "#7B61FF")
        case .systemCommand: return Color(hex: "#1C1C1E")
        case .directLink, .webSuggestion: return Color(hex: "#FF7A00")
        case .bookmark: return Color(hex: "#2D8CFF")
        case .openTab: return Color(hex: "#0A84FF")
        case .contact: return Color(hex: "#30B0C7")
        case .note: return Color(hex: "#F5B800")
        case .vault: return Color(hex: "#0D9488")
        case .snippet: return Color(hex: "#FF5E57")
        case .clipboard: return Color(hex: "#34C759")
        case .calculator: return Color(hex: "#FF9F0A")
        case .currency: return Color(hex: "#30D158")
        case .devTool: return Color(hex: "#5E5CE6")
        case .windowLayout: return Color(hex: "#007AFF")
        case .systemSetting: return Color(hex: "#636366")
        case .appMenu: return Color(hex: "#AF52DE")
        case .shortcut: return Color(hex: "#FF2D55")
        }
    }
}

// MARK: - Highlighted Pinyin / Substring Text

/// Renders a string with `[MatchRange]` highlights for Pinyin, initial, and substring matches.
public struct HighlightedMatchText: View {
    public let text: String
    public let matchRanges: [MatchRange]
    public let baseColor: Color
    public let highlightColor: Color
    public let font: Font

    public init(
        text: String,
        matchRanges: [MatchRange],
        baseColor: Color,
        highlightColor: Color,
        font: Font
    ) {
        self.text = text
        self.matchRanges = matchRanges
        self.baseColor = baseColor
        self.highlightColor = highlightColor
        self.font = font
    }

    public var body: some View {
        Text(attributed)
            .font(font)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var attributed: AttributedString {
        var str = AttributedString(text)
        str.foregroundColor = baseColor
        for mr in matchRanges {
            guard let swiftRange = mr.stringRange(in: text),
                  let lower = AttributedString.Index(swiftRange.lowerBound, within: str),
                  let upper = AttributedString.Index(swiftRange.upperBound, within: str) else {
                continue
            }
            str[lower..<upper].foregroundColor = highlightColor
            str[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
        }
        return str
    }
}

// MARK: - Syntax Highlighting & Markdown Renderer

public struct SyntaxHighlightedCodeView: View {
    public let code: String
    public let language: String?
    public let tokens: ThemeTokens
    public var showCopyButton: Bool
    public let uiLanguage: String

    @UIState private var copied = false

    public init(
        code: String,
        language: String? = nil,
        tokens: ThemeTokens,
        showCopyButton: Bool = true,
        uiLanguage: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.code = code
        self.language = language
        self.tokens = tokens
        self.showCopyButton = showCopyButton
        self.uiLanguage = uiLanguage
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showCopyButton {
                HStack {
                    if let language, !language.isEmpty {
                        Text(language.uppercased())
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            Text(copied
                                 ? OribarL10n.pick(en: "Copied", zh: "已拷贝", language: uiLanguage)
                                 : OribarL10n.pick(en: "Copy", zh: "拷贝", language: uiLanguage))
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(copied ? .green : tokens.secondaryText.swiftUIColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(tokens.cardBackground.swiftUIColor.opacity(0.8))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            OribarScrollArea(.vertical, showsIndicators: true, expandToFill: false) {
                Text(Self.highlight(code: code, isDark: tokens.isDark))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .strokeBorder(tokens.divider.swiftUIColor.opacity(0.55), lineWidth: 0.75)
            )
        }
    }

    public static func highlight(code: String, isDark: Bool) -> AttributedString {
        var attributed = AttributedString(code)
        let baseColor = isDark ? Color(hex: "#E5E7EB") : Color(hex: "#1F2937")
        attributed.foregroundColor = baseColor

        let keywordColor = isDark ? Color(hex: "#FF7AB2") : Color(hex: "#9B2393")
        let stringColor = isDark ? Color(hex: "#FC6A5D") : Color(hex: "#C41A16")
        let commentColor = isDark ? Color(hex: "#7F8C98") : Color(hex: "#5D6C79")
        let numberColor = isDark ? Color(hex: "#D0BF69") : Color(hex: "#1C00CF")
        let keyColor = isDark ? Color(hex: "#6BDFFF") : Color(hex: "#0F68A0")

        let patterns: [(String, Color)] = [
            (#"\b(import|struct|class|enum|protocol|func|let|var|public|private|internal|return|if|else|switch|case|for|in|while|guard|async|await|throws|try|true|false|nil|def|const|function|export|from)\b"#, keywordColor),
            (#"\"[^\"\\]*(?:\\.[^\"\\]*)*\"(?=\s*:)"#, keyColor),
            (#"\"[^\"\\]*(?:\\.[^\"\\]*)*\"|'[^'\\]*(?:\\.[^'\\]*)*'"#, stringColor),
            (#"\b\d+(?:\.\d+)?\b"#, numberColor),
            (#"//.*$|#.*$"#, commentColor)
        ]

        for (pattern, color) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { continue }
            let nsRange = NSRange(code.startIndex..<code.endIndex, in: code)
            for match in regex.matches(in: code, range: nsRange) {
                guard let swiftRange = Range(match.range, in: code),
                      let lower = AttributedString.Index(swiftRange.lowerBound, within: attributed),
                      let upper = AttributedString.Index(swiftRange.upperBound, within: attributed) else {
                    continue
                }
                attributed[lower..<upper].foregroundColor = color
            }
        }
        return attributed
    }
}

/// Renders Markdown headings, bold/italic/inline code, fenced code blocks, bulleted lists, and blockquotes.
public struct OribarMarkdownView: View {
    public let markdown: String
    public let tokens: ThemeTokens
    public var baseFontSize: CGFloat
    public let uiLanguage: String

    public init(
        markdown: String,
        tokens: ThemeTokens,
        baseFontSize: CGFloat = 13,
        uiLanguage: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.markdown = markdown
        self.tokens = tokens
        self.baseFontSize = baseFontSize
        self.uiLanguage = uiLanguage
    }

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case codeBlock(id: Int, language: String?, code: String)
        case listItem(id: Int, bullet: String, indent: Int, text: String)
        case quote(id: Int, text: String)
        case divider(id: Int)
        case paragraph(id: Int, text: String)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .codeBlock(let id, _, _),
                 .listItem(let id, _, _, _),
                 .quote(let id, _),
                 .divider(let id),
                 .paragraph(let id, _):
                return id
            }
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(parseBlocks(markdown)) { block in
                switch block {
                case .heading(_, let level, let text):
                    Text(inlineAttributed(text))
                        .font(.system(size: level == 1 ? baseFontSize + 5 : (level == 2 ? baseFontSize + 3 : baseFontSize + 1), weight: .bold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .padding(.top, 4)
                case .codeBlock(_, let lang, let code):
                    SyntaxHighlightedCodeView(code: code, language: lang, tokens: tokens, showCopyButton: true, uiLanguage: uiLanguage)
                case .listItem(_, let bullet, let indent, let text):
                    HStack(alignment: .top, spacing: 6) {
                        Text(bullet)
                            .font(.system(size: baseFontSize, weight: .semibold))
                            .foregroundColor(tokens.accent.swiftUIColor)
                            .frame(minWidth: indent > 0 ? 12 : 16, alignment: .trailing)
                        Text(inlineAttributed(text))
                            .font(.system(size: baseFontSize))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(indent) * 16)
                case .quote(_, let text):
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(tokens.accent.swiftUIColor.opacity(0.75))
                            .frame(width: 3)
                        Text(inlineAttributed(text))
                            .font(.system(size: baseFontSize - 0.5))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                case .divider:
                    Rectangle()
                        .fill(tokens.divider.swiftUIColor)
                        .frame(height: 1)
                        .padding(.vertical, 4)
                case .paragraph(_, let text):
                    Text(inlineAttributed(text))
                        .font(.system(size: baseFontSize))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inlineAttributed(_ text: String) -> AttributedString {
        if let parsed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return parsed
        }
        return AttributedString(text)
    }

    private func parseBlocks(_ raw: String) -> [Block] {
        let lines = raw.components(separatedBy: .newlines)
        var blocks: [Block] = []
        var idx = 0
        var nextID = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.codeBlock(id: nextID, language: lang.isEmpty ? nil : lang, code: codeLines.joined(separator: "\n")))
                nextID += 1
                idx += 1
                continue
            }

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            if trimmed == "---" || trimmed == "***" {
                blocks.append(.divider(id: nextID))
                nextID += 1
                idx += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(id: nextID, level: 3, text: String(trimmed.dropFirst(4))))
                nextID += 1
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading(id: nextID, level: 2, text: String(trimmed.dropFirst(3))))
                nextID += 1
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading(id: nextID, level: 1, text: String(trimmed.dropFirst(2))))
                nextID += 1
            } else if trimmed.hasPrefix("> ") {
                blocks.append(.quote(id: nextID, text: String(trimmed.dropFirst(2))))
                nextID += 1
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                let leadingSpaces = line.prefix(while: { $0 == " " }).count
                let indent = leadingSpaces >= 2 ? 1 : 0
                let bullet = indent > 0 ? "◦" : "•"
                blocks.append(.listItem(id: nextID, bullet: bullet, indent: indent, text: String(trimmed.dropFirst(2))))
                nextID += 1
            } else if let dotRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                let num = String(trimmed[dotRange]).trimmingCharacters(in: .whitespaces)
                let body = String(trimmed[dotRange.upperBound...])
                blocks.append(.listItem(id: nextID, bullet: num, indent: 0, text: body))
                nextID += 1
            } else {
                // Attach subsequent non-empty continuation lines to the last list item so translations/subnotes stay indented.
                if case .listItem(let lastID, let bullet, let indent, let prevText)? = blocks.last {
                    blocks[blocks.count - 1] = .listItem(
                        id: lastID,
                        bullet: bullet,
                        indent: indent,
                        text: prevText + "\n" + trimmed
                    )
                } else {
                    blocks.append(.paragraph(id: nextID, text: trimmed))
                    nextID += 1
                }
            }

            idx += 1
        }
        return blocks
    }
}

// MARK: - Search Bar Controls (Mode Pill, Usage Medal, Filter & Pin Buttons)

public struct SearchModeSegmentedPill: View {
    @Binding public var mode: SearchMode
    public let tokens: ThemeTokens
    public let language: String

    public init(mode: Binding<SearchMode>, tokens: ThemeTokens, language: String = SettingsStore.shared.snapshot.preferredLanguage) {
        self._mode = mode
        self.tokens = tokens
        self.language = language
    }

    public var body: some View {
        let isDocs = (mode == .docsFirst)
        HStack(spacing: 2) {
            pillTab(
                title: OribarL10n.pick(en: "Apps", zh: "应用", language: language),
                isActive: !isDocs
            ) {
                mode = (mode == .hybrid) ? .appsFirst : .hybrid
            }
            pillTab(
                title: OribarL10n.pick(en: "Files", zh: "文件", language: language),
                isActive: isDocs
            ) {
                mode = .docsFirst
            }
        }
        .padding(2)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                .fill(tokens.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                        .strokeBorder(tokens.isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06), lineWidth: 0.5)
                )
        )
    }

    private func pillTab(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                .foregroundColor(isActive ? tokens.primaryText.swiftUIColor : tokens.secondaryText.swiftUIColor)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: max(4, tokens.controlCornerRadius - 1), style: .continuous)
                        .fill(isActive ? tokens.cardBackground.swiftUIColor : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: max(4, tokens.controlCornerRadius - 1), style: .continuous)
                                .strokeBorder(
                                    isActive ? (tokens.isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.10)) : Color.clear,
                                    lineWidth: 0.75
                                )
                        )
                        .shadow(color: isActive ? Color.black.opacity(0.14) : .clear, radius: 1.5, x: 0, y: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: max(4, tokens.controlCornerRadius - 1), style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Provides a realistic frosted refraction gradient behind `.glass` surfaces during offscreen snapshots
/// where live macOS `.regularMaterial`/NSVisualEffectView cannot sample a desktop wallpaper.
public struct OribarGlassSnapshotCanvas: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    public let tokens: ThemeTokens

    public init(tokens: ThemeTokens) {
        self.tokens = tokens
    }

    public var body: some View {
        if isOffscreenSnapshot && tokens.style == .glass {
            ZStack {
                LinearGradient(
                    colors: tokens.isDark
                        ? [Color(hex: "#162030"), Color(hex: "#101A28"), Color(hex: "#132234")]
                        : [Color(hex: "#E4F1F8"), Color(hex: "#D5E8F5"), Color(hex: "#E6F4F1")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [
                        (tokens.isDark ? Color(hex: "#06B6D4") : Color(hex: "#34D399")).opacity(tokens.isDark ? 0.20 : 0.26),
                        Color.clear
                    ],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 520
                )

                RadialGradient(
                    colors: [
                        (tokens.isDark ? Color(hex: "#0EA5E9") : Color(hex: "#0284C7")).opacity(tokens.isDark ? 0.16 : 0.18),
                        Color.clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 10,
                    endRadius: 420
                )
            }
        }
    }
}

/// Usage milestone Oribar origami crest badge that morphs into an animated circular progress ring when searching.
public struct UsageMedalBadge: View {
    public let milestone: Int
    public let isSearching: Bool
    public let tokens: ThemeTokens
    public var onTap: (() -> Void)?

    @UIState private var spinAngle: Double = 0

    public init(milestone: Int, isSearching: Bool, tokens: ThemeTokens, onTap: (() -> Void)? = nil) {
        self.milestone = milestone
        self.isSearching = isSearching
        self.tokens = tokens
        self.onTap = onTap
    }

    public var body: some View {
        Button(action: { onTap?() }) {
            ZStack {
                if isSearching {
                    Circle()
                        .stroke(tokens.divider.swiftUIColor.opacity(0.5), lineWidth: 2)
                        .frame(width: 18, height: 18)
                    Circle()
                        .trim(from: 0.05, to: 0.72)
                        .stroke(tokens.accent.swiftUIColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 18, height: 18)
                        .rotationEffect(.degrees(spinAngle))
                        .onAppear {
                            withAnimation(.linear(duration: 0.75).repeatForever(autoreverses: false)) {
                                spinAngle = 360
                            }
                        }
                } else {
                    ZStack {
                        Canvas { ctx, s in
                            let w = s.width
                            let h = s.height

                            // Oribar faceted origami crest polygon
                            var crest = Path()
                            crest.move(to: CGPoint(x: w * 0.50, y: h * 0.05))
                            crest.addLine(to: CGPoint(x: w * 0.92, y: h * 0.26))
                            crest.addLine(to: CGPoint(x: w * 0.80, y: h * 0.72))
                            crest.addLine(to: CGPoint(x: w * 0.50, y: h * 0.95))
                            crest.addLine(to: CGPoint(x: w * 0.20, y: h * 0.72))
                            crest.addLine(to: CGPoint(x: w * 0.08, y: h * 0.26))
                            crest.closeSubpath()

                            ctx.fill(
                                crest,
                                with: .linearGradient(
                                    Gradient(colors: [Color(hex: "#10B981"), Color(hex: "#06B6D4"), Color(hex: "#0284C7")]),
                                    startPoint: CGPoint(x: w * 0.15, y: 0),
                                    endPoint: CGPoint(x: w * 0.85, y: h)
                                )
                            )

                            // Upper-left bright origami highlight facet
                            var upperFacet = Path()
                            upperFacet.move(to: CGPoint(x: w * 0.50, y: h * 0.05))
                            upperFacet.addLine(to: CGPoint(x: w * 0.08, y: h * 0.26))
                            upperFacet.addLine(to: CGPoint(x: w * 0.50, y: h * 0.44))
                            upperFacet.closeSubpath()
                            ctx.fill(upperFacet, with: .color(.white.opacity(0.24)))

                            ctx.stroke(crest, with: .color(.white.opacity(0.55)), lineWidth: 0.75)
                        }
                        .frame(width: 21, height: 21)

                        Text("\(max(milestone, 10))")
                            .font(.system(size: milestone >= 100 ? 7 : 8.5, weight: .heavy, design: .rounded))
                            .foregroundColor(.white)
                    }
                }
            }
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help("Usage Milestone: \(milestone)")
    }
}

public struct HeaderCircleIconButton: View {
    public let systemName: String
    public let isActive: Bool
    public let tokens: ThemeTokens
    public var tooltip: String
    public let action: () -> Void

    @UIState private var isHovered = false

    public init(
        systemName: String,
        isActive: Bool = false,
        tokens: ThemeTokens,
        tooltip: String = "",
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.isActive = isActive
        self.tokens = tokens
        self.tooltip = tooltip
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isActive ? tokens.accent.swiftUIColor : tokens.secondaryText.swiftUIColor)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(
                            isActive
                                ? tokens.accent.swiftUIColor.opacity(0.14)
                                : (isHovered ? tokens.primaryText.swiftUIColor.opacity(0.08) : Color.clear)
                        )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
    }
}

// MARK: - Color Hex Helper

public extension Color {
    init(hex: String, opacity: Double = 1.0) {
        let rgba = ColorRGBA(hex: hex, alpha: opacity)
        self = rgba.swiftUIColor
    }
}

// MARK: - Floating Non-Activating NSPanel

/// NSHostingView subclass that accepts first mouse clicks immediately even when its parent floating panel is not key.
internal final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Transparent region that drags its hosting `OribarFloatingPanel` (and, via the panel's `onUserDrag*`
/// callbacks, any panels stacked with it). Place it as a `.background` behind non-interactive chrome
/// (pill padding, header gaps, grip glyph); controls above it keep receiving their own clicks.
/// Deliberately NOT used behind list rows: whole-window background dragging delayed row clicks (BUG-O08).
struct WindowDragRegion: NSViewRepresentable {
    var tooltip: String?

    func makeNSView(context: Context) -> WindowDragRegionView {
        let view = WindowDragRegionView()
        view.toolTip = tooltip
        return view
    }

    func updateNSView(_ nsView: WindowDragRegionView, context: Context) {
        nsView.toolTip = tooltip
    }
}

final class WindowDragRegionView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var panel: OribarFloatingPanel? { window as? OribarFloatingPanel }

    override func mouseDown(with event: NSEvent) {
        panel?.beginUserDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        panel?.continueUserDrag(toWindowPoint: event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
        panel?.endUserDrag()
    }
}

/// Transparent, hit-testable full-window layer that sits behind a self-drawn `.overlay` popover (inside the same
/// overlay, under the popover content): a mouse-down anywhere outside the popover closes it, like a transient
/// `NSPopover`, instead of leaving it open over the window (BUG-O34). Clicks on the popover itself still reach its
/// buttons. AppKit-backed on purpose: a SwiftUI tap layer reports `mouseDownCanMoveWindow == true`, so in a panel
/// that is movable by its background the click became a window drag and never dismissed anything, and it also
/// needs first-mouse to work in a floating panel that is not key.
struct OverlayPopoverDismissBackdrop: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    let onDismiss: () -> Void

    var body: some View {
        if isOffscreenSnapshot {
            Color.clear // Offscreen renders cannot draw AppKit views; nothing to click there anyway.
        } else {
            OverlayPopoverDismissRegion(onDismiss: onDismiss)
        }
    }
}

private struct OverlayPopoverDismissRegion: NSViewRepresentable {
    let onDismiss: () -> Void

    func makeNSView(context: Context) -> OverlayPopoverDismissRegionView {
        let view = OverlayPopoverDismissRegionView()
        view.onDismiss = onDismiss
        return view
    }

    func updateNSView(_ nsView: OverlayPopoverDismissRegionView, context: Context) {
        nsView.onDismiss = onDismiss
    }
}

final class OverlayPopoverDismissRegionView: NSView {
    var onDismiss: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }

    override func mouseDown(with event: NSEvent) { onDismiss?() }
    override func rightMouseDown(with event: NSEvent) { onDismiss?() }
    override func otherMouseDown(with event: NSEvent) { onDismiss?() }
}

/// Subtle 2×3 dot grip that advertises a `WindowDragRegion` to the user.
/// Drawn with plain shapes: an SF Symbol name that does not exist renders nothing (that shipped invisibly once).
struct WindowDragGrip: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    let color: Color
    let tooltip: String

    private var dots: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) {
                    Circle().fill(color.opacity(0.55)).frame(width: 3, height: 3)
                    Circle().fill(color.opacity(0.55)).frame(width: 3, height: 3)
                }
            }
        }
    }

    var body: some View {
        dots
            .allowsHitTesting(false) // SwiftUI hit-testing would swallow the click before the drag region sees it.
            .frame(width: 14, height: 28)
            .background { if !isOffscreenSnapshot { WindowDragRegion(tooltip: tooltip) } }
    }
}

/// Installs a minimal Edit main menu (`⌘A`, `⌘C`, `⌘V`, `⌘X`, `⌘Z`, `⇧⌘Z`) for `.accessory` apps without binding `⌘Q`.
@MainActor
public enum StandardMainMenuInstaller {
    public static func installEditMenuIfNeeded() {
        let mainMenu = NSApp.mainMenu ?? NSMenu()
        if mainMenu.items.isEmpty {
            let appItem = NSMenuItem()
            let appMenu = NSMenu()
            appMenu.addItem(withTitle: "Oribar", action: nil, keyEquivalent: "")
            appItem.submenu = appMenu
            mainMenu.addItem(appItem)
        }

        let hasSelectAll = mainMenu.items.contains { item in
            item.submenu?.items.contains(where: { $0.keyEquivalent.lowercased() == "a" }) == true
        }
        if !hasSelectAll {
            let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
            let editMenu = NSMenu(title: "Edit")
            editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            redoItem.keyEquivalentModifierMask = [.command, .shift]
            editMenu.addItem(redoItem)
            editMenu.addItem(.separator())
            editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            editItem.submenu = editMenu
            mainMenu.addItem(editItem)
        }
        if NSApp.mainMenu !== mainMenu {
            NSApp.mainMenu = mainMenu
        }
    }
}

/// Borderless non-activating `NSPanel` at `layer = 101` (`NSPopUpMenuWindowLevel`) for Oribar's floating windows.
@MainActor
public class OribarFloatingPanel: NSPanel {
    public var onResignKeyCallback: (() -> Void)?
    public var onMoveEndedCallback: ((CGRect) -> Void)?
    public var onCancelOperation: (() -> Void)?
    /// When true, a `WindowDragRegion` press hands the whole move to the WindowServer (`performDrag(with:)`), which
    /// moves the window together with the pointer. Moving it from the app instead (`setFrameOrigin` per drag event)
    /// lands one display frame behind the cursor (measured ~16.7 ms per step), so the drag looks low-frame-rate
    /// (BUG-O42). Panels that drag other panels along step by step (the clipboard stack) keep the app-driven path.
    /// Like every performDrag window, it starts following once the pointer has travelled about 9 pt and then catches
    /// up in full (measured on macOS 27: an 8 pt drag moves nothing, a 10 pt drag moves 10 pt). The app cannot fill
    /// that gap: while the WindowServer owns the drag it overrides setFrameOrigin. It also passes no key events to the
    /// app until the release, and drops them instead of delivering them late, so Esc is read from the HID key state
    /// meanwhile (`onEscapeDuringWindowServerDrag`).
    public var usesWindowServerDrag = false

    public init(contentRect: CGRect, level: NSWindow.Level = .popUpMenu) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = level // rawValue 101 for .popUpMenu; must follow isFloatingPanel (which resets level to .floating)
        self.becomesKeyOnlyIfNeeded = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = true
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.animationBehavior = .utilityWindow
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public func syncAppearance(isDark: Bool) {
        appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    public override func resignKey() {
        super.resignKey()
        onResignKeyCallback?()
    }

    public override func cancelOperation(_ sender: Any?) {
        if let onCancelOperation {
            onCancelOperation()
        } else {
            super.cancelOperation(sender)
        }
    }

    /// Focuses the first editable text input. `preferTextView` targets the first multiline editor
    /// (e.g. a note body) before falling back to single-line fields (e.g. a search box).
    public func focusFirstEditableTextField(retryAsync: Bool = true, preferTextView: Bool = false) {
        focusFirstEditableTextFieldNow(preferTextView: preferTextView)
        guard retryAsync else { return }
        DispatchQueue.main.async { [weak self] in
            self?.focusFirstEditableTextFieldNow(preferTextView: preferTextView)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.focusFirstEditableTextFieldNow(preferTextView: preferTextView)
        }
    }

    private func focusFirstEditableTextFieldNow(preferTextView: Bool = false) {
        guard isVisible else { return }
        layoutIfNeeded()
        if preferTextView, let tv = Self.firstEditableTextView(in: contentView) {
            if firstResponder !== tv {
                makeFirstResponder(tv)
            }
            return
        }
        if let tf = Self.firstEditableTextField(in: contentView) {
            if firstResponder !== tf && firstResponder !== tf.currentEditor() {
                makeFirstResponder(tf)
            }
        } else if let tv = Self.firstEditableTextView(in: contentView) {
            if firstResponder !== tv {
                makeFirstResponder(tv)
            }
        }
    }

    private static func firstEditableTextField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let tf = view as? NSTextField, tf.isEditable, tf.isEnabled, !tf.isHidden {
            return tf
        }
        for sub in view.subviews {
            if let hit = firstEditableTextField(in: sub) { return hit }
        }
        return nil
    }

    private static func firstEditableTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let tv = view as? NSTextView, tv.isEditable, !tv.isHidden {
            return tv
        }
        for sub in view.subviews {
            if let hit = firstEditableTextView(in: sub) { return hit }
        }
        return nil
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if (firstResponder as? NSTextView)?.hasMarkedText() == true {
            return super.performKeyEquivalent(with: event)
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if let onCancelOperation,
           (event.keyCode == 53 && mods.isEmpty) || (mods == .command && chars == "w") {
            onCancelOperation()
            return true
        }
        if event.type == .keyDown, handleStandardEditingKeyEquivalent(event, mods: mods, chars: chars) {
            return true
        }
        if handleCommandDeleteToLineStart(event, mods: mods) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func handleStandardEditingKeyEquivalent(
        _ event: NSEvent,
        mods: NSEvent.ModifierFlags,
        chars: String
    ) -> Bool {
        if let tv = firstResponder as? NSTextView {
            return dispatchEditingAction(to: tv, mods: mods, chars: chars)
        }
        if let tf = firstResponder as? NSTextField {
            if mods == .command && chars == "a" {
                tf.selectText(nil)
                return true
            }
            if let editor = tf.currentEditor() as? NSTextView {
                return dispatchEditingAction(to: editor, mods: mods, chars: chars)
            }
        }
        return false
    }

    private func dispatchEditingAction(
        to tv: NSTextView,
        mods: NSEvent.ModifierFlags,
        chars: String
    ) -> Bool {
        if mods == .command {
            switch chars {
            case "a":
                tv.selectAll(nil)
                return true
            case "c":
                tv.copy(nil)
                return true
            case "x":
                guard tv.isEditable else { return false }
                tv.cut(nil)
                return true
            case "v":
                guard tv.isEditable else { return false }
                tv.paste(nil)
                return true
            case "z":
                guard tv.isEditable else { return false }
                tv.undoManager?.undo()
                return true
            default:
                return false
            }
        }
        if mods == [.command, .shift] && chars == "z" {
            guard tv.isEditable else { return false }
            tv.undoManager?.redo()
            return true
        }
        return false
    }

    /// `⌘⌫` = delete to beginning of line in the focused text editor (standard macOS text editing),
    /// also inside non-activating panels where the key binding would otherwise never reach the field editor.
    private func handleCommandDeleteToLineStart(_ event: NSEvent, mods: NSEvent.ModifierFlags) -> Bool {
        guard event.type == .keyDown, event.keyCode == 51, mods == .command else { return false }
        let editor: NSTextView? = (firstResponder as? NSTextView)
            ?? ((firstResponder as? NSTextField)?.currentEditor() as? NSTextView)
        guard let editor, editor.isEditable, !editor.hasMarkedText() else { return false }
        editor.deleteToBeginningOfLine(nil)
        return true
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           let onCancelOperation,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            onCancelOperation()
            return
        }
        super.sendEvent(event)
    }

    // MARK: User drag (driven by `WindowDragRegion`)

    /// Fired when the user starts dragging a `WindowDragRegion` hosted in this panel.
    public var onUserDragBegan: (() -> Void)?
    /// Fired after each drag step with the panel's new origin (screen coordinates).
    public var onUserDragMoved: ((CGPoint) -> Void)?
    /// Fired when the user releases a drag started from a `WindowDragRegion`.
    public var onUserDragEnded: (() -> Void)?
    /// Fired when the mouse button is released after `cancelUserDrag()` took a drag away mid-gesture. AppKit may
    /// bring the window it was pressed in back on screen at that moment (seen live: the search pill reappeared).
    public var onCancelledDragReleased: (() -> Void)?
    private var dragCancelledWhileHeld = false
    private var userDragGrabPoint: NSPoint?
    /// Latest drag target not yet applied. Drag steps are coalesced into one move per main-queue turn (and flushed on
    /// release), so every step in a burst is measured against the same frame and the panel never overshoots.
    private var pendingUserDragOrigin: CGPoint?
    private var userDragFlushScheduled = false
    /// A `usesWindowServerDrag` move handed to the WindowServer and not yet released.
    private var windowServerDragInProgress = false
    /// Fired when Esc goes down while the WindowServer owns a `usesWindowServerDrag` move. The WindowServer passes no
    /// key events to the app during such a drag and drops them rather than delivering them after the release
    /// (measured on macOS 27: an Esc pressed mid-drag never reaches `NSApplication.sendEvent`, while the HID key state
    /// shows it), so the drag poll reads Esc from the HID key state instead.
    public var onEscapeDuringWindowServerDrag: (() -> Void)?
    /// HID state the WindowServer-drag poll reads (left mouse button, key by virtual key code); tests replace them.
    var windowServerDragMouseButtonIsDown: () -> Bool = { CGEventSource.buttonState(.combinedSessionState, button: .left) }
    var windowServerDragKeyIsDown: (CGKeyCode) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: $0) }
    private var escapeWasDownDuringWindowServerDrag = false
    private static let escapeKeyCode: CGKeyCode = 53 // kVK_Escape
    /// Shorter than a quick key tap (about 15 ms for a synthetic one, 50 ms and up for a person), so no Esc slips
    /// between two reads.
    private static let windowServerDragPollInterval: TimeInterval = 0.008

    public var isUserDragging: Bool { userDragGrabPoint != nil || windowServerDragInProgress }

    /// Starts a drag for a press on a `WindowDragRegion` (the original mouse-down event).
    public func beginUserDrag(with event: NSEvent) {
        guard usesWindowServerDrag else {
            beginUserDrag(atWindowPoint: event.locationInWindow)
            return
        }
        guard !windowServerDragInProgress else { return }
        windowServerDragInProgress = true
        // An Esc already held when the drag starts is not a new press.
        escapeWasDownDuringWindowServerDrag = windowServerDragKeyIsDown(Self.escapeKeyCode)
        onUserDragBegan?()
        // Returns right away: the WindowServer moves the window with the pointer, in step with the cursor, and the
        // mouse-up may never reach the app, so the release is detected by polling the physical button (and Esc by
        // polling the key, see `onEscapeDuringWindowServerDrag`).
        performDrag(with: event)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.windowServerDragPollInterval) { [weak self] in
            self?.pollForWindowServerDragRelease(attempts: 0)
        }
    }

    private func pollForWindowServerDragRelease(attempts: Int) {
        guard windowServerDragInProgress else { return }
        let escapeIsDown = windowServerDragKeyIsDown(Self.escapeKeyCode)
        let escapePressed = escapeIsDown && !escapeWasDownDuringWindowServerDrag
        escapeWasDownDuringWindowServerDrag = escapeIsDown
        if escapePressed {
            onEscapeDuringWindowServerDrag?()
            // Hiding the panel cancels the drag (`cancelUserDrag`); closing only a popover leaves it running.
            guard windowServerDragInProgress else { return }
        }
        if !windowServerDragMouseButtonIsDown() || attempts > 2500 { // 2500 x 8 ms = 20 s safety cap
            finishWindowServerDrag()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.windowServerDragPollInterval) { [weak self] in
            self?.pollForWindowServerDragRelease(attempts: attempts + 1)
        }
    }

    private func finishWindowServerDrag() {
        guard windowServerDragInProgress else { return }
        // One more main-queue turn so the window-moved events the server posted before the release update `frame`.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.windowServerDragInProgress else { return }
            self.windowServerDragInProgress = false
            self.onUserDragEnded?()
        }
    }

    /// `locationInWindow` is the mouse-down point in this panel's window coordinates (app-driven drag).
    public func beginUserDrag(atWindowPoint point: NSPoint) {
        userDragGrabPoint = point
        pendingUserDragOrigin = nil
        onUserDragBegan?()
    }

    /// Moves the panel by the distance between the grab point and the current mouse position.
    ///
    /// `point` is relative to the frame the panel has while the event is handled. Several drag events can be handled
    /// before the window server applies a move; each is measured against the same, not-yet-moved frame and the panel
    /// takes the latest target once per main-queue turn (`flushPendingUserDrag`), so it follows the pointer exactly
    /// instead of adding the steps of a burst on top of each other (BUG-O35).
    public func continueUserDrag(toWindowPoint point: NSPoint) {
        guard let grab = userDragGrabPoint, isVisible else { return }
        var origin = frame.origin
        origin.x += point.x - grab.x
        origin.y += point.y - grab.y
        pendingUserDragOrigin = origin
        guard !userDragFlushScheduled else { return }
        userDragFlushScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingUserDrag()
        }
    }

    private func flushPendingUserDrag() {
        userDragFlushScheduled = false
        guard let origin = pendingUserDragOrigin else { return }
        pendingUserDragOrigin = nil
        guard userDragGrabPoint != nil, isVisible, origin != frame.origin else { return }
        setFrameOrigin(origin)
        onUserDragMoved?(frame.origin)
    }

    public func endUserDrag() {
        if windowServerDragInProgress {
            finishWindowServerDrag()
            return
        }
        guard userDragGrabPoint != nil else { return }
        flushPendingUserDrag()
        userDragGrabPoint = nil
        onUserDragEnded?()
    }

    /// Abandons a drag in progress without firing `onUserDragEnded` (the panel was hidden mid-drag; the system
    /// may still deliver the mouse-up afterwards and it must not resurrect anything).
    public func cancelUserDrag() {
        let wasDragging = userDragGrabPoint != nil || windowServerDragInProgress
        userDragGrabPoint = nil
        pendingUserDragOrigin = nil
        windowServerDragInProgress = false
        guard wasDragging, !dragCancelledWhileHeld else { return }
        dragCancelledWhileHeld = true
        // An ordered-out window may never see the mouse-up (and AppKit may re-show it when it arrives), so poll the
        // physical button instead of waiting for an event, then report the release.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            self?.pollForCancelledDragRelease(attempts: 0)
        }
    }

    private func pollForCancelledDragRelease(attempts: Int) {
        guard dragCancelledWhileHeld else { return }
        if !CGEventSource.buttonState(.combinedSessionState, button: .left) || attempts > 400 { // 400 x 25 ms = 10 s safety cap
            dragCancelledWhileHeld = false
            onCancelledDragReleased?()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            self?.pollForCancelledDragRelease(attempts: attempts + 1)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        onMoveEndedCallback?(frame)
    }
}

/// Non-blocking cached monitor for macOS Accessibility, Screen Recording, and Full Disk Access permissions.
/// Probing never executes synchronous TCC filesystem checks inside SwiftUI `body`.
@MainActor
public final class SystemPermissionMonitor: ObservableObject {
    public static let shared = SystemPermissionMonitor()

    @Published public private(set) var accessibilityGranted: Bool = false
    @Published public private(set) var screenRecordingGranted: Bool = false
    @Published public private(set) var fullDiskAccessGranted: Bool = false
    @Published public private(set) var isChecking: Bool = false

    private var isProbeInFlight = false
    private var lastCheckedAt: Date?

    public init() {}

    public func refreshAsync(force: Bool = false) {
        if !force, let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < 10 {
            return
        }
        guard !isProbeInFlight else { return }
        isProbeInFlight = true
        isChecking = true

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ax = AXIsProcessTrusted()
            let sr = CGPreflightScreenCaptureAccess()
            let fda = Self.nonBlockingFullDiskAccessProbe(timeout: 0.3)

            DispatchQueue.main.async {
                guard let self else { return }
                self.accessibilityGranted = ax
                self.screenRecordingGranted = sr
                self.fullDiskAccessGranted = fda
                self.isChecking = false
                self.isProbeInFlight = false
                self.lastCheckedAt = Date()
            }
        }
    }

    private nonisolated static let fdaProbeLock = NSLock()
    private nonisolated(unsafe) static var fdaProbeInFlight = false
    private nonisolated(unsafe) static var lastFDAResult = false

    private nonisolated static func nonBlockingFullDiskAccessProbe(timeout: TimeInterval) -> Bool {
        fdaProbeLock.lock()
        if fdaProbeInFlight {
            let fallback = lastFDAResult
            fdaProbeLock.unlock()
            return fallback
        }
        fdaProbeInFlight = true
        fdaProbeLock.unlock()

        let safariBookmarks = NSHomeDirectory() + "/Library/Safari/Bookmarks.plist"
        let semaphore = DispatchSemaphore(value: 0)
        final class ProbeBox: @unchecked Sendable {
            var granted = false
        }
        let box = ProbeBox()
        DispatchQueue.global(qos: .utility).async {
            defer {
                fdaProbeLock.lock()
                lastFDAResult = box.granted
                fdaProbeInFlight = false
                fdaProbeLock.unlock()
                semaphore.signal()
            }
            let fd = Darwin.open(safariBookmarks, O_RDONLY | O_NONBLOCK)
            if fd >= 0 {
                Darwin.close(fd)
                box.granted = true
            }
        }
        let timedOut = semaphore.wait(timeout: .now() + timeout) == .timedOut
        return timedOut ? false : box.granted
    }
}
