import CoreGraphics
import Foundation
import OribarCore
import Testing
@testable import OribarSearch

private final class MockWindowSystemDriver: WindowSystemDriver, @unchecked Sendable {
    var trusted: Bool
    var screens: [ManagedScreenFrame]
    var currentWindow: ManagedWindowSnapshot?
    var appliedFrames: [CGRect] = []

    init(
        trusted: Bool = true,
        screens: [ManagedScreenFrame],
        currentWindow: ManagedWindowSnapshot?
    ) {
        self.trusted = trusted
        self.screens = screens
        self.currentWindow = currentWindow
    }

    func isAccessibilityTrusted() -> Bool { trusted }
    func availableScreens() -> [ManagedScreenFrame] { screens }
    func frontmostWindow() -> ManagedWindowSnapshot? { currentWindow }
    func setFrontmostWindowFrame(_ frame: CGRect) -> Bool {
        appliedFrames.append(frame)
        if let current = currentWindow {
            currentWindow = ManagedWindowSnapshot(windowKey: current.windowKey, frame: frame)
        }
        return true
    }
}

@Suite("WindowManagement & OribarNotes")
struct WindowManagementAndNotesTests {
    @Test func all33WindowPresetsCyclingRestoreMultiDisplayAndCustomLayout() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-wm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: tempDir)
        let primaryScreen = ManagedScreenFrame(
            id: "1",
            entireBounds: CGRect(x: 0, y: 0, width: 1710, height: 1107),
            visibleArea: CGRect(x: 0, y: 34, width: 1710, height: 1027)
        )
        let secondaryScreen = ManagedScreenFrame(
            id: "2",
            entireBounds: CGRect(x: 1710, y: 0, width: 1920, height: 1080),
            visibleArea: CGRect(x: 1710, y: 25, width: 1920, height: 1055)
        )
        let initialFrame = CGRect(x: 150, y: 120, width: 800, height: 600)

        // 1. Accessibility permission check without bypass
        let untrustedDriver = MockWindowSystemDriver(trusted: false, screens: [primaryScreen], currentWindow: ManagedWindowSnapshot(windowKey: "w1", frame: initialFrame))
        let untrustedSvc = WindowManagementService(settingsStore: settings, driver: untrustedDriver)
        #expect(throws: WindowManagementError.accessibilityPermissionRequired) {
            try untrustedSvc.applyPreset(.leftHalf)
        }

        // 2. All 33 presets produce valid finite positive rects
        for preset in WindowLayoutPreset.allCases {
            let frame = preset.targetFrame(
                current: initialFrame,
                visibleFrame: primaryScreen.visibleArea,
                gaps: WindowGapConfiguration(windowGapHorizontal: 10, windowGapVertical: 10, screenGapHorizontal: 8, screenGapVertical: 8),
                previousFrame: initialFrame
            )
            #expect(frame.width > 0 && frame.height > 0)
            #expect(frame.origin.x.isFinite && frame.origin.y.isFinite)
        }

        // 3. Cycling halvesAndThirds (1/2 -> 2/3 -> 1/3) + Restore
        settings.update { snap in
            snap.windowGapConfig = WindowGapConfiguration(cycling: .halvesAndThirds)
        }
        let driver = MockWindowSystemDriver(
            trusted: true,
            screens: [primaryScreen, secondaryScreen],
            currentWindow: ManagedWindowSnapshot(windowKey: "win-1", frame: initialFrame)
        )
        let svc = WindowManagementService(settingsStore: settings, driver: driver)

        let fHalf = try svc.applyPreset(.leftHalf)
        #expect(abs(fHalf.width - 855) < 0.5)

        let fTwoThirds = try svc.applyPreset(.leftHalf)
        #expect(abs(fTwoThirds.width - (1710.0 * 2.0 / 3.0)) < 0.5)

        let fOneThird = try svc.applyPreset(.leftHalf)
        #expect(abs(fOneThird.width - (1710.0 / 3.0)) < 0.5)

        let restored = try svc.applyPreset(.restore)
        #expect(restored == initialFrame)

        #expect(throws: WindowManagementError.noRestoreFrame) {
            try svc.applyPreset(.restore)
        }

        // 4. Multi-display move
        let movedNext = try svc.applyPreset(.nextDisplay)
        #expect(movedNext.midX >= 1710)

        // 5. Custom Layout CRUD, validation & execution
        let invalidLayout = CustomWindowLayout(name: "", operations: [])
        #expect(throws: WindowManagementError.invalidCustomLayout("Enter a name.")) {
            try svc.saveCustomLayout(invalidLayout)
        }

        let custom = CustomWindowLayout(
            name: "Left 40%",
            alias: "l40",
            screenReference: .visibleArea,
            operations: [
                WindowLayoutOperation(type: .resizeWidth, unit: .percentage, value: 40),
                WindowLayoutOperation(type: .resizeHeight, unit: .percentage, value: 100),
                WindowLayoutOperation(type: .alignLeft),
                WindowLayoutOperation(type: .alignTop)
            ]
        )
        try svc.saveCustomLayout(custom)
        #expect(svc.customLayouts().count == 1)

        let customFrame = try svc.applyCustomLayout(custom)
        #expect(abs(customFrame.width - 684) < 0.5 || abs(customFrame.width - 768) < 0.5)
    }

    @Test func windowManagementSearchProviderPinyinAndExecution() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-wm-prov-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(userDefaults: InMemoryUserDefaults(), applicationSupportDirectory: tempDir)
        let screen = ManagedScreenFrame(
            id: "1",
            entireBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleArea: CGRect(x: 0, y: 25, width: 1440, height: 875)
        )
        let driver = MockWindowSystemDriver(
            trusted: true,
            screens: [screen],
            currentWindow: ManagedWindowSnapshot(windowKey: "w1", frame: CGRect(x: 100, y: 100, width: 500, height: 400))
        )
        let svc = WindowManagementService(settingsStore: settings, driver: driver)
        let provider = WindowManagementProvider(service: svc, settingsStore: settings)

        let hits = await provider.search(query: SearchQuery(rawText: "zuobanping"), context: SearchContext())
        let leftHalfItem = try #require(hits.first)
        #expect(leftHalfItem.title == "Left Half")

        let action = try #require(leftHalfItem.actions.first)
        let exec = try await provider.execute(action: action, on: leftHalfItem)
        #expect(exec.shouldDismissLauncher == true)
        #expect(abs((driver.appliedFrames.last?.width ?? 0) - 720) < 0.5)
    }

    @Test func oribarNotesSQLitePersistencePinyinSearchAndExport() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-notes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("notes.sqlite3")
        let store1 = try OribarNotesStore(store: try SQLiteStore(url: dbURL))
        let note1 = try store1.createNote(
            title: "会议纪要",
            markdownBody: "Discussed Q4 architecture milestones",
            tags: ["work", "meeting"],
            isPinned: false,
            at: Date(timeIntervalSince1970: 1000)
        )
        let note2 = try store1.createNote(
            title: "Swift Tips",
            markdownBody: "Use actors and Sendable cleanly",
            tags: ["swift"],
            isPinned: true,
            at: Date(timeIntervalSince1970: 900)
        )

        // Reload from disk to verify persistence & pinned-first ordering
        let store2 = try OribarNotesStore(store: try SQLiteStore(url: dbURL))
        let all = try store2.allNotes()
        #expect(all.map(\.id) == [note2.id, note1.id])

        // Update + Pinyin search
        _ = try store2.updateNote(id: note1.id, markdownBody: "Updated Q4 roadmap and benchmarks")
        let pinyinMatches = try store2.searchNotes(query: "hyjy")
        #expect(pinyinMatches.first?.id == note1.id)
        #expect(pinyinMatches.first?.markdownBody.contains("benchmarks") == true)

        // Markdown export
        let exportURL = tempDir.appendingPathComponent("exported.md")
        try store2.exportMarkdown(id: note1.id, to: exportURL)
        let exportedText = try String(contentsOf: exportURL, encoding: .utf8)
        #expect(exportedText.contains("# 会议纪要"))
        #expect(exportedText.contains("Updated Q4 roadmap"))

        // Provider keyword & secondary mode
        let provider = OribarNotesProvider(notesStore: store2)
        let kwHits = await provider.search(query: SearchQuery(rawText: "bwl"), context: SearchContext())
        #expect(kwHits.contains { $0.id == "ext:oribarnotes" })
        #expect(kwHits.contains { $0.id == "oribarnote:\(note1.id)" })

        // Delete note
        try store2.deleteNote(id: note2.id)
        #expect(try store2.note(id: note2.id) == nil)
    }
}
