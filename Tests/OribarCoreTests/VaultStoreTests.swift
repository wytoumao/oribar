import Foundation
import Testing
@testable import OribarCore

@Suite("Local Encrypted Vault Core Tests")
struct VaultStoreTests {
    private final class MutableClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date

        init(_ start: Date) {
            self.current = start
        }

        var now: Date {
            lock.withLock { current }
        }

        func advance(seconds: TimeInterval) {
            lock.withLock { current = current.addingTimeInterval(seconds) }
        }

        func advance(days: Double) {
            advance(seconds: days * 86_400.0)
        }
    }

    @Test func aesGCMSealOpenAADTamperAndPasswordGenerator() throws {
        let salt = try VaultCryptoEngine.randomBytes(count: 32)
        let key1 = try VaultCryptoEngine.deriveKey(password: "AlphaPass!2026", salt: salt, iterations: 5_000)
        let key2 = try VaultCryptoEngine.deriveKey(password: "WrongPass!2026", salt: salt, iterations: 5_000)

        let plaintext = Data("top-secret-local-vault-payload".utf8)
        let aad = Data("row-1|login".utf8)
        let wrongAAD = Data("row-2|login".utf8)

        let sealed = try VaultCryptoEngine.seal(plaintext, using: key1, authenticating: aad)
        #expect(sealed != plaintext)

        let opened = try VaultCryptoEngine.open(sealed, using: key1, authenticating: aad)
        #expect(opened == plaintext)

        #expect(throws: VaultError.decryptionFailed) {
            _ = try VaultCryptoEngine.open(sealed, using: key2, authenticating: aad)
        }
        #expect(throws: VaultError.decryptionFailed) {
            _ = try VaultCryptoEngine.open(sealed, using: key1, authenticating: wrongAAD)
        }

        var tampered = sealed
        tampered[tampered.count - 1] ^= 0xFF
        #expect(throws: VaultError.decryptionFailed) {
            _ = try VaultCryptoEngine.open(tampered, using: key1, authenticating: aad)
        }

        let generated = VaultCryptoEngine.generatePassword(length: 24)
        #expect(generated.count == 24)
        #expect(VaultCryptoEngine.passwordStrengthScore(generated) >= 3)
        #expect(VaultCryptoEngine.passwordStrengthScore("12345") <= 1)
    }

    @Test func allFiveSupportedKindsPresentAndNo2FAOrTOTP() {
        #expect(VaultItemKind.allCases == [.login, .apiKey, .server, .secureNote, .cardAndID])
        for kind in VaultItemKind.allCases {
            #expect(!kind.rawValue.lowercased().contains("totp"))
            #expect(!kind.rawValue.lowercased().contains("2fa"))
        }
    }

    @Test func diskSQLiteHasZeroPlaintextSecretsWhileTitlesRemainVisibleWhenLocked() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-vault-disk-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("Vault/vault.sqlite3")
        let sqlite = try SQLiteStore(url: dbURL)
        let secretStore = InMemorySecretStore()
        let stubBio = StubBiometricAuthenticator(available: true, shouldSucceed: true)
        let vault = try VaultStore(
            sqlite: sqlite,
            secretStore: secretStore,
            biometricAuthenticator: stubBio,
            pbkdf2Iterations: 5_000
        )

        try vault.setupMasterPassword("DemoVaultPass#2026", enableTouchID: true)

        let loginSecret = "LoginSecret_UniqueMarker_98127"
        let apiSecret = "ApiToken_UniqueMarker_554433"
        let serverPass = "ServerRootPass_UniqueMarker_77221"
        let noteBody = "PrivateRecoveryMemo_UniqueMarker_66334"
        let cardNum = "4532998877665544"
        let customSecret = "CustomFieldSecret_UniqueMarker_11998"

        try vault.saveItem(
            kind: .login,
            title: "GitHub Personal",
            subtitle: "github.com",
            tags: ["dev", "code"],
            payload: VaultSecretPayload(username: "alex@example.com", primarySecret: loginSecret, url: "https://github.com")
        )
        try vault.saveItem(
            kind: .apiKey,
            title: "DeepSeek Prod Key",
            subtitle: "api.deepseek.com",
            tags: ["ai"],
            payload: VaultSecretPayload(username: "prod", primarySecret: apiSecret)
        )
        try vault.saveItem(
            kind: .server,
            title: "US-West Dev Server",
            subtitle: "root@dev-west",
            tags: ["ops"],
            payload: VaultSecretPayload(username: "root", primarySecret: serverPass, host: "198.51.100.10", port: "22", command: "ssh root@198.51.100.10")
        )
        try vault.saveItem(
            kind: .secureNote,
            title: "Private Memo",
            subtitle: "Local only",
            payload: VaultSecretPayload(notes: noteBody)
        )
        try vault.saveItem(
            kind: .cardAndID,
            title: "Bank Card Memo",
            subtitle: "•••• 5544",
            payload: VaultSecretPayload(
                cardHolder: "ALEX CHEN",
                cardNumber: cardNum,
                expiry: "12/29",
                securityCode: "889",
                customFields: [VaultCustomField(label: "PIN", value: customSecret, isSecret: true)]
            )
        )

        // Lock vault and force WAL checkpoint so all pages are flushed to disk
        vault.lockVault()
        _ = try? sqlite.query("PRAGMA wal_checkpoint(TRUNCATE);")

        // Verify 0600 permissions on vault database file
        let attrs = try FileManager.default.attributesOfItem(atPath: dbURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        // Inspect raw bytes of vault.sqlite3 (+ wal/shm if present): ZERO secret plaintext allowed!
        var rawDiskBytes = Data()
        for suffix in ["", "-wal", "-shm"] {
            let p = dbURL.path + suffix
            if let data = try? Data(contentsOf: URL(fileURLWithPath: p)) {
                rawDiskBytes.append(data)
            }
        }
        for secret in [loginSecret, apiSecret, serverPass, noteBody, cardNum, customSecret] {
            #expect(rawDiskBytes.range(of: Data(secret.utf8)) == nil)
        }

        // While locked, titles & summaries remain visible & searchable (Product Decision #2)
        let summaries = try vault.listSummaries()
        #expect(summaries.count == 5)
        #expect(summaries.contains(where: { $0.title == "GitHub Personal" }))
        #expect(summaries.contains(where: { $0.title == "DeepSeek Prod Key" }))
        #expect(summaries.contains(where: { $0.title == "Bank Card Memo" }))

        // Decryption MUST fail while locked
        let firstID = try #require(summaries.first?.id)
        #expect(throws: VaultError.locked) {
            _ = try vault.decryptItem(id: firstID)
        }
    }

    @Test func fourteenDayMandatoryMasterPasswordPolicyBlocksTouchIDAndResetsOnManualUnlock() async throws {
        let startDate = Date(timeIntervalSince1970: 1_797_000_000)
        let clock = MutableClock(startDate)
        let sqlite = try SQLiteStore.inMemory()
        let secretStore = InMemorySecretStore()
        let stubBio = StubBiometricAuthenticator(available: true, shouldSucceed: true)

        let vault = try VaultStore(
            sqlite: sqlite,
            secretStore: secretStore,
            biometricAuthenticator: stubBio,
            pbkdf2Iterations: 5_000,
            autoLockMinutes: 15,
            mandatoryPasswordDays: 14,
            nowProvider: { clock.now }
        )

        // Day 0: Setup with Master Password + Touch ID
        try vault.setupMasterPassword("MasterPass_14Day!", enableTouchID: true)
        let saved = try vault.saveItem(
            kind: .login,
            title: "Test Account",
            payload: VaultSecretPayload(username: "alex.demo", primarySecret: "SecretVal_14d")
        )
        vault.lockVault()

        // Day 13.9: Touch ID MUST still work
        clock.advance(seconds: 13.0 * 86_400.0 + 82_800.0)
        let day13Status = vault.status()
        #expect(day13Status.phase == .locked)
        #expect(!day13Status.requiresMandatoryMasterPassword)
        #expect(day13Status.canUseTouchIDNow)
        #expect(day13Status.daysUntilMandatoryPassword == 1)

        try await vault.unlockWithBiometrics()
        #expect(stubBio.attemptCount == 1)
        #expect(try vault.decryptItem(id: saved.id).payload.primarySecret == "SecretVal_14d")
        vault.lockVault()

        // Day 14.0+: Touch ID MUST be hard-blocked BEFORE invoking biometric prompt!
        clock.advance(seconds: 4_000.0) // now > 14.0 days since Day 0
        let day14Status = vault.status()
        #expect(day14Status.requiresMandatoryMasterPassword)
        #expect(!day14Status.canUseTouchIDNow)
        #expect(day14Status.daysUntilMandatoryPassword == 0)

        var caughtMandatoryError = false
        do {
            try await vault.unlockWithBiometrics()
        } catch let err as VaultError {
            if case .mandatoryMasterPasswordRequired(let elapsed, let interval) = err {
                caughtMandatoryError = (elapsed >= 14 && interval == 14)
            }
        }
        #expect(caughtMandatoryError)
        #expect(stubBio.attemptCount == 1) // Biometric prompt was NOT invoked!
        #expect(!vault.isUnlocked)

        // Manual Master Password entry on Day 14 unlocks & resets the 14-day timer!
        try vault.unlockWithMasterPassword("MasterPass_14Day!")
        #expect(vault.isUnlocked)
        let afterManualStatus = vault.status()
        #expect(!afterManualStatus.requiresMandatoryMasterPassword)
        #expect(afterManualStatus.daysUntilMandatoryPassword == 14)
        vault.lockVault()

        // Day 20 (6 days after manual verify): Touch ID works again
        clock.advance(days: 6)
        #expect(vault.status().canUseTouchIDNow)
        try await vault.unlockWithBiometrics()
        #expect(stubBio.attemptCount == 2)
        vault.lockVault()

        // Day 28 (14 days after Day 14 manual verify): Touch ID blocked again
        clock.advance(days: 8)
        #expect(vault.status().requiresMandatoryMasterPassword)
        #expect(!vault.status().canUseTouchIDNow)
    }

    @Test func idleAutoLockMasterPasswordChangeAndTouchIDToggle() async throws {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_800_000_000))
        let sqlite = try SQLiteStore.inMemory()
        let secretStore = InMemorySecretStore()
        let stubBio = StubBiometricAuthenticator(available: true, shouldSucceed: true)
        let vault = try VaultStore(
            sqlite: sqlite,
            secretStore: secretStore,
            biometricAuthenticator: stubBio,
            pbkdf2Iterations: 5_000,
            autoLockMinutes: 5,
            nowProvider: { clock.now }
        )

        try vault.setupMasterPassword("InitialPass#1", enableTouchID: true)
        let entry = try vault.saveItem(
            kind: .apiKey,
            title: "My Service",
            payload: VaultSecretPayload(primarySecret: "TokenXYZ_9988")
        )

        // Advance 6 minutes -> idle auto-lock kicks in
        clock.advance(seconds: 360)
        #expect(!vault.isUnlocked)
        #expect(throws: VaultError.locked) {
            _ = try vault.decryptItem(id: entry.id)
        }

        // Wrong master password rejected
        #expect(throws: VaultError.invalidMasterPassword) {
            try vault.unlockWithMasterPassword("WrongPass#9")
        }

        // Change master password re-wraps DEK without losing entries
        try vault.changeMasterPassword(currentPassword: "InitialPass#1", newPassword: "RotatedPass#2")
        vault.lockVault()
        #expect(throws: VaultError.invalidMasterPassword) {
            try vault.unlockWithMasterPassword("InitialPass#1")
        }
        try vault.unlockWithMasterPassword("RotatedPass#2")
        #expect(try vault.decryptItem(id: entry.id).payload.primarySecret == "TokenXYZ_9988")

        // Disabling Touch ID deletes Keychain DEK and blocks biometrics
        try vault.setTouchIDEnabled(false)
        #expect(try secretStore.readSecret(account: VaultStore.touchIDKeychainAccount) == nil)
        vault.lockVault()
        await #expect(throws: VaultError.touchIDNotEnabled) {
            try await vault.unlockWithBiometrics()
        }
    }

    @Test func encryptedBackupContainsZeroPlaintextAndRestoresOntoFreshVault() throws {
        let sqlite1 = try SQLiteStore.inMemory()
        let vault1 = try VaultStore(
            sqlite: sqlite1,
            secretStore: InMemorySecretStore(),
            biometricAuthenticator: StubBiometricAuthenticator(),
            pbkdf2Iterations: 5_000
        )

        try vault1.setupMasterPassword("BackupPass#2026", enableTouchID: false)
        let secret = "UltraSecretValue_BackupCheck_7711"
        try vault1.saveItem(
            kind: .login,
            title: "Backup Target",
            subtitle: "backup.local",
            tags: ["important"],
            payload: VaultSecretPayload(username: "admin", primarySecret: secret)
        )

        let backupData = try vault1.exportEncryptedBackup()
        let backupText = try #require(String(data: backupData, encoding: .utf8))
        #expect(!backupText.contains(secret))
        #expect(!backupText.contains("BackupPass#2026"))

        // Fresh uninitialized vault restores cleanly with correct password, rejects wrong password
        let sqlite2 = try SQLiteStore.inMemory()
        let vault2 = try VaultStore(
            sqlite: sqlite2,
            secretStore: InMemorySecretStore(),
            biometricAuthenticator: StubBiometricAuthenticator(),
            pbkdf2Iterations: 5_000
        )

        #expect(throws: VaultError.invalidMasterPassword) {
            _ = try vault2.importEncryptedBackup(backupData, backupMasterPassword: "WrongPassword")
        }
        #expect(!vault2.isInitialized)

        let count = try vault2.importEncryptedBackup(backupData, backupMasterPassword: "BackupPass#2026")
        #expect(count == 1)
        #expect(vault2.isUnlocked)
        let restoredSummary = try #require(try vault2.listSummaries().first)
        #expect(restoredSummary.title == "Backup Target")
        let restored = try vault2.decryptItem(id: restoredSummary.id)
        #expect(restored.payload.primarySecret == secret)
        #expect(restored.payload.username == "admin")
    }

    @Test func concealedPasteboardAutoClearsOnlyWhenUnchanged() {
        let writer = InMemoryConcealedPasteboardWriter()
        let c1 = writer.copyConcealed("SecretOne", clearAfterSeconds: 30)
        #expect(writer.currentSecret == "SecretOne")
        #expect(writer.wasConcealedMarked)
        #expect(writer.lastClearDelaySeconds == 30)

        // If user copies something else before timer fires, scheduled clear must NOT wipe newer content
        writer.simulateExternalCopy("UserNormalCopy")
        writer.triggerScheduledClear(expectedChangeCount: c1)
        #expect(writer.currentSecret == "UserNormalCopy")

        // When unchanged, scheduled clear wipes the secret
        let c2 = writer.copyConcealed("SecretTwo", clearAfterSeconds: 30)
        writer.triggerScheduledClear(expectedChangeCount: c2)
        #expect(writer.currentSecret == nil)
    }

    @Test func settingsV4MigratesToV5VaultDefaultsAndVaultURLRoutesParse() throws {
        let v4JSON = """
        {
          "schemaVersion": 4,
          "preferredLanguage": "zh-Hans",
          "enabledExtensions": ["clipboard", "oribarNotes"]
        }
        """
        let decoded = try JSONDecoder().decode(SettingsSnapshot.self, from: Data(v4JSON.utf8))
        #expect(decoded.schemaVersion == 5)
        #expect(decoded.vaultHotkey == SettingsSnapshot.defaultVaultHotkey)
        #expect(decoded.vaultAutoLockMinutes == 15)
        #expect(decoded.vaultClipboardClearSeconds == 30)
        #expect(decoded.vaultTouchIDEnabled == true)
        #expect(decoded.vaultMandatoryPasswordDays == 14)
        #expect(decoded.enabledExtensions.contains("vault"))

        let route1 = URLSchemeRouter.parse(URL(string: "oribar://vault")!)
        #expect(route1 == .vault(action: nil, query: nil))
        let route2 = URLSchemeRouter.parse(URL(string: "oribar://vault?action=new&query=github")!)
        #expect(route2 == .vault(action: "new", query: "github"))
        let built = URLSchemeRouter.buildURL(for: .vault(action: "new", query: "api"))
        #expect(URLSchemeRouter.parse(built!) == .vault(action: "new", query: "api"))
    }
}
