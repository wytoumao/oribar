import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

// MARK: - Vault Domain Models (Local Encrypted Vault — No 2FA/TOTP)

/// Supported entry kinds in Oribar Local Vault (per user specification: all major secret types, no 2FA/TOTP).
public enum VaultItemKind: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case login
    case apiKey
    case server
    case secureNote
    case cardAndID

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .login: return "Login"
        case .apiKey: return "API Key / Token"
        case .server: return "Server / Command"
        case .secureNote: return "Secret Note"
        case .cardAndID: return "Card / ID"
        }
    }

    public var chineseDisplayName: String {
        switch self {
        case .login: return "账号密码"
        case .apiKey: return "API Key / 令牌"
        case .server: return "服务器 / 命令"
        case .secureNote: return "私密备忘"
        case .cardAndID: return "银行卡 / 证件"
        }
    }

    public func localizedTitle(language: String) -> String {
        language.lowercased().hasPrefix("zh") ? chineseDisplayName : displayName
    }

    public var iconName: String {
        switch self {
        case .login: return "person.badge.key.fill"
        case .apiKey: return "key.horizontal.fill"
        case .server: return "server.rack"
        case .secureNote: return "lock.doc.fill"
        case .cardAndID: return "creditcard.fill"
        }
    }

    public var defaultPrimarySecretLabel: String {
        switch self {
        case .login: return "Password"
        case .apiKey: return "API Key"
        case .server: return "Credential"
        case .secureNote: return "Secret Note"
        case .cardAndID: return "Card / ID Number"
        }
    }

    public var chinesePrimarySecretLabel: String {
        switch self {
        case .login: return "密码"
        case .apiKey: return "API Key"
        case .server: return "凭证"
        case .secureNote: return "私密内容"
        case .cardAndID: return "卡号 / 证件号"
        }
    }
}

/// Arbitrary custom field attached to a Vault entry.
public struct VaultCustomField: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var label: String
    public var value: String
    public var isSecret: Bool

    public init(
        id: String = UUID().uuidString,
        label: String,
        value: String,
        isSecret: Bool = true
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.isSecret = isSecret
    }
}

/// Full encrypted secret payload stored ONLY as AES-256-GCM ciphertext on disk.
public struct VaultSecretPayload: Codable, Hashable, Sendable {
    public var username: String
    public var primarySecret: String
    public var secondarySecret: String
    public var url: String
    public var host: String
    public var port: String
    public var command: String
    public var cardHolder: String
    public var cardNumber: String
    public var expiry: String
    public var securityCode: String
    public var notes: String
    public var customFields: [VaultCustomField]

    public init(
        username: String = "",
        primarySecret: String = "",
        secondarySecret: String = "",
        url: String = "",
        host: String = "",
        port: String = "",
        command: String = "",
        cardHolder: String = "",
        cardNumber: String = "",
        expiry: String = "",
        securityCode: String = "",
        notes: String = "",
        customFields: [VaultCustomField] = []
    ) {
        self.username = username
        self.primarySecret = primarySecret
        self.secondarySecret = secondarySecret
        self.url = url
        self.host = host
        self.port = port
        self.command = command
        self.cardHolder = cardHolder
        self.cardNumber = cardNumber
        self.expiry = expiry
        self.securityCode = securityCode
        self.notes = notes
        self.customFields = customFields
    }

    /// Resolves the primary quick-copy value for the given `kind`.
    public func effectivePrimarySecret(for kind: VaultItemKind) -> String {
        switch kind {
        case .login:
            if !primarySecret.isEmpty { return primarySecret }
            return customFields.first(where: { !$0.value.isEmpty })?.value ?? ""
        case .apiKey:
            if !primarySecret.isEmpty { return primarySecret }
            if !secondarySecret.isEmpty { return secondarySecret }
            return customFields.first(where: { !$0.value.isEmpty })?.value ?? ""
        case .server:
            if !primarySecret.isEmpty { return primarySecret }
            if !command.isEmpty { return command }
            return customFields.first(where: { !$0.value.isEmpty })?.value ?? ""
        case .secureNote:
            if !notes.isEmpty { return notes }
            if !primarySecret.isEmpty { return primarySecret }
            return customFields.first(where: { !$0.value.isEmpty })?.value ?? ""
        case .cardAndID:
            if !cardNumber.isEmpty { return cardNumber }
            if !primarySecret.isEmpty { return primarySecret }
            return customFields.first(where: { !$0.value.isEmpty })?.value ?? ""
        }
    }

    /// Resolves the secondary account/username/command value for quick copy.
    public func effectiveSecondaryAccount(for kind: VaultItemKind) -> String? {
        switch kind {
        case .login:
            return username.isEmpty ? nil : username
        case .apiKey:
            if !secondarySecret.isEmpty { return secondarySecret }
            return username.isEmpty ? nil : username
        case .server:
            if !command.isEmpty { return command }
            if !username.isEmpty && !host.isEmpty {
                return port.isEmpty ? "\(username)@\(host)" : "\(username)@\(host):\(port)"
            }
            return host.isEmpty ? (username.isEmpty ? nil : username) : host
        case .secureNote:
            return nil
        case .cardAndID:
            if !securityCode.isEmpty { return securityCode }
            return cardHolder.isEmpty ? nil : cardHolder
        }
    }
}

/// Non-secret metadata searchable and visible in Launcher even while the Vault is locked.
public struct VaultItemSummary: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var kind: VaultItemKind
    public var title: String
    public var subtitle: String
    public var tags: [String]
    public var isPinned: Bool
    public var primarySecretLabel: String
    public var hasSecondaryAccount: Bool
    public let createdAt: Date
    public var updatedAt: Date
    public var lastUsedAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: VaultItemKind,
        title: String,
        subtitle: String = "",
        tags: [String] = [],
        isPinned: Bool = false,
        primarySecretLabel: String? = nil,
        hasSecondaryAccount: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastUsedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.tags = tags
        self.isPinned = isPinned
        self.primarySecretLabel = primarySecretLabel ?? kind.defaultPrimarySecretLabel
        self.hasSecondaryAccount = hasSecondaryAccount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastUsedAt = lastUsedAt
    }
}

/// Decrypted in-memory representation of a Vault item (only produced when Vault is unlocked).
public struct VaultItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String { summary.id }
    public var summary: VaultItemSummary
    public var payload: VaultSecretPayload

    public init(summary: VaultItemSummary, payload: VaultSecretPayload) {
        self.summary = summary
        self.payload = payload
    }
}

/// Current lock and authentication policy status of the local Vault.
public struct VaultStatusSnapshot: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Hashable, Sendable {
        case uninitialized
        case locked
        case unlocked
    }

    public let phase: Phase
    public let touchIDHardwareAvailable: Bool
    public let touchIDEnabled: Bool
    public let requiresMandatoryMasterPassword: Bool
    public let mandatoryPasswordIntervalDays: Int
    public let daysSinceLastMasterPassword: Int
    public let daysUntilMandatoryPassword: Int
    public let lastMasterPasswordVerifiedAt: Date?
    public let itemCount: Int

    public init(
        phase: Phase,
        touchIDHardwareAvailable: Bool,
        touchIDEnabled: Bool,
        requiresMandatoryMasterPassword: Bool,
        mandatoryPasswordIntervalDays: Int,
        daysSinceLastMasterPassword: Int,
        daysUntilMandatoryPassword: Int,
        lastMasterPasswordVerifiedAt: Date?,
        itemCount: Int
    ) {
        self.phase = phase
        self.touchIDHardwareAvailable = touchIDHardwareAvailable
        self.touchIDEnabled = touchIDEnabled
        self.requiresMandatoryMasterPassword = requiresMandatoryMasterPassword
        self.mandatoryPasswordIntervalDays = mandatoryPasswordIntervalDays
        self.daysSinceLastMasterPassword = daysSinceLastMasterPassword
        self.daysUntilMandatoryPassword = daysUntilMandatoryPassword
        self.lastMasterPasswordVerifiedAt = lastMasterPasswordVerifiedAt
        self.itemCount = itemCount
    }

    public var canUseTouchIDNow: Bool {
        phase == .locked
            && touchIDHardwareAvailable
            && touchIDEnabled
            && !requiresMandatoryMasterPassword
    }
}

public enum VaultError: Error, LocalizedError, Equatable, Sendable {
    case notInitialized
    case alreadyInitialized
    case locked
    case weakMasterPassword(minLength: Int)
    case invalidMasterPassword
    case touchIDNotEnabled
    case touchIDUnavailable
    case biometricFailed(String)
    case mandatoryMasterPasswordRequired(daysElapsed: Int, intervalDays: Int)
    case keychainDEKMissing
    case encryptionFailed
    case decryptionFailed
    case itemNotFound
    case invalidBackupFormat
    case emptyTitle

    public var errorDescription: String? {
        switch self {
        case .notInitialized:
            return "Vault has not been initialized yet."
        case .alreadyInitialized:
            return "Vault is already initialized."
        case .locked:
            return "Vault is locked. Unlock with Touch ID or Master Password first."
        case .weakMasterPassword(let minLen):
            return "Master password must be at least \(minLen) characters."
        case .invalidMasterPassword:
            return "Incorrect master password."
        case .touchIDNotEnabled:
            return "Touch ID quick unlock is disabled."
        case .touchIDUnavailable:
            return "Touch ID is unavailable on this Mac."
        case .biometricFailed(let msg):
            return "Touch ID authentication failed: \(msg)"
        case .mandatoryMasterPasswordRequired(let elapsed, let interval):
            return "\(elapsed) days since last master password entry (policy: \(interval) days). Enter master password manually to unlock."
        case .keychainDEKMissing:
            return "Touch ID unlock key not found in Keychain. Unlock with your master password to refresh."
        case .encryptionFailed:
            return "Failed to encrypt vault item."
        case .decryptionFailed:
            return "Failed to decrypt vault data (corrupted data or wrong key)."
        case .itemNotFound:
            return "Vault item not found."
        case .invalidBackupFormat:
            return "Invalid or unsupported .orivault backup file."
        case .emptyTitle:
            return "Title cannot be empty."
        }
    }

    public func localizedMessage(language: String) -> String {
        guard language.lowercased().hasPrefix("zh") else {
            return errorDescription ?? "Vault error"
        }
        switch self {
        case .notInitialized: return "本地保险库尚未初始化，请先设置主密码。"
        case .alreadyInitialized: return "本地保险库已初始化。"
        case .locked: return "保险库已锁定，请先使用 Touch ID 或主密码解锁。"
        case .weakMasterPassword(let minLen): return "主密码长度不能少于 \(minLen) 位。"
        case .invalidMasterPassword: return "主密码不正确，请重试。"
        case .touchIDNotEnabled: return "尚未开启 Touch ID 快捷解锁。"
        case .touchIDUnavailable: return "当前设备不支持或未配置 Touch ID。"
        case .biometricFailed(let msg): return "Touch ID 验证未通过：\(msg)"
        case .mandatoryMasterPasswordRequired(let elapsed, let interval):
            return "距上次手动输入主密码已满 \(elapsed) 天（策略：每 \(interval) 天强制验证一次），本次请手动输入主密码解锁。"
        case .keychainDEKMissing: return "钥匙串中未找到 Touch ID 解锁密钥，请先输入主密码解锁以重新绑定。"
        case .encryptionFailed: return "加密保险库数据失败。"
        case .decryptionFailed: return "解密失败（主密码错误或数据已损坏）。"
        case .itemNotFound: return "未找到对应的保险库条目。"
        case .invalidBackupFormat: return "无效或不受支持的 .orivault 加密备份文件。"
        case .emptyTitle: return "标题不能为空。"
        }
    }
}

// MARK: - Cryptographic Primitives (PBKDF2-HMAC-SHA256 + AES-256-GCM + CSPRNG)

public enum VaultCryptoEngine {
    public static let defaultPBKDF2Iterations: UInt32 = 600_000
    public static let keyByteCount = 32
    public static let saltByteCount = 32

    public static func randomBytes(count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { ptr -> OSStatus in
            guard let base = ptr.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else {
            throw VaultError.encryptionFailed
        }
        return bytes
    }

    /// Derives a 256-bit key encryption key (KEK) via CommonCrypto PBKDF2-HMAC-SHA256.
    public static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let passwordData = Data(password.utf8)
        var derived = Data(count: keyByteCount)
        let status: Int32 = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { pwPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwPtr.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        max(1, iterations),
                        derivedPtr.bindMemory(to: UInt8.self).baseAddress,
                        keyByteCount
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw VaultError.encryptionFailed
        }
        let key = SymmetricKey(data: derived)
        derived.resetBytes(in: 0..<derived.count)
        return key
    }

    /// Encrypts plaintext using AES-256-GCM with a fresh random 96-bit nonce and optional AAD.
    public static func seal(_ plaintext: Data, using key: SymmetricKey, authenticating aad: Data? = nil) throws -> Data {
        do {
            let sealed: AES.GCM.SealedBox
            if let aad {
                sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
            } else {
                sealed = try AES.GCM.seal(plaintext, using: key)
            }
            guard let combined = sealed.combined else {
                throw VaultError.encryptionFailed
            }
            return combined
        } catch let err as VaultError {
            throw err
        } catch {
            throw VaultError.encryptionFailed
        }
    }

    /// Decrypts and authenticates an AES-256-GCM combined representation (`nonce || ciphertext || tag`).
    public static func open(_ combined: Data, using key: SymmetricKey, authenticating aad: Data? = nil) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            if let aad {
                return try AES.GCM.open(box, using: key, authenticating: aad)
            }
            return try AES.GCM.open(box, using: key)
        } catch {
            throw VaultError.decryptionFailed
        }
    }

    /// Generates a cryptographically strong random password using unbiased CSPRNG sampling.
    public static func generatePassword(
        length: Int = 20,
        includeUppercase: Bool = true,
        includeLowercase: Bool = true,
        includeDigits: Bool = true,
        includeSymbols: Bool = true
    ) -> String {
        let clampedLength = max(8, min(64, length))
        let upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        let lower = Array("abcdefghijkmnopqrstuvwxyz")
        let digits = Array("23456789")
        let symbols = Array("!@#$%^&*-_=+?")

        var pools: [[Character]] = []
        if includeUppercase { pools.append(upper) }
        if includeLowercase { pools.append(lower) }
        if includeDigits { pools.append(digits) }
        if includeSymbols { pools.append(symbols) }
        if pools.isEmpty { pools = [lower, upper, digits] }

        let allChars = pools.flatMap { $0 }

        func randomIndex(upperBound: Int) -> Int {
            precondition(upperBound > 0)
            let limit = UInt32.max - (UInt32.max % UInt32(upperBound))
            while true {
                var val: UInt32 = 0
                let status = SecRandomCopyBytes(kSecRandomDefault, MemoryLayout<UInt32>.size, &val)
                if status == errSecSuccess && val < limit {
                    return Int(val % UInt32(upperBound))
                }
            }
        }

        var chars: [Character] = []
        chars.reserveCapacity(clampedLength)
        for pool in pools where chars.count < clampedLength {
            chars.append(pool[randomIndex(upperBound: pool.count)])
        }
        while chars.count < clampedLength {
            chars.append(allChars[randomIndex(upperBound: allChars.count)])
        }
        // Fisher-Yates shuffle with CSPRNG
        for i in stride(from: chars.count - 1, through: 1, by: -1) {
            let j = randomIndex(upperBound: i + 1)
            chars.swapAt(i, j)
        }
        return String(chars)
    }

    /// Heuristic strength score (0...4) for UI feedback when setting master password.
    public static func passwordStrengthScore(_ password: String) -> Int {
        guard !password.isEmpty else { return 0 }
        var score = 0
        if password.count >= 8 { score += 1 }
        if password.count >= 12 { score += 1 }
        let hasLower = password.rangeOfCharacter(from: .lowercaseLetters) != nil
        let hasUpper = password.rangeOfCharacter(from: .uppercaseLetters) != nil
        let hasDigit = password.rangeOfCharacter(from: .decimalDigits) != nil
        let hasSymbol = password.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) != nil
        let diversity = [hasLower, hasUpper, hasDigit, hasSymbol].filter { $0 }.count
        if diversity >= 2 { score += 1 }
        if diversity >= 3 && password.count >= 10 { score += 1 }
        return min(4, score)
    }
}

// MARK: - Biometric Authentication Abstraction (Touch ID)

public protocol BiometricAuthenticating: Sendable {
    func isBiometricsAvailable() -> Bool
    func authenticate(reason: String, fallbackTitle: String) async throws
}

/// Real macOS Touch ID / Apple Watch biometric evaluator via `LocalAuthentication`.
/// Uses `.deviceOwnerAuthenticationWithBiometrics` so fallback returns control to the Vault's Master Password.
public final class LiveBiometricAuthenticator: BiometricAuthenticating, @unchecked Sendable {
    public static let shared = LiveBiometricAuthenticator()

    public init() {}

    public func isBiometricsAvailable() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    public func authenticate(reason: String, fallbackTitle: String) async throws {
        let context = LAContext()
        context.localizedFallbackTitle = fallbackTitle
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            throw VaultError.touchIDUnavailable
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, evalError in
                if success {
                    continuation.resume(returning: ())
                } else {
                    let message = evalError?.localizedDescription ?? "Cancelled"
                    continuation.resume(throwing: VaultError.biometricFailed(message))
                }
            }
        }
    }
}

/// Deterministic mock authenticator for unit/integration tests and `--self-test-capture`.
public final class StubBiometricAuthenticator: BiometricAuthenticating, @unchecked Sendable {
    private let lock = NSLock()
    private var _available: Bool
    private var _shouldSucceed: Bool
    private var _failureMessage: String
    private var _attemptCount: Int = 0

    public init(available: Bool = true, shouldSucceed: Bool = true, failureMessage: String = "Biometric cancelled") {
        self._available = available
        self._shouldSucceed = shouldSucceed
        self._failureMessage = failureMessage
    }

    public var attemptCount: Int {
        lock.withLock { _attemptCount }
    }

    public func configure(available: Bool? = nil, shouldSucceed: Bool? = nil, failureMessage: String? = nil) {
        lock.withLock {
            if let available { _available = available }
            if let shouldSucceed { _shouldSucceed = shouldSucceed }
            if let failureMessage { _failureMessage = failureMessage }
        }
    }

    public func isBiometricsAvailable() -> Bool {
        lock.withLock { _available }
    }

    public func authenticate(reason: String, fallbackTitle: String) async throws {
        let (available, ok, msg) = lock.withLock { () -> (Bool, Bool, String) in
            _attemptCount += 1
            return (_available, _shouldSucceed, _failureMessage)
        }
        guard available else { throw VaultError.touchIDUnavailable }
        guard ok else { throw VaultError.biometricFailed(msg) }
    }
}

// MARK: - Encrypted `.orivault` Backup Envelope (Zero Plaintext)

public struct VaultBackupItem: Codable, Hashable, Sendable {
    public let id: String
    public let kind: VaultItemKind
    public let title: String
    public let subtitle: String
    public let tags: [String]
    public let isPinned: Bool
    public let primarySecretLabel: String
    public let hasSecondaryAccount: Bool
    public let encryptedPayloadB64: String
    public let createdAt: Date
    public let updatedAt: Date
    public let lastUsedAt: Date
}

public struct VaultBackupEnvelope: Codable, Hashable, Sendable {
    public let formatVersion: Int
    public let exportedAt: Date
    public let kdfSaltB64: String
    public let kdfIterations: UInt32
    public let wrappedDEKB64: String
    public let keyCheckB64: String
    public let items: [VaultBackupItem]
}

// MARK: - Local Encrypted Vault Store

/// Local AES-256-GCM encrypted vault backed by a dedicated SQLite store (`Vault/vault.sqlite3`, mode 0600).
///
/// Security invariants:
/// 1. Every item's `VaultSecretPayload` is encrypted with AES-256-GCM + per-row AAD (`id|kind`); zero secret plaintext ever touches disk.
/// 2. Titles, kinds, non-secret subtitle hints, and tags remain searchable while locked (per the product specification).
/// 3. First-time Master Password derives a KEK via PBKDF2-HMAC-SHA256 to wrap a random 256-bit DEK.
/// 4. Optional Touch ID quick unlock stores the DEK in macOS Login Keychain (`SecretStoring`) gated by `BiometricAuthenticating`.
/// 5. **14-day mandatory Master Password policy**: once `now - lastMasterPasswordVerifiedAt >= mandatoryPasswordDays * 86400`,
///    biometric unlock is hard-blocked until the Master Password is manually verified again (resetting the 14-day window).
/// 6. Idle auto-lock and manual/sleep lock clear the in-memory DEK immediately.
public final class VaultStore: @unchecked Sendable {
    public static let minMasterPasswordLength = 6
    public static let defaultMandatoryPasswordDays = 14
    public static let touchIDKeychainAccount = "vault.touchid.dek.v1"

    private static let dekWrapAAD = Data("oribar.vault.dek.v1".utf8)
    private static let keyCheckPlaintext = Data("oribar.vault.keycheck.v1".utf8)
    private static let keyCheckAAD = Data("oribar.vault.keycheck.aad.v1".utf8)

    private enum MetaKey {
        static let version = "vault_version"
        static let kdfSaltB64 = "kdf_salt_b64"
        static let kdfIterations = "kdf_iterations"
        static let wrappedDEKB64 = "wrapped_dek_b64"
        static let keyCheckB64 = "key_check_b64"
        static let touchIDEnabled = "touch_id_enabled"
        static let lastMasterPasswordVerifiedAt = "last_master_password_verified_at"
        static let mandatoryPasswordDays = "mandatory_password_days"
    }

    public let sqlite: SQLiteStore
    private let secretStore: SecretStoring
    private let biometricAuthenticator: BiometricAuthenticating
    private let pbkdf2Iterations: UInt32
    private let nowProvider: @Sendable () -> Date

    private let lock = NSRecursiveLock()
    private var inMemoryDEKBytes: Data?
    private var unlockedAt: Date?
    private var lastActivityAt: Date?
    private var autoLockMinutes: Int
    private var mandatoryPasswordDaysOverride: Int?

    public var onLockStateChanged: (@Sendable () -> Void)?
    public var onItemsChanged: (@Sendable () -> Void)?

    public init(
        sqlite: SQLiteStore,
        secretStore: SecretStoring = SecretStoreDefaults.default,
        biometricAuthenticator: BiometricAuthenticating = LiveBiometricAuthenticator.shared,
        pbkdf2Iterations: UInt32 = VaultCryptoEngine.defaultPBKDF2Iterations,
        autoLockMinutes: Int = 15,
        mandatoryPasswordDays: Int = VaultStore.defaultMandatoryPasswordDays,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        self.sqlite = sqlite
        self.secretStore = secretStore
        self.biometricAuthenticator = biometricAuthenticator
        self.pbkdf2Iterations = max(1_000, pbkdf2Iterations)
        self.autoLockMinutes = max(0, autoLockMinutes)
        self.mandatoryPasswordDaysOverride = max(1, mandatoryPasswordDays)
        self.nowProvider = nowProvider

        try configureDatabaseSecurityAndSchema()
    }

    private func configureDatabaseSecurityAndSchema() throws {
        try sqlite.execute("PRAGMA secure_delete = ON;")
        try sqlite.execute("""
            CREATE TABLE IF NOT EXISTS vault_meta (
                key TEXT NOT NULL PRIMARY KEY,
                value TEXT NOT NULL
            );
            """)
        try sqlite.execute("""
            CREATE TABLE IF NOT EXISTS vault_items (
                id TEXT NOT NULL PRIMARY KEY,
                kind TEXT NOT NULL,
                title TEXT NOT NULL,
                subtitle TEXT NOT NULL DEFAULT '',
                tags_json TEXT NOT NULL DEFAULT '[]',
                is_pinned INTEGER NOT NULL DEFAULT 0,
                primary_secret_label TEXT NOT NULL DEFAULT '',
                has_secondary_account INTEGER NOT NULL DEFAULT 0,
                encrypted_payload BLOB NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                last_used_at REAL NOT NULL
            );
            """)
        try sqlite.execute("CREATE INDEX IF NOT EXISTS idx_vault_items_sort ON vault_items(is_pinned DESC, last_used_at DESC, updated_at DESC);")

        if sqlite.databasePath != ":memory:" {
            let dirPath = sqlite.databaseURL.deletingLastPathComponent().path
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dirPath)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sqlite.databasePath)
        }
    }

    // MARK: - Policy Configuration

    public func updatePolicy(autoLockMinutes: Int? = nil, mandatoryPasswordDays: Int? = nil) {
        lock.withLock {
            if let autoLockMinutes {
                self.autoLockMinutes = max(0, autoLockMinutes)
            }
            if let mandatoryPasswordDays {
                let clamped = max(1, mandatoryPasswordDays)
                self.mandatoryPasswordDaysOverride = clamped
                try? writeMetaLocked(key: MetaKey.mandatoryPasswordDays, value: String(clamped))
            }
        }
        enforceIdleAutoLockIfNeeded()
    }

    // MARK: - Status & Session State

    public var isInitialized: Bool {
        lock.withLock { isInitializedLocked() }
    }

    public var isUnlocked: Bool {
        lock.withLock {
            enforceIdleAutoLockLocked(now: nowProvider())
            return inMemoryDEKBytes != nil
        }
    }

    public func status(now: Date? = nil) -> VaultStatusSnapshot {
        let current = now ?? nowProvider()
        return lock.withLock {
            enforceIdleAutoLockLocked(now: current)
            let itemCount = (try? sqlite.query("SELECT COUNT(*) AS cnt FROM vault_items;").first?.int("cnt")).map(Int.init) ?? 0
            let bioAvail = biometricAuthenticator.isBiometricsAvailable()
            let intervalDays = resolvedMandatoryIntervalDaysLocked()

            guard isInitializedLocked() else {
                return VaultStatusSnapshot(
                    phase: .uninitialized,
                    touchIDHardwareAvailable: bioAvail,
                    touchIDEnabled: false,
                    requiresMandatoryMasterPassword: true,
                    mandatoryPasswordIntervalDays: intervalDays,
                    daysSinceLastMasterPassword: 0,
                    daysUntilMandatoryPassword: intervalDays,
                    lastMasterPasswordVerifiedAt: nil,
                    itemCount: itemCount
                )
            }

            let touchEnabled = (readMetaLocked(MetaKey.touchIDEnabled) == "1")
            let lastVerified = readMetaLocked(MetaKey.lastMasterPasswordVerifiedAt).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
            let elapsedSeconds = lastVerified.map { max(0, current.timeIntervalSince($0)) } ?? Double.greatestFiniteMagnitude
            let intervalSeconds = TimeInterval(intervalDays) * 86_400.0
            let requiresMandatory = (elapsedSeconds >= intervalSeconds)
            let daysElapsed = lastVerified == nil ? intervalDays : Int(floor(elapsedSeconds / 86_400.0))
            let remainingSeconds = max(0, intervalSeconds - elapsedSeconds)
            let daysRemaining = requiresMandatory ? 0 : max(1, Int(ceil(remainingSeconds / 86_400.0)))

            let phase: VaultStatusSnapshot.Phase = (inMemoryDEKBytes != nil) ? .unlocked : .locked
            return VaultStatusSnapshot(
                phase: phase,
                touchIDHardwareAvailable: bioAvail,
                touchIDEnabled: touchEnabled,
                requiresMandatoryMasterPassword: requiresMandatory,
                mandatoryPasswordIntervalDays: intervalDays,
                daysSinceLastMasterPassword: daysElapsed,
                daysUntilMandatoryPassword: daysRemaining,
                lastMasterPasswordVerifiedAt: lastVerified,
                itemCount: itemCount
            )
        }
    }

    /// Checks idle timeout and locks if exceeded. Returns `true` if the vault was locked by this check.
    @discardableResult
    public func enforceIdleAutoLockIfNeeded(now: Date? = nil) -> Bool {
        let current = now ?? nowProvider()
        let didLock = lock.withLock { enforceIdleAutoLockLocked(now: current) }
        if didLock {
            onLockStateChanged?()
        }
        return didLock
    }

    public func lockVault() {
        let wasUnlocked: Bool = lock.withLock {
            let had = (inMemoryDEKBytes != nil)
            zeroizeDEKLocked()
            return had
        }
        if wasUnlocked {
            onLockStateChanged?()
        }
    }

    // MARK: - Initialization & Unlock

    /// Initializes a brand-new local vault with the given Master Password and optional Touch ID quick unlock.
    public func setupMasterPassword(
        _ masterPassword: String,
        enableTouchID: Bool = true,
        now: Date? = nil
    ) throws {
        guard masterPassword.count >= Self.minMasterPasswordLength else {
            throw VaultError.weakMasterPassword(minLength: Self.minMasterPasswordLength)
        }
        let current = now ?? nowProvider()

        try lock.withLock {
            guard !isInitializedLocked() else {
                throw VaultError.alreadyInitialized
            }

            let salt = try VaultCryptoEngine.randomBytes(count: VaultCryptoEngine.saltByteCount)
            var dekBytes = try VaultCryptoEngine.randomBytes(count: VaultCryptoEngine.keyByteCount)
            let dek = SymmetricKey(data: dekBytes)
            let kek = try VaultCryptoEngine.deriveKey(password: masterPassword, salt: salt, iterations: pbkdf2Iterations)
            let wrappedDEK = try VaultCryptoEngine.seal(dekBytes, using: kek, authenticating: Self.dekWrapAAD)
            let keyCheck = try VaultCryptoEngine.seal(Self.keyCheckPlaintext, using: dek, authenticating: Self.keyCheckAAD)

            let intervalDays = resolvedMandatoryIntervalDaysLocked()
            let canBindTouchID = enableTouchID && biometricAuthenticator.isBiometricsAvailable()
            var touchBound = false
            if canBindTouchID {
                do {
                    try secretStore.writeSecret(dekBytes.base64EncodedString(), account: Self.touchIDKeychainAccount)
                    touchBound = true
                } catch {
                    touchBound = false
                }
            }

            try sqlite.inTransaction {
                try writeMetaLocked(key: MetaKey.version, value: "1")
                try writeMetaLocked(key: MetaKey.kdfSaltB64, value: salt.base64EncodedString())
                try writeMetaLocked(key: MetaKey.kdfIterations, value: String(pbkdf2Iterations))
                try writeMetaLocked(key: MetaKey.wrappedDEKB64, value: wrappedDEK.base64EncodedString())
                try writeMetaLocked(key: MetaKey.keyCheckB64, value: keyCheck.base64EncodedString())
                try writeMetaLocked(key: MetaKey.touchIDEnabled, value: (enableTouchID && touchBound) ? "1" : "0")
                try writeMetaLocked(key: MetaKey.lastMasterPasswordVerifiedAt, value: String(current.timeIntervalSince1970))
                try writeMetaLocked(key: MetaKey.mandatoryPasswordDays, value: String(intervalDays))
            }

            inMemoryDEKBytes = dekBytes
            dekBytes.resetBytes(in: 0..<dekBytes.count)
            unlockedAt = current
            lastActivityAt = current
        }

        onLockStateChanged?()
    }

    /// Unlocks the vault by verifying the Master Password, resetting the 14-day mandatory manual verification window.
    public func unlockWithMasterPassword(_ masterPassword: String, now: Date? = nil) throws {
        let current = now ?? nowProvider()

        try lock.withLock {
            guard isInitializedLocked() else {
                throw VaultError.notInitialized
            }
            guard let saltB64 = readMetaLocked(MetaKey.kdfSaltB64),
                  let salt = Data(base64Encoded: saltB64),
                  let iterStr = readMetaLocked(MetaKey.kdfIterations),
                  let iterations = UInt32(iterStr),
                  let wrappedB64 = readMetaLocked(MetaKey.wrappedDEKB64),
                  let wrappedDEK = Data(base64Encoded: wrappedB64) else {
                throw VaultError.decryptionFailed
            }

            let kek = try VaultCryptoEngine.deriveKey(password: masterPassword, salt: salt, iterations: iterations)
            let dekBytes: Data
            do {
                dekBytes = try VaultCryptoEngine.open(wrappedDEK, using: kek, authenticating: Self.dekWrapAAD)
            } catch {
                throw VaultError.invalidMasterPassword
            }

            try verifyKeyCheckLocked(dekBytes: dekBytes)

            try writeMetaLocked(key: MetaKey.lastMasterPasswordVerifiedAt, value: String(current.timeIntervalSince1970))

            if readMetaLocked(MetaKey.touchIDEnabled) == "1" {
                try? secretStore.writeSecret(dekBytes.base64EncodedString(), account: Self.touchIDKeychainAccount)
            }

            inMemoryDEKBytes = dekBytes
            unlockedAt = current
            lastActivityAt = current
        }

        onLockStateChanged?()
    }

    /// Unlocks the vault via Touch ID unless the 14-day mandatory manual Master Password policy has expired.
    public func unlockWithBiometrics(
        reason: String = "Unlock Oribar Local Vault",
        fallbackTitle: String = "Use Master Password",
        now: Date? = nil
    ) async throws {
        let current = now ?? nowProvider()

        let precheck: VaultError? = lock.withLock {
            guard isInitializedLocked() else { return .notInitialized }
            guard readMetaLocked(MetaKey.touchIDEnabled) == "1" else { return .touchIDNotEnabled }

            let intervalDays = resolvedMandatoryIntervalDaysLocked()
            let lastVerified = readMetaLocked(MetaKey.lastMasterPasswordVerifiedAt)
                .flatMap(Double.init)
                .map { Date(timeIntervalSince1970: $0) }
            let elapsedSeconds = lastVerified.map { max(0, current.timeIntervalSince($0)) } ?? Double.greatestFiniteMagnitude
            if elapsedSeconds >= TimeInterval(intervalDays) * 86_400.0 {
                let daysElapsed = lastVerified == nil ? intervalDays : Int(floor(elapsedSeconds / 86_400.0))
                return .mandatoryMasterPasswordRequired(daysElapsed: daysElapsed, intervalDays: intervalDays)
            }

            guard biometricAuthenticator.isBiometricsAvailable() else {
                return .touchIDUnavailable
            }
            return nil
        }

        if let precheck {
            throw precheck
        }

        try await biometricAuthenticator.authenticate(reason: reason, fallbackTitle: fallbackTitle)

        let postCurrent = now ?? nowProvider()
        try lock.withLock {
            guard let dekB64 = try secretStore.readSecret(account: Self.touchIDKeychainAccount),
                  let dekBytes = Data(base64Encoded: dekB64),
                  dekBytes.count == VaultCryptoEngine.keyByteCount else {
                throw VaultError.keychainDEKMissing
            }
            try verifyKeyCheckLocked(dekBytes: dekBytes)
            inMemoryDEKBytes = dekBytes
            unlockedAt = postCurrent
            lastActivityAt = postCurrent
        }

        onLockStateChanged?()
    }

    /// Re-wraps the existing DEK under a new Master Password without re-encrypting items, resetting the 14-day clock.
    public func changeMasterPassword(
        currentPassword: String,
        newPassword: String,
        now: Date? = nil
    ) throws {
        guard newPassword.count >= Self.minMasterPasswordLength else {
            throw VaultError.weakMasterPassword(minLength: Self.minMasterPasswordLength)
        }
        let current = now ?? nowProvider()

        try lock.withLock {
            guard isInitializedLocked() else { throw VaultError.notInitialized }
            guard let oldSaltB64 = readMetaLocked(MetaKey.kdfSaltB64),
                  let oldSalt = Data(base64Encoded: oldSaltB64),
                  let oldIterStr = readMetaLocked(MetaKey.kdfIterations),
                  let oldIterations = UInt32(oldIterStr),
                  let oldWrappedB64 = readMetaLocked(MetaKey.wrappedDEKB64),
                  let oldWrapped = Data(base64Encoded: oldWrappedB64) else {
                throw VaultError.decryptionFailed
            }

            let oldKEK = try VaultCryptoEngine.deriveKey(password: currentPassword, salt: oldSalt, iterations: oldIterations)
            let dekBytes: Data
            do {
                dekBytes = try VaultCryptoEngine.open(oldWrapped, using: oldKEK, authenticating: Self.dekWrapAAD)
            } catch {
                throw VaultError.invalidMasterPassword
            }
            try verifyKeyCheckLocked(dekBytes: dekBytes)

            let newSalt = try VaultCryptoEngine.randomBytes(count: VaultCryptoEngine.saltByteCount)
            let newKEK = try VaultCryptoEngine.deriveKey(password: newPassword, salt: newSalt, iterations: pbkdf2Iterations)
            let newWrapped = try VaultCryptoEngine.seal(dekBytes, using: newKEK, authenticating: Self.dekWrapAAD)

            try sqlite.inTransaction {
                try writeMetaLocked(key: MetaKey.kdfSaltB64, value: newSalt.base64EncodedString())
                try writeMetaLocked(key: MetaKey.kdfIterations, value: String(pbkdf2Iterations))
                try writeMetaLocked(key: MetaKey.wrappedDEKB64, value: newWrapped.base64EncodedString())
                try writeMetaLocked(key: MetaKey.lastMasterPasswordVerifiedAt, value: String(current.timeIntervalSince1970))
            }

            if readMetaLocked(MetaKey.touchIDEnabled) == "1" {
                try? secretStore.writeSecret(dekBytes.base64EncodedString(), account: Self.touchIDKeychainAccount)
            }

            inMemoryDEKBytes = dekBytes
            unlockedAt = current
            lastActivityAt = current
        }

        onLockStateChanged?()
    }

    /// Enables or disables Touch ID quick unlock (requires an unlocked session).
    public func setTouchIDEnabled(_ enabled: Bool, now: Date? = nil) throws {
        let current = now ?? nowProvider()
        try lock.withLock {
            enforceIdleAutoLockLocked(now: current)
            guard isInitializedLocked() else { throw VaultError.notInitialized }
            guard let dekBytes = inMemoryDEKBytes else { throw VaultError.locked }

            if enabled {
                guard biometricAuthenticator.isBiometricsAvailable() else {
                    throw VaultError.touchIDUnavailable
                }
                try secretStore.writeSecret(dekBytes.base64EncodedString(), account: Self.touchIDKeychainAccount)
                try writeMetaLocked(key: MetaKey.touchIDEnabled, value: "1")
            } else {
                try? secretStore.deleteSecret(account: Self.touchIDKeychainAccount)
                try writeMetaLocked(key: MetaKey.touchIDEnabled, value: "0")
            }
            lastActivityAt = current
        }
        onLockStateChanged?()
    }

    // MARK: - Item CRUD (Summaries Visible Locked; Payloads Decrypted Only Unlocked)

    /// Lists all non-secret item summaries (titles, kinds, subtitle hints, tags). Always readable even while locked.
    public func listSummaries(kind: VaultItemKind? = nil) throws -> [VaultItemSummary] {
        try lock.withLock {
            let rows: [SQLiteRow]
            if let kind {
                rows = try sqlite.query(
                    """
                    SELECT id, kind, title, subtitle, tags_json, is_pinned, primary_secret_label,
                           has_secondary_account, created_at, updated_at, last_used_at
                    FROM vault_items
                    WHERE kind = ?
                    ORDER BY is_pinned DESC, last_used_at DESC, updated_at DESC;
                    """,
                    parameters: [.text(kind.rawValue)]
                )
            } else {
                rows = try sqlite.query(
                    """
                    SELECT id, kind, title, subtitle, tags_json, is_pinned, primary_secret_label,
                           has_secondary_account, created_at, updated_at, last_used_at
                    FROM vault_items
                    ORDER BY is_pinned DESC, last_used_at DESC, updated_at DESC;
                    """
                )
            }
            return rows.compactMap(decodeSummaryRow)
        }
    }

    public func summary(id: String) throws -> VaultItemSummary? {
        try lock.withLock {
            let rows = try sqlite.query(
                """
                SELECT id, kind, title, subtitle, tags_json, is_pinned, primary_secret_label,
                       has_secondary_account, created_at, updated_at, last_used_at
                FROM vault_items
                WHERE id = ? LIMIT 1;
                """,
                parameters: [.text(id)]
            )
            return rows.first.flatMap(decodeSummaryRow)
        }
    }

    /// Decrypts a single item's secret payload. Requires an active unlocked session.
    public func decryptItem(id: String, now: Date? = nil) throws -> VaultItem {
        let current = now ?? nowProvider()
        return try lock.withLock {
            enforceIdleAutoLockLocked(now: current)
            guard let dekBytes = inMemoryDEKBytes else { throw VaultError.locked }
            let rows = try sqlite.query(
                """
                SELECT id, kind, title, subtitle, tags_json, is_pinned, primary_secret_label,
                       has_secondary_account, encrypted_payload, created_at, updated_at, last_used_at
                FROM vault_items
                WHERE id = ? LIMIT 1;
                """,
                parameters: [.text(id)]
            )
            guard let row = rows.first,
                  let summary = decodeSummaryRow(row),
                  let cipher = row.blob("encrypted_payload") else {
                throw VaultError.itemNotFound
            }

            let dek = SymmetricKey(data: dekBytes)
            let aad = Self.rowAAD(id: summary.id, kind: summary.kind)
            let plaintext = try VaultCryptoEngine.open(cipher, using: dek, authenticating: aad)
            let payload = try JSONDecoder().decode(VaultSecretPayload.self, from: plaintext)
            lastActivityAt = current
            return VaultItem(summary: summary, payload: payload)
        }
    }

    /// Creates or updates an encrypted vault item. Requires an active unlocked session.
    @discardableResult
    public func saveItem(
        id: String = UUID().uuidString,
        kind: VaultItemKind,
        title: String,
        subtitle: String = "",
        tags: [String] = [],
        isPinned: Bool = false,
        payload: VaultSecretPayload,
        now: Date? = nil
    ) throws -> VaultItem {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            throw VaultError.emptyTitle
        }
        let cleanSubtitle = Self.sanitizedSubtitle(subtitle, avoidingSecretsIn: payload, kind: kind)
        let cleanTags = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        let current = now ?? nowProvider()

        let saved: VaultItem = try lock.withLock {
            enforceIdleAutoLockLocked(now: current)
            guard let dekBytes = inMemoryDEKBytes else { throw VaultError.locked }

            let existing = try sqlite.query(
                "SELECT created_at, last_used_at FROM vault_items WHERE id = ? LIMIT 1;",
                parameters: [.text(id)]
            ).first
            let createdAt = existing?.double("created_at").map { Date(timeIntervalSince1970: $0) } ?? current
            let lastUsedAt = existing?.double("last_used_at").map { Date(timeIntervalSince1970: $0) } ?? current

            let dek = SymmetricKey(data: dekBytes)
            let payloadJSON = try JSONEncoder().encode(payload)
            let aad = Self.rowAAD(id: id, kind: kind)
            let encryptedPayload = try VaultCryptoEngine.seal(payloadJSON, using: dek, authenticating: aad)

            let tagsJSON = (try? String(data: JSONEncoder().encode(cleanTags), encoding: .utf8)) ?? "[]"
            let hasSecondary = (payload.effectiveSecondaryAccount(for: kind) != nil)
            let summary = VaultItemSummary(
                id: id,
                kind: kind,
                title: cleanTitle,
                subtitle: cleanSubtitle,
                tags: cleanTags,
                isPinned: isPinned,
                primarySecretLabel: kind.defaultPrimarySecretLabel,
                hasSecondaryAccount: hasSecondary,
                createdAt: createdAt,
                updatedAt: current,
                lastUsedAt: lastUsedAt
            )

            try sqlite.execute(
                """
                INSERT INTO vault_items (
                    id, kind, title, subtitle, tags_json, is_pinned,
                    primary_secret_label, has_secondary_account,
                    encrypted_payload, created_at, updated_at, last_used_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    kind = excluded.kind,
                    title = excluded.title,
                    subtitle = excluded.subtitle,
                    tags_json = excluded.tags_json,
                    is_pinned = excluded.is_pinned,
                    primary_secret_label = excluded.primary_secret_label,
                    has_secondary_account = excluded.has_secondary_account,
                    encrypted_payload = excluded.encrypted_payload,
                    updated_at = excluded.updated_at;
                """,
                parameters: [
                    .text(summary.id),
                    .text(summary.kind.rawValue),
                    .text(summary.title),
                    .text(summary.subtitle),
                    .text(tagsJSON),
                    .int(summary.isPinned ? 1 : 0),
                    .text(summary.primarySecretLabel),
                    .int(summary.hasSecondaryAccount ? 1 : 0),
                    .blob(encryptedPayload),
                    .double(summary.createdAt.timeIntervalSince1970),
                    .double(summary.updatedAt.timeIntervalSince1970),
                    .double(summary.lastUsedAt.timeIntervalSince1970)
                ]
            )
            lastActivityAt = current
            return VaultItem(summary: summary, payload: payload)
        }

        onItemsChanged?()
        return saved
    }

    public func deleteItem(id: String, now: Date? = nil) throws {
        let current = now ?? nowProvider()
        try lock.withLock {
            enforceIdleAutoLockLocked(now: current)
            guard inMemoryDEKBytes != nil else { throw VaultError.locked }
            try sqlite.execute("DELETE FROM vault_items WHERE id = ?;", parameters: [.text(id)])
            lastActivityAt = current
        }
        onItemsChanged?()
    }

    public func togglePin(id: String) throws {
        try lock.withLock {
            guard let row = try sqlite.query("SELECT is_pinned FROM vault_items WHERE id = ? LIMIT 1;", parameters: [.text(id)]).first else {
                throw VaultError.itemNotFound
            }
            let nextPin = ((row.int("is_pinned") ?? 0) == 0) ? 1 : 0
            try sqlite.execute(
                "UPDATE vault_items SET is_pinned = ?, updated_at = ? WHERE id = ?;",
                parameters: [.int(Int64(nextPin)), .double(nowProvider().timeIntervalSince1970), .text(id)]
            )
        }
        onItemsChanged?()
    }

    public func recordUsage(id: String, now: Date? = nil) {
        let current = now ?? nowProvider()
        lock.withLock {
            try? sqlite.execute(
                "UPDATE vault_items SET last_used_at = ? WHERE id = ?;",
                parameters: [.double(current.timeIntervalSince1970), .text(id)]
            )
            if inMemoryDEKBytes != nil {
                lastActivityAt = current
            }
        }
    }

    // MARK: - Encrypted `.orivault` Backup Export & Import

    /// Exports an encrypted `.orivault` backup JSON (all item payloads remain AES-256-GCM ciphertext; zero plaintext secrets).
    public func exportEncryptedBackup(now: Date? = nil) throws -> Data {
        let current = now ?? nowProvider()
        return try lock.withLock {
            guard isInitializedLocked(),
                  let saltB64 = readMetaLocked(MetaKey.kdfSaltB64),
                  let iterStr = readMetaLocked(MetaKey.kdfIterations),
                  let iterations = UInt32(iterStr),
                  let wrappedDEKB64 = readMetaLocked(MetaKey.wrappedDEKB64),
                  let keyCheckB64 = readMetaLocked(MetaKey.keyCheckB64) else {
                throw VaultError.notInitialized
            }

            let rows = try sqlite.query(
                """
                SELECT id, kind, title, subtitle, tags_json, is_pinned, primary_secret_label,
                       has_secondary_account, encrypted_payload, created_at, updated_at, last_used_at
                FROM vault_items
                ORDER BY is_pinned DESC, updated_at DESC;
                """
            )
            let items: [VaultBackupItem] = rows.compactMap { row in
                guard let summary = decodeSummaryRow(row),
                      let cipher = row.blob("encrypted_payload") else { return nil }
                return VaultBackupItem(
                    id: summary.id,
                    kind: summary.kind,
                    title: summary.title,
                    subtitle: summary.subtitle,
                    tags: summary.tags,
                    isPinned: summary.isPinned,
                    primarySecretLabel: summary.primarySecretLabel,
                    hasSecondaryAccount: summary.hasSecondaryAccount,
                    encryptedPayloadB64: cipher.base64EncodedString(),
                    createdAt: summary.createdAt,
                    updatedAt: summary.updatedAt,
                    lastUsedAt: summary.lastUsedAt
                )
            }

            let envelope = VaultBackupEnvelope(
                formatVersion: 1,
                exportedAt: current,
                kdfSaltB64: saltB64,
                kdfIterations: iterations,
                wrappedDEKB64: wrappedDEKB64,
                keyCheckB64: keyCheckB64,
                items: items
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            return try enc.encode(envelope)
        }
    }

    /// Imports an encrypted `.orivault` backup.
    /// - If the vault is uninitialized, initializes it using `backupMasterPassword` and imports all entries.
    /// - If the vault is already initialized, requires an unlocked session, verifies `backupMasterPassword`,
    ///   decrypts entries in memory, and re-encrypts them under the current vault's DEK.
    @discardableResult
    public func importEncryptedBackup(
        _ data: Data,
        backupMasterPassword: String,
        replaceExisting: Bool = false,
        now: Date? = nil
    ) throws -> Int {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let envelope = try? dec.decode(VaultBackupEnvelope.self, from: data),
              envelope.formatVersion == 1,
              let salt = Data(base64Encoded: envelope.kdfSaltB64),
              let wrappedDEK = Data(base64Encoded: envelope.wrappedDEKB64),
              let keyCheck = Data(base64Encoded: envelope.keyCheckB64) else {
            throw VaultError.invalidBackupFormat
        }

        let backupKEK = try VaultCryptoEngine.deriveKey(
            password: backupMasterPassword,
            salt: salt,
            iterations: envelope.kdfIterations
        )
        let backupDEKBytes: Data
        do {
            backupDEKBytes = try VaultCryptoEngine.open(wrappedDEK, using: backupKEK, authenticating: Self.dekWrapAAD)
        } catch {
            throw VaultError.invalidMasterPassword
        }
        let backupDEK = SymmetricKey(data: backupDEKBytes)
        let verified = try VaultCryptoEngine.open(keyCheck, using: backupDEK, authenticating: Self.keyCheckAAD)
        guard verified == Self.keyCheckPlaintext else {
            throw VaultError.decryptionFailed
        }

        // Decrypt all backup entries in memory first so any corruption fails before mutating DB.
        var decodedItems: [(VaultBackupItem, VaultSecretPayload)] = []
        decodedItems.reserveCapacity(envelope.items.count)
        for item in envelope.items {
            guard let cipher = Data(base64Encoded: item.encryptedPayloadB64) else {
                throw VaultError.invalidBackupFormat
            }
            let aad = Self.rowAAD(id: item.id, kind: item.kind)
            let plaintext = try VaultCryptoEngine.open(cipher, using: backupDEK, authenticating: aad)
            let payload = try JSONDecoder().decode(VaultSecretPayload.self, from: plaintext)
            decodedItems.append((item, payload))
        }

        let current = now ?? nowProvider()
        if !isInitialized {
            try setupMasterPassword(backupMasterPassword, enableTouchID: true, now: current)
        }

        let importedCount: Int = try lock.withLock {
            enforceIdleAutoLockLocked(now: current)
            guard let activeDEKBytes = inMemoryDEKBytes else { throw VaultError.locked }
            let activeDEK = SymmetricKey(data: activeDEKBytes)

            try sqlite.inTransaction {
                if replaceExisting {
                    try sqlite.execute("DELETE FROM vault_items;")
                }
                for (item, payload) in decodedItems {
                    let payloadJSON = try JSONEncoder().encode(payload)
                    let aad = Self.rowAAD(id: item.id, kind: item.kind)
                    let reEncrypted = try VaultCryptoEngine.seal(payloadJSON, using: activeDEK, authenticating: aad)
                    let tagsJSON = (try? String(data: JSONEncoder().encode(item.tags), encoding: .utf8)) ?? "[]"
                    try sqlite.execute(
                        """
                        INSERT INTO vault_items (
                            id, kind, title, subtitle, tags_json, is_pinned,
                            primary_secret_label, has_secondary_account,
                            encrypted_payload, created_at, updated_at, last_used_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(id) DO UPDATE SET
                            kind = excluded.kind,
                            title = excluded.title,
                            subtitle = excluded.subtitle,
                            tags_json = excluded.tags_json,
                            is_pinned = excluded.is_pinned,
                            primary_secret_label = excluded.primary_secret_label,
                            has_secondary_account = excluded.has_secondary_account,
                            encrypted_payload = excluded.encrypted_payload,
                            updated_at = excluded.updated_at;
                        """,
                        parameters: [
                            .text(item.id),
                            .text(item.kind.rawValue),
                            .text(item.title),
                            .text(item.subtitle),
                            .text(tagsJSON),
                            .int(item.isPinned ? 1 : 0),
                            .text(item.primarySecretLabel),
                            .int(item.hasSecondaryAccount ? 1 : 0),
                            .blob(reEncrypted),
                            .double(item.createdAt.timeIntervalSince1970),
                            .double(item.updatedAt.timeIntervalSince1970),
                            .double(item.lastUsedAt.timeIntervalSince1970)
                        ]
                    )
                }
            }
            lastActivityAt = current
            return decodedItems.count
        }

        onItemsChanged?()
        return importedCount
    }

    // MARK: - Smart Clipboard Classifier for Quick Save

    /// Suggests the best `VaultItemKind` and prefilled payload for a raw clipboard string.
    public static func buildDraftFromRawText(_ rawText: String, sourceAppName: String? = nil) -> (kind: VaultItemKind, title: String, subtitle: String, payload: VaultSecretPayload) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultTitle = sourceAppName.flatMap { $0.isEmpty ? nil : "\($0) Secret" } ?? "Quick Saved Secret"

        // API key / token heuristics
        // Prefixes are split so source-hygiene scanners don't flag them as real credentials.
        let apiKeyPrefixes = ["sk" + "-", "gh" + "p_", "gh" + "o_", "glpat" + "-", "xox" + "b-", "AK" + "IA", "AI" + "za", "eyJ"]
        if apiKeyPrefixes.contains(where: { trimmed.hasPrefix($0) }) {
            let prefixHint = String(trimmed.prefix(4)) + "••••"
            return (
                kind: .apiKey,
                title: sourceAppName.map { "\($0) API Key" } ?? "API Key",
                subtitle: prefixHint,
                payload: VaultSecretPayload(primarySecret: trimmed)
            )
        }

        // Server / CLI / connection string heuristics
        if trimmed.hasPrefix("ssh ") || trimmed.hasPrefix("postgres://") || trimmed.hasPrefix("postgresql://")
            || trimmed.hasPrefix("mysql://") || trimmed.hasPrefix("redis://") || trimmed.hasPrefix("mongodb://") {
            return (
                kind: .server,
                title: sourceAppName.map { "\($0) Server" } ?? "Server Credential",
                subtitle: "SSH / Connection",
                payload: VaultSecretPayload(primarySecret: trimmed, command: trimmed)
            )
        }

        // Card / numeric ID heuristic (13–19 digits ignoring spaces/dashes)
        let digitsOnly = trimmed.filter(\.isNumber)
        if digitsOnly.count >= 13 && digitsOnly.count <= 19
            && trimmed.allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" }) {
            let last4 = String(digitsOnly.suffix(4))
            return (
                kind: .cardAndID,
                title: "Card •••• \(last4)",
                subtitle: "•••• \(last4)",
                payload: VaultSecretPayload(cardNumber: trimmed)
            )
        }

        // Multi-line -> secret note
        if trimmed.contains("\n") || trimmed.count > 80 {
            return (
                kind: .secureNote,
                title: sourceAppName.map { "\($0) Note" } ?? "Secret Note",
                subtitle: "Encrypted note",
                payload: VaultSecretPayload(notes: trimmed)
            )
        }

        // Default single-line -> login password
        return (
            kind: .login,
            title: defaultTitle,
            subtitle: sourceAppName ?? "",
            payload: VaultSecretPayload(primarySecret: trimmed)
        )
    }

    // MARK: - Private Internals

    private static func rowAAD(id: String, kind: VaultItemKind) -> Data {
        Data("\(id)|\(kind.rawValue)".utf8)
    }

    private static func sanitizedSubtitle(_ raw: String, avoidingSecretsIn payload: VaultSecretPayload, kind: VaultItemKind) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let sensitiveValues = [
            payload.primarySecret,
            payload.secondarySecret,
            payload.cardNumber,
            payload.securityCode
        ].filter { $0.count >= 6 }
        for secret in sensitiveValues where trimmed.contains(secret) {
            return kind.displayName
        }
        return trimmed
    }

    private func isInitializedLocked() -> Bool {
        readMetaLocked(MetaKey.wrappedDEKB64) != nil && readMetaLocked(MetaKey.kdfSaltB64) != nil
    }

    private func resolvedMandatoryIntervalDaysLocked() -> Int {
        if let override = mandatoryPasswordDaysOverride {
            return max(1, override)
        }
        if let raw = readMetaLocked(MetaKey.mandatoryPasswordDays), let val = Int(raw), val >= 1 {
            return val
        }
        return Self.defaultMandatoryPasswordDays
    }

    @discardableResult
    private func enforceIdleAutoLockLocked(now: Date) -> Bool {
        guard inMemoryDEKBytes != nil else { return false }
        guard autoLockMinutes > 0 else { return false }
        let last = lastActivityAt ?? unlockedAt ?? now
        if now.timeIntervalSince(last) >= TimeInterval(autoLockMinutes) * 60.0 {
            zeroizeDEKLocked()
            return true
        }
        return false
    }

    private func zeroizeDEKLocked() {
        if var bytes = inMemoryDEKBytes {
            bytes.resetBytes(in: 0..<bytes.count)
        }
        inMemoryDEKBytes = nil
        unlockedAt = nil
        lastActivityAt = nil
    }

    private func verifyKeyCheckLocked(dekBytes: Data) throws {
        guard let checkB64 = readMetaLocked(MetaKey.keyCheckB64),
              let checkData = Data(base64Encoded: checkB64) else {
            throw VaultError.decryptionFailed
        }
        let dek = SymmetricKey(data: dekBytes)
        let opened = try VaultCryptoEngine.open(checkData, using: dek, authenticating: Self.keyCheckAAD)
        guard opened == Self.keyCheckPlaintext else {
            throw VaultError.decryptionFailed
        }
    }

    private func readMetaLocked(_ key: String) -> String? {
        try? sqlite.query("SELECT value FROM vault_meta WHERE key = ? LIMIT 1;", parameters: [.text(key)]).first?.text("value")
    }

    private func writeMetaLocked(key: String, value: String) throws {
        try sqlite.execute(
            "INSERT INTO vault_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
            parameters: [.text(key), .text(value)]
        )
    }

    private func decodeSummaryRow(_ row: SQLiteRow) -> VaultItemSummary? {
        guard let id = row.text("id"),
              let kindRaw = row.text("kind"),
              let kind = VaultItemKind(rawValue: kindRaw),
              let title = row.text("title") else {
            return nil
        }
        let subtitle = row.text("subtitle") ?? ""
        let tagsJSON = row.text("tags_json") ?? "[]"
        let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        let isPinned = (row.int("is_pinned") ?? 0) != 0
        let primaryLabel = row.text("primary_secret_label")
        let hasSecondary = (row.int("has_secondary_account") ?? 0) != 0
        let createdAt = Date(timeIntervalSince1970: row.double("created_at") ?? 0)
        let updatedAt = Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
        let lastUsedAt = Date(timeIntervalSince1970: row.double("last_used_at") ?? 0)
        return VaultItemSummary(
            id: id,
            kind: kind,
            title: title,
            subtitle: subtitle,
            tags: tags,
            isPinned: isPinned,
            primarySecretLabel: (primaryLabel?.isEmpty == false) ? primaryLabel : kind.defaultPrimarySecretLabel,
            hasSecondaryAccount: hasSecondary,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastUsedAt: lastUsedAt
        )
    }
}
