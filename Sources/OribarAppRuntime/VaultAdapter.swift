import AppKit
import Foundation
import OribarClipboard
import OribarCore
import OribarUI

/// Connects `OribarCore.VaultStore` + `ConcealedPasteboardWriting` + `ClipboardStore`
/// to `OribarUI.VaultServicing`.
public final class VaultAdapter: VaultServicing {
    public let vaultStore: VaultStore
    public let settingsStore: SettingsStore
    public let pasteboardWriter: ConcealedPasteboardWriting
    public let clipboardStore: ClipboardStore?
    public let usageRanker: UsageRanker?
    public var onStatusMessage: ((String) -> Void)?
    public var onVaultStateChanged: (() -> Void)?

    public init(
        vaultStore: VaultStore,
        settingsStore: SettingsStore = .shared,
        pasteboardWriter: ConcealedPasteboardWriting,
        clipboardStore: ClipboardStore? = nil,
        usageRanker: UsageRanker? = nil
    ) {
        self.vaultStore = vaultStore
        self.settingsStore = settingsStore
        self.pasteboardWriter = pasteboardWriter
        self.clipboardStore = clipboardStore
        self.usageRanker = usageRanker
    }

    @MainActor
    public func status() async -> VaultStatusSnapshot {
        vaultStore.status()
    }

    @MainActor
    public func listSummaries(kind: VaultItemKind?, query: String) async -> [VaultItemSummary] {
        let all = (try? vaultStore.listSummaries(kind: kind)) ?? []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter { item in
            item.title.localizedCaseInsensitiveContains(trimmed)
                || item.subtitle.localizedCaseInsensitiveContains(trimmed)
                || item.tags.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) })
                || PinyinEngine.shared.match(query: trimmed, in: item.title) != nil
        }
    }

    @MainActor
    public func setupMasterPassword(_ password: String, enableTouchID: Bool) async throws {
        try vaultStore.setupMasterPassword(password, enableTouchID: enableTouchID)
        settingsStore.update { $0.vaultTouchIDEnabled = enableTouchID }
        try? usageRanker?.recordFeatureUsage(.vault)
        onVaultStateChanged?()
    }

    @MainActor
    public func unlockWithMasterPassword(_ password: String) async throws {
        try vaultStore.unlockWithMasterPassword(password)
        try? usageRanker?.recordFeatureUsage(.vault)
        onVaultStateChanged?()
    }

    @MainActor
    public func unlockWithBiometrics() async throws {
        let isZh = settingsStore.snapshot.preferredLanguage.lowercased().hasPrefix("zh")
        try await vaultStore.unlockWithBiometrics(
            reason: isZh ? "验证 Touch ID 以解锁 Oribar 本地保险库" : "Unlock Oribar Local Vault",
            fallbackTitle: isZh ? "输入主密码" : "Use Master Password"
        )
        try? usageRanker?.recordFeatureUsage(.vault)
        onVaultStateChanged?()
    }

    @MainActor
    public func changeMasterPassword(current: String, new: String) async throws {
        try vaultStore.changeMasterPassword(currentPassword: current, newPassword: new)
        onVaultStateChanged?()
    }

    @MainActor
    public func setTouchIDEnabled(_ enabled: Bool) async throws {
        try vaultStore.setTouchIDEnabled(enabled)
        settingsStore.update { $0.vaultTouchIDEnabled = enabled }
        onVaultStateChanged?()
    }

    @MainActor
    public func lock() async {
        vaultStore.lockVault()
        onVaultStateChanged?()
    }

    @MainActor
    public func decryptItem(id: String) async throws -> VaultItem {
        try vaultStore.decryptItem(id: id)
    }

    @MainActor
    public func saveItem(_ item: VaultItem) async throws -> VaultItem {
        let saved = try vaultStore.saveItem(
            id: item.id,
            kind: item.summary.kind,
            title: item.summary.title,
            subtitle: item.summary.subtitle,
            tags: item.summary.tags,
            isPinned: item.summary.isPinned,
            payload: item.payload
        )
        try? usageRanker?.recordFeatureUsage(.vault)
        onVaultStateChanged?()
        return saved
    }

    @MainActor
    public func deleteItem(id: String) async throws {
        try vaultStore.deleteItem(id: id)
        onVaultStateChanged?()
    }

    @MainActor
    public func togglePin(id: String) async throws {
        try vaultStore.togglePin(id: id)
        onVaultStateChanged?()
    }

    @MainActor
    public func copySecret(_ text: String, label: String, triggerAutoPaste: Bool) async {
        let clearSec = settingsStore.snapshot.vaultClipboardClearSeconds
        let writtenCount = pasteboardWriter.copyConcealed(text, clearAfterSeconds: clearSec)
        clipboardStore?.suppressChangeCount(writtenCount)
        try? usageRanker?.recordFeatureUsage(.vault)
        if triggerAutoPaste && AXIsProcessTrusted() {
            _ = clipboardStore?.dispatchSystemPaste()
        }
    }

    @MainActor
    public func exportEncryptedBackup(to url: URL) async throws {
        let data = try vaultStore.exportEncryptedBackup()
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    @MainActor
    public func importEncryptedBackup(from url: URL, backupPassword: String, replaceExisting: Bool) async throws -> Int {
        let data = try Data(contentsOf: url)
        let count = try vaultStore.importEncryptedBackup(data, backupMasterPassword: backupPassword, replaceExisting: replaceExisting)
        onVaultStateChanged?()
        return count
    }

    @MainActor
    public func deleteSourceClipboardItem(id: String) async {
        try? clipboardStore?.delete(id: id)
    }
}
