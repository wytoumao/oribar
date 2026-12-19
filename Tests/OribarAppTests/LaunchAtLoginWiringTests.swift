import Foundation
import Testing
@testable import OribarAppRuntime
@testable import OribarClipboard
@testable import OribarCore
@testable import OribarUI

/// How AppContainer drives the login-item service from the Launch at Login switch (BUG-O40), with an injected
/// in-memory service so the real login items are never touched.
@Suite("Launch at Login wiring", .serialized)
struct LaunchAtLoginWiringTests {
    private struct Env {
        let supportDir: URL
        let defaults: InMemoryUserDefaults

        static func make(launchAtLogin: Bool) throws -> Env {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar-login-wiring-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let defaults = InMemoryUserDefaults()
            SettingsStore(userDefaults: defaults, applicationSupportDirectory: dir).update { $0.launchAtLogin = launchAtLogin }
            return Env(supportDir: dir, defaults: defaults)
        }

        func settingsStore() -> SettingsStore {
            SettingsStore(userDefaults: defaults, applicationSupportDirectory: supportDir)
        }

        var records: LoginItemRecordStore { LoginItemRecordStore(directory: supportDir) }

        func cleanup() {
            try? FileManager.default.removeItem(at: supportDir)
        }
    }

    private struct DeniedByPolicy: LocalizedError {
        var errorDescription: String? { "Operation not permitted" }
    }

    @MainActor
    private static func makeContainer(_ store: SettingsStore, service: LoginItemServicing) -> AppContainer {
        AppContainer(
            settingsStore: store,
            hotkeyManager: GlobalHotkeyManager(),
            vaultSecretStore: InMemorySecretStore(),
            vaultBiometricAuthenticator: StubBiometricAuthenticator(),
            vaultPBKDF2Iterations: 10_000,
            vaultPasteboardWriter: InMemoryConcealedPasteboardWriter(),
            pasteboardClient: InMemoryPasteboardClient(),
            loginItemService: service,
            presentInitAlerts: false
        )
    }

    @MainActor
    private static func drainMainQueue() async throws {
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 60_000_000)
        }
    }

    @Test @MainActor func launchDoesNotReRegisterAnEnabledLoginItem() async throws {
        let env = try Env.make(launchAtLogin: true)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .enabled)
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 0 && service.unregisterCalls == 0)
        #expect(store.snapshot.launchAtLogin)
        #expect(env.records.load()?.systemStatus == .enabled, "an enabled item is recorded so a later removal is recognised")
    }

    @Test @MainActor func launchWithTheSwitchOffRecordsThatOribarIsNotListed() async throws {
        let env = try Env.make(launchAtLogin: false)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .notRegistered)
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 0 && service.unregisterCalls == 0)
        #expect(!store.snapshot.launchAtLogin)
        let record = try #require(env.records.load(), "every launch records what macOS reports (the live E2E reads it)")
        #expect(record.systemStatus == .notRegistered && !record.registered)
    }

    @Test @MainActor func launchRetriesAfterAnEarlierRegistrationFailed() async throws {
        let env = try Env.make(launchAtLogin: true)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .notRegistered)
        env.records.save(LoginItemRecord(systemStatus: .notRegistered, bundlePath: service.bundlePath))
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 1, "a copy macOS never listed is not a user removal")
        #expect(store.snapshot.launchAtLogin)
        #expect(env.records.load()?.systemStatus == .enabled)
    }

    @Test @MainActor func launchFollowsAUserWhoRemovedOribarInSystemSettings() async throws {
        let env = try Env.make(launchAtLogin: true)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .notRegistered)
        env.records.save(LoginItemRecord(systemStatus: .enabled, bundlePath: service.bundlePath))
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 0, "Oribar must not put itself back after the user removed it")
        #expect(!store.snapshot.launchAtLogin, "the switch shows OFF, matching System Settings")
        #expect(env.records.load()?.systemStatus == .notRegistered)
    }

    @Test @MainActor func launchRegistersAMovedCopy() async throws {
        let env = try Env.make(launchAtLogin: true)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .notRegistered, bundlePath: "/Applications/Oribar.app")
        env.records.save(LoginItemRecord(systemStatus: .enabled, bundlePath: "/Users/demo/Applications/Oribar.app"))
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 1 && service.status == .enabled)
        #expect(store.snapshot.launchAtLogin)
        #expect(env.records.load()?.bundlePath == "/Applications/Oribar.app")
        #expect(env.records.load()?.systemStatus == .enabled)
    }

    @Test @MainActor func launchShowsOnWhenSystemSettingsAddedOribar() async throws {
        let env = try Env.make(launchAtLogin: false)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .enabled)
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }
        try await Self.drainMainQueue()
        #expect(store.snapshot.launchAtLogin)
        #expect(service.unregisterCalls == 0, "adopting the system state must not undo it")
    }

    @Test @MainActor func failedRegistrationTurnsTheSwitchBackOff() async throws {
        let env = try Env.make(launchAtLogin: false)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService()
        service.registerError = DeniedByPolicy()
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }

        store.update { $0.launchAtLogin = true }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 1, "one attempt, no retry loop from the switch being reset")
        #expect(!store.snapshot.launchAtLogin, "a switch that could not take effect must not stay ON")
        #expect(env.records.load()?.systemStatus == .notRegistered)
    }

    @Test @MainActor func approvalNeededKeepsTheSwitchOnAndOpensLoginItems() async throws {
        let env = try Env.make(launchAtLogin: false)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService()
        service.statusAfterRegister = .requiresApproval
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }

        store.update { $0.launchAtLogin = true }
        try await Self.drainMainQueue()
        #expect(store.snapshot.launchAtLogin)
        #expect(service.openSystemSettingsCalls == 1, "the user is taken to Login Items to allow Oribar")
        #expect(env.records.load()?.systemStatus == .requiresApproval)
    }

    @Test @MainActor func failedUnregistrationTurnsTheSwitchBackOn() async throws {
        let env = try Env.make(launchAtLogin: true)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .enabled)
        service.unregisterError = DeniedByPolicy()
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }

        store.update { $0.launchAtLogin = false }
        try await Self.drainMainQueue()
        #expect(service.unregisterCalls == 1)
        #expect(store.snapshot.launchAtLogin, "Oribar still opens at login, so the switch must say so")
        #expect(env.records.load()?.systemStatus == .enabled)
    }

    @Test @MainActor func unrelatedSettingChangesLeaveTheLoginItemAlone() async throws {
        let env = try Env.make(launchAtLogin: true)
        defer { env.cleanup() }
        let service = InMemoryLoginItemService(status: .enabled)
        let store = env.settingsStore()
        let container = Self.makeContainer(store, service: service)
        defer { container.stopInteractiveServices() }

        store.update { $0.retainQuerySeconds = 30 }
        store.update { $0.forceEnglishInput.toggle() }
        try await Self.drainMainQueue()
        #expect(service.registerCalls == 0 && service.unregisterCalls == 0)
    }
}
