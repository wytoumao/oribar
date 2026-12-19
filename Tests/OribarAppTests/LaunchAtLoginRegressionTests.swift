import Foundation
import Testing
@testable import OribarAppRuntime
@testable import OribarClipboard
@testable import OribarCore
@testable import OribarUI

/// BUG-O40: Settings → General → "Launch at Login" only saved `launchAtLogin` in config.json; nothing ever asked
/// macOS to open Oribar at login, so the switch showed ON while Oribar never started after a reboot.
///
/// This file is replayed against the buggy commit, so it uses only APIs that commit already had: the input is
/// what the switch writes (`SettingsStore.update`) or what a saved config holds at launch, and the observable is
/// Oribar's machine-local login-item record (`<Application Support>/Oribar/login-item.json`), which is written
/// only after the login-item service accepted the request. Tests and self-test runs get an in-memory service, so
/// nothing here touches the real login items; the live E2E checks macOS's own record (`sfltool dumpbtm`).
@Suite("Launch at Login regression (BUG-O40)", .serialized)
struct LaunchAtLoginRegressionTests {
    @MainActor
    private static func makeContainer(settingsStore: SettingsStore) -> AppContainer {
        AppContainer(
            settingsStore: settingsStore,
            hotkeyManager: GlobalHotkeyManager(),
            vaultSecretStore: InMemorySecretStore(),
            vaultBiometricAuthenticator: StubBiometricAuthenticator(),
            vaultPBKDF2Iterations: 10_000,
            vaultPasteboardWriter: InMemoryConcealedPasteboardWriter(),
            pasteboardClient: InMemoryPasteboardClient(),
            presentInitAlerts: false
        )
    }

    /// `registered` from the login-item record, or nil when Oribar never wrote one.
    private static func recordedRegistration(in supportDir: URL) -> Bool? {
        let url = supportDir.appendingPathComponent("login-item.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["registered"] as? Bool
    }

    /// Lets the settings sink (delivered on the main queue) run.
    @MainActor
    private static func drainMainQueue() async throws {
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 60_000_000)
        }
    }

    @Test @MainActor func launchAtLoginRegistersLoginItem() async throws {
        let supportDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-login-item-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: supportDir) }
        let defaults = InMemoryUserDefaults()

        // A config saved with the switch ON (every config written before the fix), then Oribar launches.
        SettingsStore(userDefaults: defaults, applicationSupportDirectory: supportDir).update { $0.launchAtLogin = true }
        let settingsStore = SettingsStore(userDefaults: defaults, applicationSupportDirectory: supportDir)
        #expect(settingsStore.snapshot.launchAtLogin)
        let container = Self.makeContainer(settingsStore: settingsStore)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        let atLaunch = Self.recordedRegistration(in: supportDir)
        #expect(
            atLaunch == true,
            "BUG-O40: launching with Launch at Login ON did not register Oribar as a login item (login-item.json registered=\(atLaunch.map(String.init(describing:)) ?? "missing"))"
        )
        #expect(settingsStore.snapshot.launchAtLogin, "launch must keep the user's Launch at Login choice")

        // The user turns the switch OFF ...
        settingsStore.update { $0.launchAtLogin = false }
        try await Self.drainMainQueue()
        let afterOff = Self.recordedRegistration(in: supportDir)
        #expect(
            afterOff == false,
            "BUG-O40: turning Launch at Login OFF did not remove Oribar's login item (login-item.json registered=\(afterOff.map(String.init(describing:)) ?? "missing"))"
        )

        // ... and ON again.
        settingsStore.update { $0.launchAtLogin = true }
        try await Self.drainMainQueue()
        let afterOn = Self.recordedRegistration(in: supportDir)
        #expect(
            afterOn == true,
            "BUG-O40: turning Launch at Login ON did not register Oribar as a login item (login-item.json registered=\(afterOn.map(String.init(describing:)) ?? "missing"))"
        )
        #expect(settingsStore.snapshot.launchAtLogin)
    }
}
