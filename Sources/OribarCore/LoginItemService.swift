import Foundation
import ServiceManagement

/// What macOS reports for Oribar's own "Open at Login" entry.
public enum LoginItemStatus: String, Codable, Sendable, Equatable {
    case enabled
    /// On the login list, but the user switched it off in System Settings: it will not open at login until allowed.
    case requiresApproval
    case notRegistered
    /// macOS cannot find a service for this copy of the app.
    case notFound

    /// Whether macOS has Oribar on its login list at all (allowed or not).
    public var isRegistered: Bool { self == .enabled || self == .requiresApproval }
}

/// Puts the running Oribar.app on, or takes it off, the user's login list.
public protocol LoginItemServicing: AnyObject {
    var status: LoginItemStatus { get }
    /// The app copy being registered; a different path means a moved or reinstalled copy, not a user removal.
    var bundlePath: String { get }
    func register() throws
    func unregister() throws
    func openSystemSettingsLoginItems()
}

/// Live backend: `SMAppService.mainApp`, the running app bundle itself (macOS 13+).
public final class SystemLoginItemService: LoginItemServicing {
    public let bundlePath: String

    public init(bundleURL: URL = Bundle.main.bundleURL) {
        self.bundlePath = bundleURL.standardizedFileURL.path
    }

    public var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .notRegistered
        case .notFound: return .notFound
        @unknown default: return .notFound
        }
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    public func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Only an Oribar.app installed in an Applications folder may put itself on the login list. A `build/` copy
    /// has the same bundle id and reads the same config, so running it must not add a second login item that
    /// points into the source tree; a bare executable (`swift run`, `swift test`) has no bundle to register.
    public static func canManage(
        bundleURL: URL,
        bundleIdentifier: String?,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard bundleIdentifier == SettingsStore.suiteName, bundleURL.pathExtension == "app" else { return false }
        let path = bundleURL.standardizedFileURL.path
        let roots = ["/Applications/", homeDirectory.standardizedFileURL.appendingPathComponent("Applications").path + "/"]
        return roots.contains { path.hasPrefix($0) }
    }
}

/// Stand-in for tests and isolated self-test runs: never touches the real login items.
public final class InMemoryLoginItemService: LoginItemServicing {
    public var status: LoginItemStatus
    public let bundlePath: String
    /// Status a successful `register()` leaves behind (`.requiresApproval` when the user has to allow it first).
    public var statusAfterRegister: LoginItemStatus = .enabled
    public var registerError: Error?
    public var unregisterError: Error?
    public private(set) var registerCalls = 0
    public private(set) var unregisterCalls = 0
    public private(set) var openSystemSettingsCalls = 0

    public init(status: LoginItemStatus = .notRegistered, bundlePath: String = "/Applications/Oribar.app") {
        self.status = status
        self.bundlePath = bundlePath
    }

    public func register() throws {
        registerCalls += 1
        if let registerError { throw registerError }
        status = statusAfterRegister
    }

    public func unregister() throws {
        unregisterCalls += 1
        if let unregisterError { throw unregisterError }
        status = .notRegistered
    }

    public func openSystemSettingsLoginItems() {
        openSystemSettingsCalls += 1
    }
}

/// What macOS reported for this copy of Oribar the last time Oribar checked (at launch and after every flip of the
/// switch). Kept beside config.json in `login-item.json` but not inside it: config.json travels between Macs through
/// `.oriconfs` export/import, while this record only describes this one. Reading it needs no permission, so the live
/// E2E can check the switch against macOS without `sfltool` (which asks for an administrator on some Macs).
public struct LoginItemRecord: Codable, Equatable, Sendable {
    /// Whether macOS had this copy on its login list (`systemStatus.isRegistered`).
    public var registered: Bool
    public var systemStatus: LoginItemStatus
    public var bundlePath: String
    public var updatedAt: Date

    public init(systemStatus: LoginItemStatus, bundlePath: String, updatedAt: Date = Date()) {
        self.registered = systemStatus.isRegistered
        self.systemStatus = systemStatus
        self.bundlePath = bundlePath
        self.updatedAt = updatedAt
    }
}

public final class LoginItemRecordStore {
    public let fileURL: URL

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("login-item.json")
    }

    public func load() -> LoginItemRecord? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LoginItemRecord.self, from: data)
    }

    public func save(_ record: LoginItemRecord) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(record) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// How the saved Launch at Login choice and macOS's login list are brought together when Oribar starts.
public enum LoginItemLaunchDecision: Equatable, Sendable {
    /// They agree (or the difference does not change what happens at login).
    case keep
    /// The switch is ON but macOS does not have Oribar, and it did not have this copy at the last check either: a
    /// config saved before the switch worked, an earlier attempt that failed, or an app that was moved or reinstalled.
    case register
    /// macOS had this copy on its login list at Oribar's last check and no longer does: the user removed it in
    /// System Settings. Follow them.
    case adoptOff
    /// macOS opens Oribar at login although the switch is OFF (added in System Settings): show it as ON.
    case adoptOn

    public static func decide(
        wantsLaunchAtLogin: Bool,
        status: LoginItemStatus,
        record: LoginItemRecord?,
        bundlePath: String
    ) -> LoginItemLaunchDecision {
        if status.isRegistered {
            return (!wantsLaunchAtLogin && status == .enabled) ? .adoptOn : .keep
        }
        guard wantsLaunchAtLogin else { return .keep }
        if let record, record.registered, record.bundlePath == bundlePath {
            return .adoptOff
        }
        return .register
    }
}
