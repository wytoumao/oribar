import Foundation
import Security

/// Abstract secret storage so API keys never land in plaintext SQLite / `config.json`.
///
/// Production `Oribar.app` uses `KeychainSecretStore`; unit tests, `swift test`, and
/// `--self-test-capture` resolve to a process-wide `InMemorySecretStore` so no macOS
/// Keychain password dialog can ever appear during automated runs.
public protocol SecretStoring: AnyObject, Sendable {
    func readSecret(account: String) throws -> String?
    func writeSecret(_ secret: String, account: String) throws
    func deleteSecret(account: String) throws
}

public enum SecretStoreError: Error, LocalizedError, Equatable, Sendable {
    case keychainFailure(status: Int32, operation: String)
    case invalidEncoding

    public var errorDescription: String? {
        switch self {
        case let .keychainFailure(status, operation):
            let message = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
            return "Keychain \(operation) failed: \(message)"
        case .invalidEncoding:
            return "Stored secret is not valid UTF-8."
        }
    }
}

/// Thread-safe in-memory secret store (tests, self-test capture, previews).
public final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var secrets: [String: String] = [:]

    public init() {}

    public func readSecret(account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return secrets[account]
    }

    public func writeSecret(_ secret: String, account: String) throws {
        lock.lock()
        secrets[account] = secret
        lock.unlock()
    }

    public func deleteSecret(account: String) throws {
        lock.lock()
        secrets.removeValue(forKey: account)
        lock.unlock()
    }
}

/// macOS login Keychain generic-password store (`kSecClassGenericPassword`).
public final class KeychainSecretStore: SecretStoring, @unchecked Sendable {
    public let service: String

    public init(service: String = "io.oribar.app.secrets") {
        self.service = service
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func readSecret(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainFailure(status: status, operation: "read")
        }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw SecretStoreError.invalidEncoding
        }
        return value
    }

    public func writeSecret(_ secret: String, account: String) throws {
        let data = Data(secret.utf8)
        let query = baseQuery(account: account)
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status: updateStatus, operation: "update")
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw SecretStoreError.keychainFailure(status: addStatus, operation: "add")
        }
    }

    public func deleteSecret(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status: status, operation: "delete")
        }
    }
}

/// Resolves the default secret store for the current process.
public enum SecretStoreDefaults {
    /// Bundle identifier of the shipping app; only this bundle may touch the real Keychain.
    public static let productionBundleIdentifier = "io.oribar.app"

    private static let sharedInMemory = InMemorySecretStore()
    private static let sharedKeychain = KeychainSecretStore()

    /// `true` only for the real `Oribar.app` bundle outside of `--self-test-capture` and test hosts.
    public static func shouldUseKeychain(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        guard bundleIdentifier == productionBundleIdentifier else { return false }
        if arguments.contains("--self-test-capture") { return false }
        if environment["XCTestConfigurationFilePath"] != nil { return false }
        if environment["ORIBAR_DISABLE_KEYCHAIN"] == "1" { return false }
        return true
    }

    /// Keychain for the production app, a process-wide in-memory store everywhere else.
    public static var `default`: SecretStoring {
        shouldUseKeychain() ? sharedKeychain : sharedInMemory
    }
}
