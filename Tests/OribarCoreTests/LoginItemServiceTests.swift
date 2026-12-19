import Foundation
import Testing
@testable import OribarCore

@Suite("Launch at Login: launch decision, record store, managed copies")
struct LoginItemServiceTests {
    private let path = "/Applications/Oribar.app"

    @Test func launchDecisionTable() {
        let mine = LoginItemRecord(systemStatus: .enabled, bundlePath: path)
        let elsewhere = LoginItemRecord(systemStatus: .enabled, bundlePath: "/Users/demo/Downloads/Oribar.app")
        let removedByOribar = LoginItemRecord(systemStatus: .notRegistered, bundlePath: path)

        typealias Row = (wants: Bool, status: LoginItemStatus, record: LoginItemRecord?, expected: LoginItemLaunchDecision)
        let rows: [Row] = [
            // Switch ON
            (true, .enabled, nil, .keep),
            (true, .requiresApproval, mine, .keep),
            (true, .notRegistered, nil, .register),            // config saved before the switch worked
            (true, .notFound, nil, .register),
            (true, .notRegistered, removedByOribar, .register),
            (true, .notRegistered, elsewhere, .register),      // moved / reinstalled copy
            (true, .notRegistered, mine, .adoptOff),           // user removed it in System Settings
            (true, .notFound, mine, .adoptOff),
            // Switch OFF
            (false, .notRegistered, nil, .keep),
            (false, .notRegistered, mine, .keep),
            (false, .requiresApproval, nil, .keep),            // listed but not allowed: it does not open at login
            (false, .enabled, nil, .adoptOn),                  // added in System Settings
        ]
        for row in rows {
            let got = LoginItemLaunchDecision.decide(
                wantsLaunchAtLogin: row.wants,
                status: row.status,
                record: row.record,
                bundlePath: path
            )
            #expect(got == row.expected, "wants=\(row.wants) status=\(row.status) record=\(String(describing: row.record))")
        }
    }

    @Test func recordStoreRoundTripsAndToleratesMissingOrCorruptFiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-login-record-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoginItemRecordStore(directory: dir)
        #expect(store.load() == nil)

        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(LoginItemRecord(systemStatus: .requiresApproval, bundlePath: path, updatedAt: stamp))
        let loaded = try #require(store.load())
        #expect(loaded == LoginItemRecord(systemStatus: .requiresApproval, bundlePath: path, updatedAt: stamp))
        #expect(loaded.registered, "listed but not allowed still counts as on the login list")

        // The live E2E reads these keys without Oribar's types.
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
        #expect(json["systemStatus"] as? String == "requiresApproval")
        #expect(json["registered"] as? Bool == true)
        #expect(json["bundlePath"] as? String == path)
        #expect(json["updatedAt"] is String)
        #expect(store.fileURL.lastPathComponent == "login-item.json")

        try Data("{not json".utf8).write(to: store.fileURL)
        #expect(store.load() == nil)
    }

    @Test func onlyAnInstalledOribarAppManagesTheLoginList() {
        let home = URL(fileURLWithPath: "/Users/demo", isDirectory: true)
        func can(_ path: String, _ id: String? = "io.oribar.app") -> Bool {
            SystemLoginItemService.canManage(bundleURL: URL(fileURLWithPath: path), bundleIdentifier: id, homeDirectory: home)
        }
        #expect(can("/Applications/Oribar.app"))
        #expect(can("/Applications/Utilities/Oribar.app"))
        #expect(can("/Users/demo/Applications/Oribar.app"))
        #expect(!can("/Users/demo/Projects/oribar/build/Oribar.app"), "a build/ copy must not add itself to the login list")
        #expect(!can("/Volumes/Oribar 1.0.4/Oribar.app"), "running from the DMG must not register the DMG copy")
        #expect(!can("/Applications/Oribar.app", "com.example.other"))
        #expect(!can("/Applications/Oribar.app", nil))
        #expect(!can("/Users/demo/Projects/oribar/.build/debug"), "swift test / swift run have no app bundle")
        #expect(!can("/ApplicationsBackup/Oribar.app"))
    }

    @Test func inMemoryServiceFollowsRegisterAndUnregister() throws {
        struct Boom: Error {}
        let service = InMemoryLoginItemService()
        #expect(service.status == .notRegistered)
        try service.register()
        #expect(service.status == .enabled && service.registerCalls == 1)
        try service.unregister()
        #expect(service.status == .notRegistered && service.unregisterCalls == 1)
        service.registerError = Boom()
        #expect(throws: Boom.self) { try service.register() }
        #expect(service.status == .notRegistered)
    }
}
