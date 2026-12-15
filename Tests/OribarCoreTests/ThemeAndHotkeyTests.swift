import AppKit
import Foundation
import SwiftUI
import Testing
@testable import OribarCore

@Suite("Theme, Hotkey, WindowLayout & SelfTestRenderer")
struct ThemeAndHotkeyTests {
    @Test func allThemePalettesAndGlassRadii() {
        for id in ThemeID.allCases {
            let classic = ThemeTokens.resolve(themeID: id, style: .classic, systemIsDark: false)
            let glass = ThemeTokens.resolve(themeID: id, style: .glass, systemIsDark: false)

            #expect(classic.outerCornerRadius == 12)
            #expect(classic.rowCornerRadius == 8)
            #expect(glass.outerCornerRadius == 18)
            #expect(glass.rowCornerRadius == 10)
            #expect(classic.activeSelectionBackground.hexString.count == 7)
        }

        let sysLight = ThemeTokens.resolve(themeID: .system, style: .classic, systemIsDark: false)
        let sysDark = ThemeTokens.resolve(themeID: .system, style: .classic, systemIsDark: true)
        #expect(sysLight.resolvedThemeID == .light)
        #expect(sysLight.activeSelectionBackground.hexString == "#0284C7")
        #expect(sysDark.resolvedThemeID == .dark)
        #expect(sysDark.activeSelectionBackground.hexString == "#0EA5E9")
    }

    @Test func doubleTapDetectorStateMachine() {
        var detector = DoubleTapDetector(maxInterval: 0.35)

        // Tap 1 down & up
        #expect(detector.process(flags: .command, timestamp: 1.00) == nil)
        #expect(detector.process(flags: [], timestamp: 1.05) == nil)
        // Tap 2 down & up within 0.35s -> triggers .command
        #expect(detector.process(flags: .command, timestamp: 1.15) == nil)
        #expect(detector.process(flags: [], timestamp: 1.20) == .command)

        // Slow tap > 0.35s should not trigger
        #expect(detector.process(flags: .option, timestamp: 2.00) == nil)
        #expect(detector.process(flags: [], timestamp: 2.05) == nil)
        #expect(detector.process(flags: .option, timestamp: 2.55) == nil)
        #expect(detector.process(flags: [], timestamp: 2.60) == nil)

        // Intervening key aborts double-tap
        #expect(detector.process(flags: .shift, timestamp: 3.00) == nil)
        detector.handleNonModifierKeyDown()
        #expect(detector.process(flags: [], timestamp: 3.05) == nil)
        #expect(detector.process(flags: .shift, timestamp: 3.10) == nil)
        #expect(detector.process(flags: [], timestamp: 3.15) == nil)
    }

    @Test func windowLayoutPresetsAndCustomLayoutGeometry() throws {
        let visible = CGRect(x: 0, y: 34, width: 1710, height: 1027)
        let current = CGRect(x: 200, y: 200, width: 600, height: 400)

        let leftHalf = WindowLayoutPreset.leftHalf.targetFrame(current: current, visibleFrame: visible)
        #expect(abs(leftHalf.minX - 0) < 0.5)
        #expect(abs(leftHalf.width - 855) < 0.5)
        #expect(abs(leftHalf.height - 1027) < 0.5)

        let custom = CustomWindowLayout(
            name: "Centered 60x70",
            screenReference: .visibleArea,
            operations: [
                WindowLayoutOperation(type: .resizeWidth, unit: .percentage, value: 60),
                WindowLayoutOperation(type: .resizeHeight, unit: .percentage, value: 70),
                WindowLayoutOperation(type: .centerHorizontally),
                WindowLayoutOperation(type: .centerVertically)
            ]
        )
        let resolved = try #require(
            custom.resolvedFrame(current: current, visibleArea: visible, entireScreen: CGRect(x: 0, y: 0, width: 1710, height: 1107))
        )
        #expect(abs(resolved.width - 1026) < 0.5)
        #expect(abs(resolved.height - 718.9) < 0.5)
        #expect(abs(resolved.midX - visible.midX) < 0.5)
        #expect(abs(resolved.midY - visible.midY) < 0.5)
    }

    @MainActor
    @Test func selfTestImageRendererWrites2xRetinaPNG() throws {
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarSelfTestRender_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outDir) }

        let fileURL = outDir.appendingPathComponent("sample.png")
        let sampleView = ZStack {
            Color.blue
            Text("Oribar Test")
                .foregroundColor(.white)
        }
        let dims = try SelfTestImageRenderer.renderSwiftUIView(
            sampleView,
            pointSize: CGSize(width: 200, height: 120),
            scale: 2.0,
            to: fileURL
        )

        #expect(dims.pixelWidth == 400)
        #expect(dims.pixelHeight == 240)
        let data = try Data(contentsOf: fileURL)
        #expect(Array(data.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
    }
}
