import AppKit
import Combine
import Foundation
import OribarCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Vault Service Contract

public protocol VaultServicing: AnyObject {
    @MainActor func status() async -> VaultStatusSnapshot
    @MainActor func listSummaries(kind: VaultItemKind?, query: String) async -> [VaultItemSummary]
    @MainActor func setupMasterPassword(_ password: String, enableTouchID: Bool) async throws
    @MainActor func unlockWithMasterPassword(_ password: String) async throws
    @MainActor func unlockWithBiometrics() async throws
    @MainActor func changeMasterPassword(current: String, new: String) async throws
    @MainActor func setTouchIDEnabled(_ enabled: Bool) async throws
    @MainActor func lock() async
    @MainActor func decryptItem(id: String) async throws -> VaultItem
    @MainActor func saveItem(_ item: VaultItem) async throws -> VaultItem
    @MainActor func deleteItem(id: String) async throws
    @MainActor func togglePin(id: String) async throws
    @MainActor func copySecret(_ text: String, label: String, triggerAutoPaste: Bool) async
    @MainActor func exportEncryptedBackup(to url: URL) async throws
    @MainActor func importEncryptedBackup(from url: URL, backupPassword: String, replaceExisting: Bool) async throws -> Int
    @MainActor func deleteSourceClipboardItem(id: String) async
}

public extension VaultServicing {
    @MainActor func deleteSourceClipboardItem(id: String) async {}
}

// MARK: - Vault ViewModel

@MainActor
public final class VaultViewModel: ObservableObject {
    @Published public var status: VaultStatusSnapshot
    @Published public var summaries: [VaultItemSummary] = []
    @Published public var selectedKind: VaultItemKind? = nil
    @Published public var searchQuery: String = ""
    @Published public var selectedItemID: String?
    @Published public var decryptedItem: VaultItem?
    @Published public var revealedFieldKeys: Set<String> = []
    @Published public var isPinned: Bool = false
    @Published public var isEditing: Bool = false
    @Published public var draftItem: VaultItem?
    @Published public var draftTagsText: String = ""
    @Published public var pendingSourceClipboardItemID: String?
    @Published public var pendingDeleteItemID: String?
    @Published public var errorBanner: String?
    @Published public var statusBanner: String?
    @Published public var isSystemModalActive: Bool = false
    @Published public var showChangePasswordOverlay: Bool = false
    @Published public var pendingImportURL: URL?

    // Setup / Unlock form fields
    @Published public var setupPassword: String = ""
    @Published public var setupConfirmPassword: String = ""
    @Published public var setupEnableTouchID: Bool = true
    @Published public var unlockPassword: String = ""
    @Published public var changeCurrentPassword: String = ""
    @Published public var changeNewPassword: String = ""
    @Published public var changeConfirmPassword: String = ""
    @Published public var importBackupPassword: String = ""

    public let settingsStore: SettingsStore
    public var service: VaultServicing?
    public var onDismiss: (() -> Void)?
    public var onBeforeSystemPaste: ((@escaping @MainActor () -> Void) -> Void)?
    public var onToastMessage: ((String) -> Void)?

    private var pendingQuickAddDraft: (item: VaultItem, sourceClipboardItemID: String?)?
    private var reloadTask: Task<Void, Never>?

    public init(settingsStore: SettingsStore = .shared, service: VaultServicing? = nil) {
        self.settingsStore = settingsStore
        self.service = service
        self.status = VaultStatusSnapshot(
            phase: .uninitialized,
            touchIDHardwareAvailable: true,
            touchIDEnabled: false,
            requiresMandatoryMasterPassword: true,
            mandatoryPasswordIntervalDays: settingsStore.snapshot.vaultMandatoryPasswordDays,
            daysSinceLastMasterPassword: 0,
            daysUntilMandatoryPassword: settingsStore.snapshot.vaultMandatoryPasswordDays,
            lastMasterPasswordVerifiedAt: nil,
            itemCount: 0
        )
    }

    public var language: String {
        settingsStore.snapshot.preferredLanguage
    }

    public var filteredSummaries: [VaultItemSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return summaries.filter { item in
            if let selectedKind, item.kind != selectedKind {
                return false
            }
            guard !q.isEmpty else { return true }
            if item.title.localizedCaseInsensitiveContains(q)
                || item.subtitle.localizedCaseInsensitiveContains(q)
                || item.tags.contains(where: { $0.localizedCaseInsensitiveContains(q) })
                || item.kind.displayName.localizedCaseInsensitiveContains(q)
                || item.kind.chineseDisplayName.localizedCaseInsensitiveContains(q) {
                return true
            }
            return PinyinEngine.shared.match(query: q, in: item.title) != nil
        }
    }

    public var selectedSummary: VaultItemSummary? {
        if let selectedItemID, let match = summaries.first(where: { $0.id == selectedItemID }) {
            return match
        }
        return filteredSummaries.first
    }

    public func reload(selectItemID: String? = nil) {
        guard let service else { return }
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let nextStatus = await service.status()
            let nextSummaries = await service.listSummaries(kind: nil, query: "")
            guard !Task.isCancelled else { return }

            self.status = nextStatus
            self.summaries = nextSummaries
            if let selectItemID {
                self.selectedItemID = selectItemID
            } else if self.selectedItemID == nil || !nextSummaries.contains(where: { $0.id == self.selectedItemID }) {
                self.selectedItemID = nextSummaries.first?.id
            }

            if nextStatus.phase == .unlocked {
                if let pending = self.pendingQuickAddDraft {
                    self.pendingQuickAddDraft = nil
                    self.enterEditor(with: pending.item, sourceClipboardItemID: pending.sourceClipboardItemID)
                } else if !self.isEditing {
                    await self.loadDecryptedSelection()
                }
            } else {
                self.decryptedItem = nil
                self.revealedFieldKeys.removeAll()
                self.isEditing = false
                self.draftItem = nil
            }
        }
    }

    public func selectItem(id: String) {
        selectedItemID = id
        revealedFieldKeys.removeAll()
        pendingDeleteItemID = nil
        if status.phase == .unlocked && !isEditing {
            Task { @MainActor [weak self] in
                await self?.loadDecryptedSelection()
            }
        }
    }

    public func loadDecryptedSelection() async {
        guard let service, status.phase == .unlocked else {
            decryptedItem = nil
            return
        }
        guard let id = selectedSummary?.id else {
            decryptedItem = nil
            return
        }
        do {
            let item = try await service.decryptItem(id: id)
            decryptedItem = item
            errorBanner = nil
        } catch let err as VaultError where err == .locked {
            status = await service.status()
            decryptedItem = nil
            revealedFieldKeys.removeAll()
        } catch {
            decryptedItem = nil
            errorBanner = localizedError(error)
        }
    }

    // MARK: - Setup & Unlock Actions

    public func submitSetup() {
        let isZh = OribarL10n.isChinese(language)
        guard setupPassword.count >= VaultStore.minMasterPasswordLength else {
            errorBanner = VaultError.weakMasterPassword(minLength: VaultStore.minMasterPasswordLength).localizedMessage(language: language)
            return
        }
        guard setupPassword == setupConfirmPassword else {
            errorBanner = isZh ? "两次输入的主密码不一致。" : "Master passwords do not match."
            return
        }
        guard let service else { return }
        let pw = setupPassword
        let enableTouch = setupEnableTouchID
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await service.setupMasterPassword(pw, enableTouchID: enableTouch)
                self.setupPassword = ""
                self.setupConfirmPassword = ""
                self.errorBanner = nil
                self.statusBanner = isZh ? "本地加密保险库已创建并解锁" : "Encrypted Vault created & unlocked"
                self.onToastMessage?(self.statusBanner ?? "")
                self.reload()
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    public func submitMasterPasswordUnlock() {
        guard !unlockPassword.isEmpty, let service else { return }
        let pw = unlockPassword
        let isZh = OribarL10n.isChinese(language)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await service.unlockWithMasterPassword(pw)
                self.unlockPassword = ""
                self.errorBanner = nil
                self.statusBanner = isZh
                    ? "已通过主密码解锁（14 天强制验证计时已重置）"
                    : "Unlocked with Master Password (14-day timer reset)"
                self.reload()
            } catch {
                self.unlockPassword = ""
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    public func submitBiometricUnlock() {
        guard let service else { return }
        let isZh = OribarL10n.isChinese(language)
        isSystemModalActive = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSystemModalActive = false }
            do {
                try await service.unlockWithBiometrics()
                self.errorBanner = nil
                self.statusBanner = isZh ? "已通过 Touch ID 解锁" : "Unlocked with Touch ID"
                self.reload()
            } catch {
                self.errorBanner = self.localizedError(error)
                self.status = await service.status()
            }
        }
    }

    public func lockNow() {
        guard let service else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await service.lock()
            self.decryptedItem = nil
            self.revealedFieldKeys.removeAll()
            self.isEditing = false
            self.draftItem = nil
            self.errorBanner = nil
            self.statusBanner = OribarL10n.pick(en: "Vault locked", zh: "保险库已锁定", language: self.language)
            self.status = await service.status()
        }
    }

    public func toggleTouchIDSetting() {
        guard let service, status.phase == .unlocked else { return }
        let next = !status.touchIDEnabled
        let isZh = OribarL10n.isChinese(language)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await service.setTouchIDEnabled(next)
                self.status = await service.status()
                self.errorBanner = nil
                self.statusBanner = next
                    ? (isZh ? "已启用 Touch ID 快捷解锁（每 14 天仍需手动输入一次主密码）" : "Touch ID enabled (14-day manual check active)")
                    : (isZh ? "已关闭 Touch ID 快捷解锁" : "Touch ID quick unlock disabled")
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    public func submitChangeMasterPassword() {
        let isZh = OribarL10n.isChinese(language)
        guard changeNewPassword.count >= VaultStore.minMasterPasswordLength else {
            errorBanner = VaultError.weakMasterPassword(minLength: VaultStore.minMasterPasswordLength).localizedMessage(language: language)
            return
        }
        guard changeNewPassword == changeConfirmPassword else {
            errorBanner = isZh ? "两次输入的新主密码不一致。" : "New master passwords do not match."
            return
        }
        guard let service else { return }
        let cur = changeCurrentPassword
        let next = changeNewPassword
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await service.changeMasterPassword(current: cur, new: next)
                self.changeCurrentPassword = ""
                self.changeNewPassword = ""
                self.changeConfirmPassword = ""
                self.showChangePasswordOverlay = false
                self.errorBanner = nil
                self.statusBanner = isZh ? "主密码已修改并重新加密密钥" : "Master password updated"
                self.status = await service.status()
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    // MARK: - Quick Save & Editor

    public func startQuickAdd(
        prefillText: String? = nil,
        sourceAppName: String? = nil,
        sourceClipboardItemID: String? = nil
    ) {
        let item: VaultItem
        if let raw = prefillText, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let suggestion = VaultStore.buildDraftFromRawText(raw, sourceAppName: sourceAppName)
            item = VaultItem(
                summary: VaultItemSummary(
                    kind: suggestion.kind,
                    title: suggestion.title,
                    subtitle: suggestion.subtitle
                ),
                payload: suggestion.payload
            )
        } else {
            item = VaultItem(
                summary: VaultItemSummary(kind: .login, title: ""),
                payload: VaultSecretPayload()
            )
        }

        if status.phase == .unlocked {
            enterEditor(with: item, sourceClipboardItemID: sourceClipboardItemID)
        } else {
            pendingQuickAddDraft = (item: item, sourceClipboardItemID: sourceClipboardItemID)
            statusBanner = OribarL10n.pick(
                en: "Unlock Vault to finish saving this entry",
                zh: "解锁保险库后即可完成该条目的加密保存",
                language: language
            )
        }
    }

    public func startEditingSelectedItem() {
        guard status.phase == .unlocked, let item = decryptedItem else { return }
        enterEditor(with: item, sourceClipboardItemID: nil)
    }

    private func enterEditor(with item: VaultItem, sourceClipboardItemID: String?) {
        draftItem = item
        draftTagsText = item.summary.tags.joined(separator: ", ")
        pendingSourceClipboardItemID = sourceClipboardItemID
        isEditing = true
        errorBanner = nil
        pendingDeleteItemID = nil
    }

    public func cancelEditing() {
        isEditing = false
        draftItem = nil
        draftTagsText = ""
        pendingSourceClipboardItemID = nil
        errorBanner = nil
    }

    public func saveDraft() {
        guard var draft = draftItem, let service else { return }
        let trimmedTitle = draft.summary.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorBanner = VaultError.emptyTitle.localizedMessage(language: language)
            return
        }
        draft.summary.title = trimmedTitle
        draft.summary.tags = draftTagsText
            .components(separatedBy: CharacterSet(charactersIn: ",，"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        draft.payload.customFields = draft.payload.customFields.filter {
            !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.value.isEmpty
        }

        let sourceClipboardID = pendingSourceClipboardItemID
        let isZh = OribarL10n.isChinese(language)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let saved = try await service.saveItem(draft)
                if let clipID = sourceClipboardID {
                    await service.deleteSourceClipboardItem(id: clipID)
                }
                self.isEditing = false
                self.draftItem = nil
                self.draftTagsText = ""
                self.pendingSourceClipboardItemID = nil
                self.selectedItemID = saved.id
                self.decryptedItem = saved
                self.errorBanner = nil
                let msg = sourceClipboardID != nil
                    ? (isZh ? "已加密存入保险库，并清除原剪贴板明文记录" : "Saved to Vault & removed from Clipboard history")
                    : (isZh ? "已加密保存「\(saved.summary.title)」" : "Encrypted & saved \"\(saved.summary.title)\"")
                self.statusBanner = msg
                self.onToastMessage?(msg)
                self.reload(selectItemID: saved.id)
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    public func togglePinSelected() {
        guard let id = selectedSummary?.id, let service else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await service.togglePin(id: id)
            self.reload(selectItemID: id)
        }
    }

    public func confirmDeleteSelected() {
        guard let id = pendingDeleteItemID, let service else { return }
        let isZh = OribarL10n.isChinese(language)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await service.deleteItem(id: id)
                self.pendingDeleteItemID = nil
                self.decryptedItem = nil
                self.selectedItemID = nil
                self.statusBanner = isZh ? "条目已安全删除" : "Entry securely deleted"
                self.reload()
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    // MARK: - Copy & Auto-Paste (Concealed Pasteboard)

    public func copyField(_ text: String, label: String, autoPaste: Bool) {
        guard !text.isEmpty, let service else { return }
        let isZh = OribarL10n.isChinese(language)
        let clearSec = settingsStore.snapshot.vaultClipboardClearSeconds

        if autoPaste {
            let perform: @MainActor () -> Void = { [weak self] in
                Task { @MainActor in
                    await service.copySecret(text, label: label, triggerAutoPaste: true)
                    let msg = isZh
                        ? "已粘贴「\(label)」（剪贴板 \(clearSec)s 后自动清空）"
                        : "Pasted \(label) (clipboard clears in \(clearSec)s)"
                    self?.onToastMessage?(msg)
                }
            }
            if let onBeforeSystemPaste {
                onBeforeSystemPaste(perform)
            } else {
                perform()
            }
        } else {
            Task { @MainActor [weak self] in
                await service.copySecret(text, label: label, triggerAutoPaste: false)
                let msg = isZh
                    ? "已隐私复制「\(label)」（\(clearSec)s 后自动清空）"
                    : "Copied \(label) concealed (clears in \(clearSec)s)"
                self?.statusBanner = msg
                self?.onToastMessage?(msg)
            }
        }
    }

    // MARK: - Encrypted Backup (.orivault)

    public func presentExportBackupPanel() {
        guard let service else { return }
        let isZh = OribarL10n.isChinese(language)
        isSystemModalActive = true
        let panel = NSSavePanel()
        panel.title = isZh ? "导出本地加密备份 (.orivault)" : "Export Encrypted Vault Backup (.orivault)"
        panel.nameFieldStringValue = "oribar-vault-backup.orivault"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.data]
        let response = panel.runModal()
        isSystemModalActive = false
        guard response == .OK, let url = panel.url else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await service.exportEncryptedBackup(to: url)
                let msg = isZh ? "加密备份已导出：\(url.lastPathComponent)" : "Encrypted backup exported: \(url.lastPathComponent)"
                self.statusBanner = msg
                self.onToastMessage?(msg)
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    public func presentImportBackupPanel() {
        let isZh = OribarL10n.isChinese(language)
        isSystemModalActive = true
        let panel = NSOpenPanel()
        panel.title = isZh ? "选择加密备份文件 (.orivault)" : "Choose Encrypted Vault Backup (.orivault)"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let response = panel.runModal()
        isSystemModalActive = false
        guard response == .OK, let url = panel.url else { return }
        importBackupPassword = ""
        pendingImportURL = url
    }

    public func submitImportBackup() {
        guard let url = pendingImportURL, !importBackupPassword.isEmpty, let service else { return }
        let pw = importBackupPassword
        let isZh = OribarL10n.isChinese(language)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let count = try await service.importEncryptedBackup(from: url, backupPassword: pw, replaceExisting: false)
                self.pendingImportURL = nil
                self.importBackupPassword = ""
                self.errorBanner = nil
                let msg = isZh ? "已从加密备份导入 \(count) 条记录" : "Imported \(count) items from encrypted backup"
                self.statusBanner = msg
                self.onToastMessage?(msg)
                self.reload()
            } catch {
                self.errorBanner = self.localizedError(error)
            }
        }
    }

    private func localizedError(_ error: Error) -> String {
        if let ve = error as? VaultError {
            return ve.localizedMessage(language: language)
        }
        return error.localizedDescription
    }
}

// MARK: - Vault Window View (680 × 480 pt)

public struct VaultWindowView: View {
    @Environment(\.oribarIsOffscreenSnapshot) private var isOffscreenSnapshot
    @ObservedObject public var viewModel: VaultViewModel
    public let tokens: ThemeTokens
    public let language: String

    @UIState private var showGeneratedPasswordNotice = false

    public init(
        viewModel: VaultViewModel,
        tokens: ThemeTokens,
        language: String = SettingsStore.shared.snapshot.preferredLanguage
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.language = language
    }

    private var isZh: Bool { OribarL10n.isChinese(language) }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                headerBar
                Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

                if let err = viewModel.errorBanner, !err.isEmpty {
                    bannerRow(text: err, isError: true) { viewModel.errorBanner = nil }
                } else if let info = viewModel.statusBanner, !info.isEmpty {
                    bannerRow(text: info, isError: false) { viewModel.statusBanner = nil }
                }

                if viewModel.status.phase == .uninitialized {
                    setupOnboardingBody
                } else {
                    HStack(spacing: 0) {
                        leftSidebar
                        Rectangle().fill(tokens.divider.swiftUIColor).frame(width: 1)
                        rightContentPane
                    }
                }
            }

            if viewModel.showChangePasswordOverlay {
                changePasswordOverlay
            }
            if viewModel.pendingImportURL != nil {
                importBackupOverlay
            }
        }
        .frame(width: SecondaryPanelGeometry.vaultSize.width, height: SecondaryPanelGeometry.vaultSize.height)
        .oribarSurface(tokens: tokens)
        .environment(\.colorScheme, tokens.isDark ? .dark : .light)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: viewModel.status.phase == .unlocked ? "lock.open.fill" : "lock.shield.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(viewModel.status.phase == .unlocked ? Color(hex: "#0D9488") : Color(hex: "#F59E0B"))

            Text(OribarL10n.pick(en: "Oribar Vault", zh: "Oribar 本地保险库", language: language))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(tokens.primaryText.swiftUIColor)

            statusBadgePill

            Spacer(minLength: 6)

            if viewModel.status.phase != .uninitialized {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                    OribarTextField(
                        OribarL10n.pick(en: "Search titles…", zh: "搜索标题/标签…", language: language),
                        text: $viewModel.searchQuery,
                        font: .system(size: 12),
                        foregroundColor: tokens.primaryText.swiftUIColor,
                        placeholderColor: tokens.secondaryText.swiftUIColor.opacity(0.65),
                        showCaretInSnapshot: false
                    )
                    .frame(width: 120)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor.opacity(0.65)))

                HeaderCircleIconButton(
                    systemName: "plus",
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Quick Save New Secret", zh: "快速存入新凭证", language: language)
                ) {
                    viewModel.startQuickAdd()
                }
            }

            if viewModel.status.phase == .unlocked {
                HeaderCircleIconButton(
                    systemName: "lock.fill",
                    tokens: tokens,
                    tooltip: OribarL10n.pick(en: "Lock Vault Now", zh: "立即锁定保险库", language: language)
                ) {
                    viewModel.lockNow()
                }
            }

            if !isOffscreenSnapshot {
                Menu {
                    if viewModel.status.phase != .uninitialized {
                        Button(OribarL10n.pick(en: "Export Encrypted Backup (.orivault)…", zh: "导出加密备份 (.orivault)…", language: language)) {
                            viewModel.presentExportBackupPanel()
                        }
                    }
                    Button(OribarL10n.pick(en: "Import Encrypted Backup (.orivault)…", zh: "导入加密备份 (.orivault)…", language: language)) {
                        viewModel.presentImportBackupPanel()
                    }
                    if viewModel.status.phase == .unlocked {
                        Divider()
                        Button(
                            viewModel.status.touchIDEnabled
                                ? OribarL10n.pick(en: "Disable Touch ID Quick Unlock", zh: "关闭 Touch ID 快捷解锁", language: language)
                                : OribarL10n.pick(en: "Enable Touch ID Quick Unlock", zh: "开启 Touch ID 快捷解锁", language: language)
                        ) {
                            viewModel.toggleTouchIDSetting()
                        }
                        Button(OribarL10n.pick(en: "Change Master Password…", zh: "修改主密码…", language: language)) {
                            viewModel.showChangePasswordOverlay = true
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13.5))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24, height: 24)
            }

            HeaderCircleIconButton(
                systemName: viewModel.isPinned ? "pin.fill" : "pin",
                isActive: viewModel.isPinned,
                tokens: tokens,
                tooltip: OribarL10n.pick(en: "Pin Window", zh: "置顶窗口", language: language)
            ) {
                viewModel.isPinned.toggle()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
    }

    private var statusBadgePill: some View {
        let (label, color): (String, Color) = {
            switch viewModel.status.phase {
            case .uninitialized:
                return (OribarL10n.pick(en: "Setup", zh: "未初始化", language: language), Color(hex: "#6E7681"))
            case .locked:
                return (OribarL10n.pick(en: "Locked", zh: "已锁定", language: language), Color(hex: "#F59E0B"))
            case .unlocked:
                return (OribarL10n.pick(en: "Unlocked", zh: "已解锁", language: language), Color(hex: "#0D9488"))
            }
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(color.opacity(0.14)))
    }

    private func bannerRow(text: String, isError: Bool, onClose: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundColor(isError ? Color(hex: "#EF4444") : Color(hex: "#0D9488"))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(tokens.primaryText.swiftUIColor)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background((isError ? Color(hex: "#EF4444") : Color(hex: "#0D9488")).opacity(0.11))
    }

    // MARK: - First-Time Setup Body

    private var setupOnboardingBody: some View {
        OribarScrollArea {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 36))
                        .foregroundColor(Color(hex: "#0D9488"))
                    Text(OribarL10n.pick(en: "Set Up Local Encrypted Vault", zh: "创建本地加密保险库", language: language))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Text(OribarL10n.pick(
                        en: "AES-256-GCM local encryption · No cloud sync · Touch ID quick unlock with 14-day manual Master Password verification",
                        zh: "本地 AES-256-GCM 加密 · 不上传云端 · 日常 Touch ID 快捷解锁 + 每 14 天强制手动输入一次主密码",
                        language: language
                    ))
                    .font(.system(size: 11.5))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                }
                .padding(.top, 18)

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(OribarL10n.pick(en: "Master Password (min 6 chars)", zh: "设置主密码（至少 6 位）", language: language))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                        OribarSecureField(
                            OribarL10n.pick(en: "Enter master password…", zh: "输入主密码…", language: language),
                            text: $viewModel.setupPassword,
                            font: .system(size: 13),
                            foregroundColor: tokens.primaryText.swiftUIColor
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7).fill(tokens.cardBackground.swiftUIColor))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75))

                        strengthMeter(for: viewModel.setupPassword)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(OribarL10n.pick(en: "Confirm Master Password", zh: "确认主密码", language: language))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                        OribarSecureField(
                            OribarL10n.pick(en: "Re-enter master password…", zh: "再次输入主密码…", language: language),
                            text: $viewModel.setupConfirmPassword,
                            font: .system(size: 13),
                            foregroundColor: tokens.primaryText.swiftUIColor
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7).fill(tokens.cardBackground.swiftUIColor))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75))
                    }

                    HStack(spacing: 10) {
                        OribarSwitchToggle(isOn: $viewModel.setupEnableTouchID, tint: Color(hex: "#0D9488"), isMini: true)
                        Text(OribarL10n.pick(
                            en: "Enable Touch ID quick unlock (re-verify Master Password every 14 days)",
                            zh: "启用 Touch ID 日常快捷解锁（每 14 天强制手动验证主密码）",
                            language: language
                        ))
                        .font(.system(size: 12))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    }

                    HStack(spacing: 10) {
                        OribarPillButton(
                            OribarL10n.pick(en: "Create Encrypted Vault", zh: "创建并解锁保险库", language: language),
                            systemImage: "lock.shield.fill",
                            isProminent: true,
                            tint: Color(hex: "#0D9488"),
                            isCompact: false
                        ) {
                            viewModel.submitSetup()
                        }

                        OribarPillButton(
                            OribarL10n.pick(en: "Restore .orivault…", zh: "从加密备份恢复…", language: language),
                            isCompact: false
                        ) {
                            viewModel.presentImportBackupPanel()
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(18)
                .frame(maxWidth: 440)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tokens.cardBackground.swiftUIColor.opacity(0.65)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75))
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 20)
        }
    }

    private func strengthMeter(for password: String) -> some View {
        let score = VaultCryptoEngine.passwordStrengthScore(password)
        let color: Color = {
            switch score {
            case 0...1: return Color(hex: "#EF4444")
            case 2: return Color(hex: "#F59E0B")
            case 3: return Color(hex: "#0284C7")
            default: return Color(hex: "#0D9488")
            }
        }()
        return HStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 2)
                    .fill(idx < score ? color : tokens.divider.swiftUIColor.opacity(0.6))
                    .frame(height: 3.5)
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Left Sidebar (Titles Always Searchable & Visible)

    private var leftSidebar: some View {
        VStack(spacing: 0) {
            OribarScrollArea(.horizontal, showsIndicators: false, expandToFill: false) {
                HStack(spacing: 4) {
                    kindFilterChip(kind: nil, title: OribarL10n.pick(en: "All", zh: "全部", language: language))
                    ForEach(VaultItemKind.allCases) { kind in
                        kindFilterChip(kind: kind, title: shortKindLabel(kind))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            let items = viewModel.filteredSummaries
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 20))
                        .foregroundColor(tokens.secondaryText.swiftUIColor.opacity(0.6))
                    Text(OribarL10n.pick(en: "No Vault Entries", zh: "暂无条目", language: language))
                        .font(.system(size: 12))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OribarScrollArea {
                    OribarLazyVStack(spacing: 3) {
                        ForEach(items) { summary in
                            let selected = (viewModel.selectedSummary?.id == summary.id)
                            Button {
                                viewModel.selectItem(id: summary.id)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: viewModel.status.phase == .locked ? "lock.fill" : summary.kind.iconName)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(selected ? .white : Color(hex: "#0D9488"))
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            if summary.isPinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.system(size: 8.5))
                                                    .foregroundColor(selected ? .white : tokens.accent.swiftUIColor)
                                            }
                                            Text(summary.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(selected ? .white : tokens.primaryText.swiftUIColor)
                                                .lineLimit(1)
                                        }
                                        Text(summary.subtitle.isEmpty ? summary.kind.localizedTitle(language: language) : summary.subtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(selected ? .white.opacity(0.82) : tokens.secondaryText.swiftUIColor)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 2)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? tokens.activeSelectionBackground.swiftUIColor : Color.clear)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .padding(.horizontal, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(width: 226)
        .background(tokens.leftListBackground.swiftUIColor.opacity(0.55))
    }

    private func kindFilterChip(kind: VaultItemKind?, title: String) -> some View {
        let active = (viewModel.selectedKind == kind)
        return Button {
            viewModel.selectedKind = kind
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                .foregroundColor(active ? .white : tokens.secondaryText.swiftUIColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(active ? Color(hex: "#0D9488") : tokens.cardBackground.swiftUIColor.opacity(0.75))
                )
        }
        .buttonStyle(.plain)
    }

    private func shortKindLabel(_ kind: VaultItemKind) -> String {
        switch kind {
        case .login: return OribarL10n.pick(en: "Login", zh: "账号", language: language)
        case .apiKey: return "API"
        case .server: return OribarL10n.pick(en: "Server", zh: "服务器", language: language)
        case .secureNote: return OribarL10n.pick(en: "Note", zh: "备忘", language: language)
        case .cardAndID: return OribarL10n.pick(en: "Card", zh: "卡证", language: language)
        }
    }

    // MARK: - Right Content Pane

    @ViewBuilder
    private var rightContentPane: some View {
        if viewModel.status.phase == .locked {
            lockedUnlockPane
        } else if viewModel.isEditing, viewModel.draftItem != nil {
            editorPane
        } else if let item = viewModel.decryptedItem {
            detailPane(for: item)
        } else {
            emptyUnlockedPane
        }
    }

    private var lockedUnlockPane: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 10)

            Image(systemName: viewModel.status.requiresMandatoryMasterPassword ? "key.fill" : "touchid")
                .font(.system(size: 34))
                .foregroundColor(viewModel.status.requiresMandatoryMasterPassword ? Color(hex: "#F59E0B") : Color(hex: "#0D9488"))

            if let sel = viewModel.selectedSummary {
                VStack(spacing: 3) {
                    Text(sel.title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                    Text(OribarL10n.pick(
                        en: "Encrypted \(sel.kind.displayName) · Unlock to view or copy",
                        zh: "\(sel.kind.chineseDisplayName) 已加密 · 解锁后查看或复制",
                        language: language
                    ))
                    .font(.system(size: 11.5))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
            } else {
                Text(OribarL10n.pick(en: "Vault is Locked", zh: "本地保险库已锁定", language: language))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
            }

            // 14-Day Mandatory Master Password Policy Callout
            if viewModel.status.requiresMandatoryMasterPassword {
                HStack(spacing: 7) {
                    Image(systemName: "clock.badge.exclamationmark.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#F59E0B"))
                    Text(OribarL10n.pick(
                        en: "\(viewModel.status.mandatoryPasswordIntervalDays)-day mandatory check reached (\(viewModel.status.daysSinceLastMasterPassword)d elapsed). Enter Master Password manually to unlock and re-enable Touch ID.",
                        zh: "距上次手动输入主密码已满 \(viewModel.status.daysSinceLastMasterPassword) 天（每 \(viewModel.status.mandatoryPasswordIntervalDays) 天强制验证一次），本次请手动输入主密码解锁。",
                        language: language
                    ))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(tokens.primaryText.swiftUIColor)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: 360)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: "#F59E0B").opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(hex: "#F59E0B").opacity(0.4), lineWidth: 0.75))
            } else if viewModel.status.canUseTouchIDNow {
                VStack(spacing: 6) {
                    OribarPillButton(
                        OribarL10n.pick(en: "Unlock with Touch ID", zh: "使用 Touch ID 快捷解锁", language: language),
                        systemImage: "touchid",
                        isProminent: true,
                        tint: Color(hex: "#0D9488"),
                        isCompact: false
                    ) {
                        viewModel.submitBiometricUnlock()
                    }
                    Text(OribarL10n.pick(
                        en: "Next mandatory Master Password check in \(viewModel.status.daysUntilMandatoryPassword) day(s)",
                        zh: "距离下次 14 天强制主密码验证还剩 \(viewModel.status.daysUntilMandatoryPassword) 天",
                        language: language
                    ))
                    .font(.system(size: 10.5))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                }
            }

            VStack(spacing: 8) {
                OribarSecureField(
                    OribarL10n.pick(en: "Master Password…", zh: "输入主密码解锁…", language: language),
                    text: $viewModel.unlockPassword,
                    font: .system(size: 13),
                    foregroundColor: tokens.primaryText.swiftUIColor
                )
                .onSubmit { viewModel.submitMasterPasswordUnlock() }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 280)
                .background(RoundedRectangle(cornerRadius: 7).fill(tokens.cardBackground.swiftUIColor))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75))

                OribarPillButton(
                    OribarL10n.pick(en: "Unlock with Master Password", zh: "使用主密码解锁", language: language),
                    systemImage: "lock.open.fill",
                    isProminent: !viewModel.status.canUseTouchIDNow,
                    tint: Color(hex: "#0D9488"),
                    isCompact: false
                ) {
                    viewModel.submitMasterPasswordUnlock()
                }
            }

            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
    }

    private var emptyUnlockedPane: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.open.fill")
                .font(.system(size: 28))
                .foregroundColor(Color(hex: "#0D9488"))
            Text(OribarL10n.pick(en: "Vault Unlocked & Ready", zh: "保险库已解锁", language: language))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundColor(tokens.primaryText.swiftUIColor)
            Text(OribarL10n.pick(
                en: "Save logins, API keys, server credentials, secret notes, or cards encrypted locally.",
                zh: "本地加密存储账号密码、API Key、服务器凭证、私密备忘与卡证信息。",
                language: language
            ))
            .font(.system(size: 11.5))
            .foregroundColor(tokens.secondaryText.swiftUIColor)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)

            OribarPillButton(
                OribarL10n.pick(en: "Quick Save New Entry", zh: "快速存入第一条凭证", language: language),
                systemImage: "plus",
                isProminent: true,
                tint: Color(hex: "#0D9488"),
                isCompact: false
            ) {
                viewModel.startQuickAdd()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Decrypted Detail Pane

    private func detailPane(for item: VaultItem) -> some View {
        let primarySecret = item.payload.effectivePrimarySecret(for: item.summary.kind)
        let primaryLabel = isZh ? item.summary.kind.chinesePrimarySecretLabel : item.summary.kind.defaultPrimarySecretLabel

        return VStack(spacing: 0) {
            OribarScrollArea {
                VStack(alignment: .leading, spacing: 12) {
                    // Top Item Summary Card
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(hex: "#0D9488").opacity(0.14))
                                .frame(width: 36, height: 36)
                            Image(systemName: item.summary.kind.iconName)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color(hex: "#0D9488"))
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.summary.title)
                                .font(.system(size: 15.5, weight: .bold))
                                .foregroundColor(tokens.primaryText.swiftUIColor)
                            HStack(spacing: 6) {
                                Text(item.summary.kind.localizedTitle(language: language))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color(hex: "#0D9488"))
                                if !item.summary.subtitle.isEmpty {
                                    Text("· \(item.summary.subtitle)")
                                        .font(.system(size: 11))
                                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                                        .lineLimit(1)
                                }
                            }
                            if !item.summary.tags.isEmpty {
                                HStack(spacing: 4) {
                                    ForEach(item.summary.tags, id: \.self) { tag in
                                        Text("#\(tag)")
                                            .font(.system(size: 10))
                                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(tokens.cardBackground.swiftUIColor))
                                    }
                                }
                            }
                        }
                        Spacer()
                    }

                    // Primary Fast-Use Actions
                    if !primarySecret.isEmpty {
                        HStack(spacing: 8) {
                            OribarPillButton(
                                isZh ? "隐私复制\(primaryLabel)" : "Copy \(primaryLabel)",
                                systemImage: "doc.on.doc.fill",
                                isProminent: true,
                                tint: Color(hex: "#0D9488")
                            ) {
                                viewModel.copyField(primarySecret, label: primaryLabel, autoPaste: false)
                            }
                            OribarPillButton(
                                isZh ? "复制并粘贴" : "Copy & Paste",
                                systemImage: "arrow.turn.down.left",
                                tint: tokens.accent.swiftUIColor
                            ) {
                                viewModel.copyField(primarySecret, label: primaryLabel, autoPaste: true)
                            }
                        }
                    }

                    // Kind-Specific Structured Fields
                    VStack(spacing: 8) {
                        switch item.summary.kind {
                        case .login:
                            if !item.payload.username.isEmpty {
                                fieldCard(key: "username", label: isZh ? "账号 / 邮箱" : "Username / Email", value: item.payload.username, isSecret: false)
                            }
                            if !item.payload.primarySecret.isEmpty {
                                fieldCard(key: "password", label: isZh ? "密码" : "Password", value: item.payload.primarySecret, isSecret: true)
                            }
                            if !item.payload.url.isEmpty {
                                fieldCard(key: "url", label: isZh ? "网址" : "URL", value: item.payload.url, isSecret: false)
                            }
                        case .apiKey:
                            if !item.payload.username.isEmpty {
                                fieldCard(key: "account", label: isZh ? "所属服务 / 账号" : "Service / Account", value: item.payload.username, isSecret: false)
                            }
                            if !item.payload.primarySecret.isEmpty {
                                fieldCard(key: "apiKey", label: "API Key / Token", value: item.payload.primarySecret, isSecret: true)
                            }
                            if !item.payload.secondarySecret.isEmpty {
                                fieldCard(key: "apiSecret", label: isZh ? "Secret Key / 密钥" : "Secret Key", value: item.payload.secondarySecret, isSecret: true)
                            }
                            if !item.payload.url.isEmpty {
                                fieldCard(key: "endpoint", label: isZh ? "接口地址 / Endpoint" : "Endpoint", value: item.payload.url, isSecret: false)
                            }
                        case .server:
                            if !item.payload.host.isEmpty {
                                let hostVal = item.payload.port.isEmpty ? item.payload.host : "\(item.payload.host):\(item.payload.port)"
                                fieldCard(key: "host", label: isZh ? "主机 / 端口" : "Host / Port", value: hostVal, isSecret: false)
                            }
                            if !item.payload.username.isEmpty {
                                fieldCard(key: "srvUser", label: isZh ? "登录用户" : "Username", value: item.payload.username, isSecret: false)
                            }
                            if !item.payload.primarySecret.isEmpty {
                                fieldCard(key: "srvPass", label: isZh ? "密码 / 私钥口令" : "Password / Passphrase", value: item.payload.primarySecret, isSecret: true)
                            }
                            if !item.payload.command.isEmpty {
                                fieldCard(key: "srvCmd", label: isZh ? "快捷命令" : "Command", value: item.payload.command, isSecret: false, monospace: true)
                            }
                        case .secureNote:
                            if !item.payload.notes.isEmpty {
                                fieldCard(key: "secureNote", label: isZh ? "加密备忘正文" : "Encrypted Note", value: item.payload.notes, isSecret: true, multiline: true)
                            }
                        case .cardAndID:
                            if !item.payload.cardHolder.isEmpty {
                                fieldCard(key: "holder", label: isZh ? "持卡人 / 姓名" : "Holder Name", value: item.payload.cardHolder, isSecret: false)
                            }
                            if !item.payload.cardNumber.isEmpty {
                                fieldCard(key: "cardNumber", label: isZh ? "卡号 / 证件号" : "Card / ID Number", value: item.payload.cardNumber, isSecret: true, monospace: true)
                            }
                            if !item.payload.expiry.isEmpty {
                                fieldCard(key: "expiry", label: isZh ? "有效期 / 签发日" : "Expiry / Date", value: item.payload.expiry, isSecret: false)
                            }
                            if !item.payload.securityCode.isEmpty {
                                fieldCard(key: "cvv", label: isZh ? "安全码 / PIN" : "CVV / PIN", value: item.payload.securityCode, isSecret: true, monospace: true)
                            }
                        }

                        if item.summary.kind != .secureNote && !item.payload.notes.isEmpty {
                            fieldCard(key: "notes", label: isZh ? "加密备注" : "Encrypted Notes", value: item.payload.notes, isSecret: true, multiline: true)
                        }

                        ForEach(item.payload.customFields) { field in
                            fieldCard(
                                key: "custom.\(field.id)",
                                label: field.label.isEmpty ? (isZh ? "自定义字段" : "Custom Field") : field.label,
                                value: field.value,
                                isSecret: field.isSecret
                            )
                        }
                    }
                }
                .padding(14)
            }

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            // Bottom Detail Action Bar
            HStack(spacing: 6) {
                Text(DateFormatter.localizedString(from: item.summary.updatedAt, dateStyle: .short, timeStyle: .short))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                OribarPillButton(
                    item.summary.isPinned
                        ? OribarL10n.pick(en: "Unpin", zh: "取消置顶", language: language)
                        : OribarL10n.pick(en: "Pin", zh: "置顶", language: language),
                    systemImage: item.summary.isPinned ? "pin.slash" : "pin.fill"
                ) {
                    viewModel.togglePinSelected()
                }
                OribarPillButton(OribarL10n.pick(en: "Edit", zh: "编辑", language: language), systemImage: "pencil") {
                    viewModel.startEditingSelectedItem()
                }
                OribarPillButton(OribarL10n.pick(en: "Delete", zh: "删除", language: language), isDestructive: true) {
                    viewModel.pendingDeleteItemID = item.id
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            if viewModel.pendingDeleteItemID == item.id {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#FF9500"))
                    Text(isZh ? "永久删除「\(item.summary.title)」？无法撤销。" : "Delete \"\(item.summary.title)\"? Cannot be undone.")
                        .font(.system(size: 11))
                        .foregroundColor(tokens.primaryText.swiftUIColor)
                        .lineLimit(1)
                    Spacer()
                    OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                        viewModel.pendingDeleteItemID = nil
                    }
                    OribarPillButton(OribarL10n.pick(en: "Confirm Delete", zh: "确认删除", language: language), isProminent: true, isDestructive: true) {
                        viewModel.confirmDeleteSelected()
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(tokens.cardBackground.swiftUIColor.opacity(0.92))
            }
        }
    }

    private func fieldCard(
        key: String,
        label: String,
        value: String,
        isSecret: Bool,
        monospace: Bool = false,
        multiline: Bool = false
    ) -> some View {
        let isRevealed = !isSecret || viewModel.revealedFieldKeys.contains(key)
        let displayed = isRevealed ? value : String(repeating: "•", count: min(max(8, value.count), 18))

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                if isSecret {
                    Button {
                        if viewModel.revealedFieldKeys.contains(key) {
                            viewModel.revealedFieldKeys.remove(key)
                        } else {
                            viewModel.revealedFieldKeys.insert(key)
                        }
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .font(.system(size: 11))
                            .foregroundColor(tokens.secondaryText.swiftUIColor)
                    }
                    .buttonStyle(.plain)
                    .help(isRevealed ? (isZh ? "隐藏" : "Hide") : (isZh ? "显示明文" : "Reveal"))
                }
                Button {
                    viewModel.copyField(value, label: label, autoPaste: false)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#0D9488"))
                }
                .buttonStyle(.plain)
                .help(isZh ? "隐私复制（自动清空）" : "Copy concealed")

                Button {
                    viewModel.copyField(value, label: label, autoPaste: true)
                } label: {
                    Image(systemName: "arrow.turn.down.left")
                        .font(.system(size: 11))
                        .foregroundColor(tokens.accent.swiftUIColor)
                }
                .buttonStyle(.plain)
                .help(isZh ? "复制并粘贴到上一窗口" : "Copy & Paste to previous app")
            }

            Text(displayed)
                .font(.system(size: 12.5, design: (monospace || isSecret) ? .monospaced : .default))
                .foregroundColor(tokens.primaryText.swiftUIColor)
                .lineLimit(multiline ? 8 : 2)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tokens.cardBackground.swiftUIColor.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tokens.divider.swiftUIColor.opacity(0.75), lineWidth: 0.5))
    }

    // MARK: - Quick Save / Edit Form

    private var editorPane: some View {
        let draftBinding = Binding<VaultItem>(
            get: {
                viewModel.draftItem ?? VaultItem(summary: VaultItemSummary(kind: .login, title: ""), payload: VaultSecretPayload())
            },
            set: { viewModel.draftItem = $0 }
        )

        return VStack(spacing: 0) {
            OribarScrollArea {
                VStack(alignment: .leading, spacing: 10) {
                    if viewModel.pendingSourceClipboardItemID != nil {
                        HStack(spacing: 6) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(hex: "#0D9488"))
                            Text(OribarL10n.pick(
                                en: "Saving will also remove the plaintext entry from Clipboard History.",
                                zh: "加密保存后，将自动清除剪贴板历史中的该条明文记录。",
                                language: language
                            ))
                            .font(.system(size: 11))
                            .foregroundColor(tokens.primaryText.swiftUIColor)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color(hex: "#0D9488").opacity(0.12)))
                    }

                    // Kind Selector
                    HStack(spacing: 5) {
                        ForEach(VaultItemKind.allCases) { kind in
                            let active = draftBinding.wrappedValue.summary.kind == kind
                            Button {
                                draftBinding.wrappedValue.summary.kind = kind
                                draftBinding.wrappedValue.summary.primarySecretLabel = kind.defaultPrimarySecretLabel
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: kind.iconName).font(.system(size: 10))
                                    Text(shortKindLabel(kind)).font(.system(size: 11, weight: active ? .semibold : .regular))
                                }
                                .foregroundColor(active ? .white : tokens.primaryText.swiftUIColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(active ? Color(hex: "#0D9488") : tokens.cardBackground.swiftUIColor))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    editorTextRow(label: isZh ? "标题 *" : "Title *", placeholder: isZh ? "例如：GitHub 个人账号 / DeepSeek API" : "e.g., GitHub Account / DeepSeek API", text: draftBinding.summary.title)
                    editorTextRow(label: isZh ? "非敏感提示（锁定可见）" : "Non-secret Hint (visible locked)", placeholder: isZh ? "例如：github.com / 生产环境" : "e.g., github.com / prod", text: draftBinding.summary.subtitle)
                    editorTextRow(label: isZh ? "标签（逗号分隔）" : "Tags (comma-separated)", placeholder: "dev, work, prod", text: $viewModel.draftTagsText)

                    Divider()

                    switch draftBinding.wrappedValue.summary.kind {
                    case .login:
                        editorTextRow(label: isZh ? "账号 / 邮箱" : "Username / Email", placeholder: "user@example.com", text: draftBinding.payload.username)
                        editorSecretRowWithGenerator(label: isZh ? "密码" : "Password", text: draftBinding.payload.primarySecret)
                        editorTextRow(label: isZh ? "网址" : "URL", placeholder: "https://...", text: draftBinding.payload.url)
                    case .apiKey:
                        editorTextRow(label: isZh ? "所属服务 / 账号" : "Service / Account", placeholder: "OpenAI / Acme Cloud / AWS", text: draftBinding.payload.username)
                        editorSecretRowWithGenerator(label: "API Key / Token", text: draftBinding.payload.primarySecret)
                        editorSecretRowWithGenerator(label: isZh ? "Secret Key（可选）" : "Secret Key (optional)", text: draftBinding.payload.secondarySecret)
                        editorTextRow(label: "Endpoint URL", placeholder: "https://api.example.com", text: draftBinding.payload.url)
                    case .server:
                        HStack(spacing: 8) {
                            editorTextRow(label: isZh ? "主机 / IP" : "Host / IP", placeholder: "10.0.0.1", text: draftBinding.payload.host)
                            editorTextRow(label: isZh ? "端口" : "Port", placeholder: "22", text: draftBinding.payload.port)
                                .frame(width: 80)
                        }
                        editorTextRow(label: isZh ? "用户名" : "Username", placeholder: "root / ubuntu", text: draftBinding.payload.username)
                        editorSecretRowWithGenerator(label: isZh ? "密码 / 私钥口令" : "Password / Passphrase", text: draftBinding.payload.primarySecret)
                        editorTextRow(label: isZh ? "快捷命令" : "Command Snippet", placeholder: "ssh user@host", text: draftBinding.payload.command)
                    case .secureNote:
                        VStack(alignment: .leading, spacing: 4) {
                            Text(isZh ? "加密私密正文" : "Encrypted Note Body")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                            OribarTextEditor(
                                text: draftBinding.payload.notes,
                                font: .system(size: 12.5),
                                foregroundColor: tokens.primaryText.swiftUIColor
                            )
                            .frame(height: 120)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(tokens.cardBackground.swiftUIColor))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tokens.divider.swiftUIColor, lineWidth: 0.75))
                        }
                    case .cardAndID:
                        editorTextRow(label: isZh ? "持卡人 / 姓名" : "Holder Name", placeholder: "ALEX CHEN", text: draftBinding.payload.cardHolder)
                        editorSecretRowWithGenerator(label: isZh ? "卡号 / 证件号" : "Card / ID Number", text: draftBinding.payload.cardNumber, allowGenerator: false)
                        HStack(spacing: 8) {
                            editorTextRow(label: isZh ? "有效期 / 签发日" : "Expiry / Date", placeholder: "12/29", text: draftBinding.payload.expiry)
                            editorSecretRowWithGenerator(label: isZh ? "安全码 / PIN" : "CVV / PIN", text: draftBinding.payload.securityCode, allowGenerator: false)
                        }
                    }

                    if draftBinding.wrappedValue.summary.kind != .secureNote {
                        editorTextRow(label: isZh ? "加密备注（可选）" : "Encrypted Notes (optional)", placeholder: isZh ? "补充说明…" : "Additional secret notes…", text: draftBinding.payload.notes)
                    }

                    // Custom Fields
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(isZh ? "自定义字段" : "Custom Fields")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(tokens.secondaryText.swiftUIColor)
                            Spacer()
                            OribarPillButton(isZh ? "+ 添加字段" : "+ Add Field") {
                                draftBinding.wrappedValue.payload.customFields.append(VaultCustomField(label: "", value: "", isSecret: true))
                            }
                        }
                        ForEach(draftBinding.wrappedValue.payload.customFields.indices, id: \.self) { idx in
                            HStack(spacing: 6) {
                                OribarTextField(
                                    isZh ? "字段名" : "Label",
                                    text: Binding(
                                        get: { draftBinding.wrappedValue.payload.customFields[idx].label },
                                        set: { draftBinding.wrappedValue.payload.customFields[idx].label = $0 }
                                    ),
                                    font: .system(size: 12),
                                    foregroundColor: tokens.primaryText.swiftUIColor,
                                    isRoundedBorder: true
                                )
                                .frame(width: 110)

                                OribarTextField(
                                    isZh ? "字段值" : "Value",
                                    text: Binding(
                                        get: { draftBinding.wrappedValue.payload.customFields[idx].value },
                                        set: { draftBinding.wrappedValue.payload.customFields[idx].value = $0 }
                                    ),
                                    font: .system(size: 12),
                                    foregroundColor: tokens.primaryText.swiftUIColor,
                                    isRoundedBorder: true
                                )

                                Button {
                                    draftBinding.wrappedValue.payload.customFields[idx].isSecret.toggle()
                                } label: {
                                    Image(systemName: draftBinding.wrappedValue.payload.customFields[idx].isSecret ? "eye.slash" : "eye")
                                        .font(.system(size: 11))
                                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    draftBinding.wrappedValue.payload.customFields.remove(at: idx)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundColor(Color(hex: "#EF4444"))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
            }

            Rectangle().fill(tokens.divider.swiftUIColor).frame(height: 1)

            HStack(spacing: 8) {
                Spacer()
                OribarPillButton(OribarL10n.pick(en: "Cancel", zh: "取消", language: language)) {
                    viewModel.cancelEditing()
                }
                OribarPillButton(
                    OribarL10n.pick(en: "Encrypt & Save", zh: "加密保存", language: language),
                    systemImage: "lock.fill",
                    isProminent: true,
                    tint: Color(hex: "#0D9488")
                ) {
                    viewModel.saveDraft()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
        }
    }

    private func editorTextRow(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tokens.secondaryText.swiftUIColor)
            OribarTextField(
                placeholder,
                text: text,
                font: .system(size: 12.5),
                foregroundColor: tokens.primaryText.swiftUIColor,
                isRoundedBorder: true
            )
        }
    }

    private func editorSecretRowWithGenerator(label: String, text: Binding<String>, allowGenerator: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tokens.secondaryText.swiftUIColor)
                Spacer()
                if allowGenerator {
                    Button {
                        text.wrappedValue = VaultCryptoEngine.generatePassword(length: 20)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "wand.and.stars")
                            Text(isZh ? "生成强密码" : "Generate")
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color(hex: "#0D9488"))
                    }
                    .buttonStyle(.plain)
                }
            }
            OribarTextField(
                "••••••••••••",
                text: text,
                font: .system(size: 12.5, design: .monospaced),
                foregroundColor: tokens.primaryText.swiftUIColor,
                isRoundedBorder: true
            )
        }
    }

    // MARK: - Inline Modal Overlays (Change Master Password & Import Backup)

    private var changePasswordOverlay: some View {
        ZStack {
            Color.black.opacity(0.38)
            VStack(alignment: .leading, spacing: 10) {
                Text(OribarL10n.pick(en: "Change Master Password", zh: "修改保险库主密码", language: language))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                OribarSecureField(isZh ? "当前主密码" : "Current Master Password", text: $viewModel.changeCurrentPassword, font: .system(size: 12.5), foregroundColor: tokens.primaryText.swiftUIColor)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
                OribarSecureField(isZh ? "新主密码（至少 6 位）" : "New Master Password (min 6)", text: $viewModel.changeNewPassword, font: .system(size: 12.5), foregroundColor: tokens.primaryText.swiftUIColor)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))
                OribarSecureField(isZh ? "确认新主密码" : "Confirm New Master Password", text: $viewModel.changeConfirmPassword, font: .system(size: 12.5), foregroundColor: tokens.primaryText.swiftUIColor)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))

                HStack {
                    Spacer()
                    OribarPillButton(isZh ? "取消" : "Cancel") {
                        viewModel.showChangePasswordOverlay = false
                    }
                    OribarPillButton(isZh ? "确认修改" : "Update Password", isProminent: true, tint: Color(hex: "#0D9488")) {
                        viewModel.submitChangeMasterPassword()
                    }
                }
            }
            .padding(16)
            .frame(width: 320)
            .oribarSurface(tokens: tokens, cornerRadius: 12)
        }
    }

    private var importBackupOverlay: some View {
        ZStack {
            Color.black.opacity(0.38)
            VStack(alignment: .leading, spacing: 10) {
                Text(OribarL10n.pick(en: "Unlock Encrypted Backup", zh: "验证备份主密码以导入", language: language))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(tokens.primaryText.swiftUIColor)

                if let url = viewModel.pendingImportURL {
                    Text(url.lastPathComponent)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(tokens.secondaryText.swiftUIColor)
                }

                OribarSecureField(isZh ? "输入该备份文件的主密码…" : "Backup master password…", text: $viewModel.importBackupPassword, font: .system(size: 12.5), foregroundColor: tokens.primaryText.swiftUIColor)
                    .onSubmit { viewModel.submitImportBackup() }
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tokens.cardBackground.swiftUIColor))

                HStack {
                    Spacer()
                    OribarPillButton(isZh ? "取消" : "Cancel") {
                        viewModel.pendingImportURL = nil
                        viewModel.importBackupPassword = ""
                    }
                    OribarPillButton(isZh ? "解密并导入" : "Decrypt & Import", isProminent: true, tint: Color(hex: "#0D9488")) {
                        viewModel.submitImportBackup()
                    }
                }
            }
            .padding(16)
            .frame(width: 320)
            .oribarSurface(tokens: tokens, cornerRadius: 12)
        }
    }
}

// MARK: - Vault Window Controller

@MainActor
public final class VaultWindowController {
    public let viewModel: VaultViewModel
    public let themeManager: ThemeManager
    private var panel: OribarFloatingPanel?
    private var previousFrontmostApp: NSRunningApplication?

    public init(viewModel: VaultViewModel, themeManager: ThemeManager = .shared) {
        self.viewModel = viewModel
        self.themeManager = themeManager
        self.viewModel.onBeforeSystemPaste = { [weak self] perform in
            self?.dismissAndActivatePreviousAppThen(perform)
        }
        self.viewModel.onDismiss = { [weak self] in
            self?.hide()
        }
    }

    public func show(
        selectItemID: String? = nil,
        quickAdd: Bool = false,
        prefillText: String? = nil,
        sourceAppName: String? = nil,
        sourceClipboardItemID: String? = nil
    ) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }

        viewModel.reload(selectItemID: selectItemID)
        if quickAdd {
            viewModel.startQuickAdd(
                prefillText: prefillText,
                sourceAppName: sourceAppName,
                sourceClipboardItemID: sourceClipboardItemID
            )
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = SecondaryPanelGeometry.vaultSize
        let frame = CGRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        let p = panel ?? OribarFloatingPanel(contentRect: frame, level: .popUpMenu)
        p.syncAppearance(isDark: themeManager.tokens.isDark)
        p.setFrame(frame, display: true)
        p.onResignKeyCallback = { [weak self] in
            guard let self else { return }
            if !self.viewModel.isPinned && !self.viewModel.isSystemModalActive && !self.viewModel.isEditing {
                self.hide()
            }
        }
        p.onCancelOperation = { [weak self] in
            guard let self else { return }
            if self.viewModel.showChangePasswordOverlay {
                self.viewModel.showChangePasswordOverlay = false
            } else if self.viewModel.pendingImportURL != nil {
                self.viewModel.pendingImportURL = nil
            } else if self.viewModel.isEditing {
                self.viewModel.cancelEditing()
            } else {
                self.hide()
            }
        }
        p.contentView = FirstMouseHostingView(
            rootView: VaultWindowView(
                viewModel: viewModel,
                tokens: themeManager.tokens,
                language: viewModel.settingsStore.snapshot.preferredLanguage
            )
        )
        panel = p
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        p.focusFirstEditableTextField(preferTextView: false)
    }

    public func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    private func dismissAndActivatePreviousAppThen(_ perform: @escaping @MainActor () -> Void) {
        let targetApp = previousFrontmostApp
        if !viewModel.isPinned {
            hide()
        }
        if let targetApp, !targetApp.isTerminated {
            targetApp.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            perform()
        }
    }
}
