import Foundation
import Testing
@testable import OribarCore

@Suite("SettingsStore")
struct SettingsStoreTests {
    @Test func defaultBaselineMatchesOribarV224() {
        let defaults = InMemoryUserDefaults()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarSettingsTests_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = SettingsStore(userDefaults: defaults, applicationSupportDirectory: tempDir)
        let snap = store.snapshot

        #expect(snap.appIconVariant == 0)
        #expect(snap.launchHotkey.displayString == "⌥Space")
        #expect(snap.clipboardHotkey.displayString == "⇧⌘C")
        #expect(snap.screenshotHotkey == HotkeyDescriptor(keyCode: 0, modifiers: [.command, .shift]))
        #expect(snap.screenshotHotkey.displayString == "⇧⌘A")
        #expect(snap.quickNoteHotkey.displayString == "⌥F")
        #expect(snap.systemCommands.count == 19)
        #expect(snap.clipboardIgnoredBundleIDs.count == 10)
        #expect(snap.clipboardIgnoredBundleIDs.contains("com.1password.1password"))
        #expect(snap.clipboardIgnoredBundleIDs.contains("com.bitwarden.desktop"))
        #expect(snap.clipboardIgnoredBundleIDs.contains("org.keepassxc.keepassxc"))
        #expect(snap.translateServices.filter(\.isEnabled).count == 2)
        #expect(snap.searchMode == .hybrid)
        #expect(FileManager.default.fileExists(atPath: store.configFileURL.path))
    }

    @Test func persistenceAcrossReinstantiationAndExportImport() throws {
        let defaults = InMemoryUserDefaults()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarSettingsTests_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store1 = SettingsStore(userDefaults: defaults, applicationSupportDirectory: tempDir)
        store1.update { snap in
            snap.themeID = .greenGradient
            snap.themeStyle = .glass
            snap.appIconVariant = 2
            snap.minimalMode = true
            snap.maxSearchResults = 200
        }

        let store2 = SettingsStore(userDefaults: defaults, applicationSupportDirectory: tempDir)
        #expect(store2.snapshot.themeID == .greenGradient)
        #expect(store2.snapshot.themeStyle == .glass)
        #expect(store2.snapshot.appIconVariant == 2)
        #expect(store2.snapshot.minimalMode)
        #expect(store2.snapshot.maxSearchResults == 200)

        let exported = try store2.exportConfigurationData()
        let freshDir = tempDir.appendingPathComponent("Fresh", isDirectory: true)
        let freshDefaults = InMemoryUserDefaults()

        let store3 = SettingsStore(userDefaults: freshDefaults, applicationSupportDirectory: freshDir)
        try store3.importConfigurationData(exported)
        #expect(store3.snapshot.themeID == .greenGradient)
        #expect(store3.snapshot.appIconVariant == 2)
        #expect(store3.snapshot.maxSearchResults == 200)
    }

    @Test func backwardCompatibleDecodeMigratesLegacyV1AndBacksUpCorruptConfig() throws {
        let defaults = InMemoryUserDefaults()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarSettingsCompat_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        // Legacy v1 partial JSON missing newly added keys (`appIconVariant`) & missing 1Password 8 / Bitwarden
        let legacyJSON = """
        {
          "preferredLanguage": "zh-Hans",
          "themeID": "dark",
          "clipboardIgnoredBundleIDs": ["com.apple.keychainaccess", "com.custom.secretapp"]
        }
        """
        try Data(legacyJSON.utf8).write(to: tempDir.appendingPathComponent("config.json"))

        let migrated = SettingsStore(userDefaults: defaults, applicationSupportDirectory: tempDir)
        #expect(migrated.snapshot.preferredLanguage == "zh-Hans")
        #expect(migrated.snapshot.themeID == .dark)
        #expect(migrated.snapshot.appIconVariant == 0)
        #expect(migrated.snapshot.schemaVersion == SettingsSnapshot.currentSchemaVersion)
        #expect(migrated.snapshot.clipboardIgnoredBundleIDs.contains("com.custom.secretapp"))
        #expect(migrated.snapshot.clipboardIgnoredBundleIDs.contains("com.1password.1password"))
        #expect(migrated.snapshot.clipboardIgnoredBundleIDs.contains("com.bitwarden.desktop"))
        #expect(migrated.snapshot.clipboardIgnoredBundleIDs.contains("org.keepassxc.keepassxc"))

        // Corrupt JSON triggers .bak backup before falling back to defaults
        let corruptDir = tempDir.appendingPathComponent("Corrupt", isDirectory: true)
        let corruptDefaults = InMemoryUserDefaults()
        try FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        try Data("{not-valid-json".utf8).write(to: corruptDir.appendingPathComponent("config.json"))

        let recovered = SettingsStore(userDefaults: corruptDefaults, applicationSupportDirectory: corruptDir)
        #expect(recovered.snapshot.schemaVersion == SettingsSnapshot.currentSchemaVersion)
        let files = try FileManager.default.contentsOfDirectory(atPath: corruptDir.path)
        #expect(files.contains(where: { $0.hasPrefix("config.json.bak.") }))
    }

    @Test func legacyV2ScreenshotHotkeyMigratesToShiftCmdAWhileCustomPreserved() throws {
        let defaults = InMemoryUserDefaults()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OribarSettingsV3Migrate_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        // Legacy v2 config with old default Option + E (`keyCode: 14, modifiers: 2`)
        let v2LegacyDefault = """
        {
          "schemaVersion": 2,
          "screenshotHotkey": { "keyCode": 14, "modifiers": 2, "isFnKey": false }
        }
        """
        try Data(v2LegacyDefault.utf8).write(to: tempDir.appendingPathComponent("config.json"))
        let migrated = SettingsStore(userDefaults: defaults, applicationSupportDirectory: tempDir)
        #expect(migrated.snapshot.schemaVersion == SettingsSnapshot.currentSchemaVersion)
        #expect(migrated.snapshot.screenshotHotkey == HotkeyDescriptor(keyCode: 0, modifiers: [.command, .shift]))
        #expect(migrated.snapshot.screenshotHotkey.displayString == "⇧⌘A")

        // Legacy v2 config with custom Ctrl + Cmd + 4 (`keyCode: 21, modifiers: 9`) should be preserved
        let customDir = tempDir.appendingPathComponent("Custom", isDirectory: true)
        let customDefaults = InMemoryUserDefaults()
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        let v2Custom = """
        {
          "schemaVersion": 2,
          "screenshotHotkey": { "keyCode": 21, "modifiers": 9, "isFnKey": false }
        }
        """
        try Data(v2Custom.utf8).write(to: customDir.appendingPathComponent("config.json"))
        let preserved = SettingsStore(userDefaults: customDefaults, applicationSupportDirectory: customDir)
        #expect(preserved.snapshot.schemaVersion == SettingsSnapshot.currentSchemaVersion)
        #expect(preserved.snapshot.screenshotHotkey.displayString == "⌃⌘4")
    }

    @Test func globalHotkeyManagerSuspendResumeAndExtendedKeyNames() {
        #expect(HotkeyDescriptor.keyName(for: 18) == "1")
        #expect(HotkeyDescriptor.keyName(for: 21) == "4")
        #expect(HotkeyDescriptor.keyName(for: 29) == "0")
        #expect(HotkeyDescriptor.keyName(for: 44) == "/")
        #expect(HotkeyDescriptor.keyName(for: 123) == "←")
        #expect(HotkeyDescriptor.keyName(for: 122) == "F1")
        #expect(HotkeyDescriptor.keyName(for: 111) == "F12")

        let manager = GlobalHotkeyManager()
        defer { manager.unregisterAll() }

        let ok = manager.register(
            id: "screenshot.suspend.test",
            descriptor: HotkeyDescriptor(keyCode: 0, modifiers: [.command, .shift])
        ) {}
        #expect(ok)
        #expect(manager.registeredHotkeyIDs().contains("screenshot.suspend.test"))

        manager.setSuspended(true)
        #expect(!manager.registeredHotkeyIDs().contains("screenshot.suspend.test"))

        manager.setSuspended(false)
        #expect(manager.registeredHotkeyIDs().contains("screenshot.suspend.test"))
    }

    @Test func v4DefaultsDragShelfOffAndRecordAndShelfHotkeys() {
        let d = SettingsSnapshot.default
        #expect(SettingsSnapshot.currentSchemaVersion == 5)
        #expect(d.dragShelfMode == .off)
        #expect(d.screenRecordHotkey == HotkeyDescriptor(keyCode: 15, modifiers: [.option, .shift]))
        // `ModifierSet.symbolString` renders in Apple's canonical ⌃⌥⇧⌘ order.
        #expect(d.screenRecordHotkey.displayString == "⌥⇧R")
        #expect(d.dragShelfHotkey == HotkeyDescriptor(keyCode: 2, modifiers: [.command, .shift]))
        #expect(d.dragShelfHotkey.displayString == "⇧⌘D")
    }

    @Test func v3DragShelfRegularMigratesToOffWhileCustomModePreserved() throws {
        // Decoded directly (no UserDefaults / ~/Library/Preferences side effects).
        let v3Regular = """
        { "schemaVersion": 3, "dragShelfMode": "regular" }
        """
        let migrated = try JSONDecoder().decode(SettingsSnapshot.self, from: Data(v3Regular.utf8))
        #expect(migrated.dragShelfMode == .off)
        #expect(migrated.schemaVersion == SettingsSnapshot.currentSchemaVersion)
        #expect(migrated.screenRecordHotkey == SettingsSnapshot.defaultScreenRecordHotkey)
        #expect(migrated.dragShelfHotkey == SettingsSnapshot.defaultDragShelfHotkey)

        let v3Mini = """
        { "schemaVersion": 3, "dragShelfMode": "mini" }
        """
        let preserved = try JSONDecoder().decode(SettingsSnapshot.self, from: Data(v3Mini.utf8))
        #expect(preserved.dragShelfMode == .mini)
        #expect(preserved.schemaVersion == SettingsSnapshot.currentSchemaVersion)

        // A v4 config that explicitly opts into `.regular` keeps it.
        let v4Regular = """
        { "schemaVersion": 4, "dragShelfMode": "regular" }
        """
        let explicit = try JSONDecoder().decode(SettingsSnapshot.self, from: Data(v4Regular.utf8))
        #expect(explicit.dragShelfMode == .regular)

        // Custom v4 hotkeys round-trip through encode/decode.
        var custom = SettingsSnapshot.default
        custom.screenRecordHotkey = HotkeyDescriptor(keyCode: 15, modifiers: [.command, .control])
        custom.dragShelfHotkey = HotkeyDescriptor(keyCode: 2, modifiers: .option)
        let roundTripped = try JSONDecoder().decode(SettingsSnapshot.self, from: JSONEncoder().encode(custom))
        #expect(roundTripped.screenRecordHotkey == custom.screenRecordHotkey)
        #expect(roundTripped.dragShelfHotkey == custom.dragShelfHotkey)
    }

    @Test func v3ConfigDoesNotResurrectRemovedClipboardIgnoredBundleIDs() throws {
        let v3 = """
        { "schemaVersion": 3, "clipboardIgnoredBundleIDs": ["com.custom.only"] }
        """
        let snap = try JSONDecoder().decode(SettingsSnapshot.self, from: Data(v3.utf8))
        #expect(snap.clipboardIgnoredBundleIDs == ["com.custom.only"])
    }
}
