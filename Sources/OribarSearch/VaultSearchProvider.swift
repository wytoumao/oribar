import Foundation
import OribarCore

/// `SearchProvider` integrating `VaultStore` directly into Oribar's global Launcher.
///
/// Key behaviors (per user specification):
/// - Titles, categories, non-secret subtitle hints, and tags remain searchable & visible even while locked.
/// - Preview pane NEVER exposes plaintext secrets (always masked `••••••••••••`).
/// - Executing Copy on an unlocked item writes to `ConcealedPasteboardWriting` (Concealed + Transient + auto-clear).
/// - Executing Copy on a locked item attempts Touch ID unlock when allowed (within 14-day policy) and copies seamlessly;
///   otherwise opens the Vault window directly on the Master Password prompt for that item.
public final class VaultSearchProvider: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.search.vault"
    public let displayName = "Oribar Vault"
    public let supportedCategories: [SearchCategory] = [.vault]
    public let supportsExtensionMode = true
    public let triggerKeywords: [String] = [
        "pw", "vault", "mm", "mima", "bxk", "baoxianku", "password", "secret", "保险库", "密码"
    ]

    public let vaultStore: VaultStore
    public let settingsStore: SettingsStore
    public let pasteboardWriter: ConcealedPasteboardWriting

    public init(
        vaultStore: VaultStore,
        settingsStore: SettingsStore = .shared,
        pasteboardWriter: ConcealedPasteboardWriting = SystemConcealedPasteboardWriter()
    ) {
        self.vaultStore = vaultStore
        self.settingsStore = settingsStore
        self.pasteboardWriter = pasteboardWriter
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        if query.isPathNavigation || query.prefix == .foldersOnly || query.prefix == .fullText {
            return []
        }
        if let activeExt = query.activeExtensionID, !activeExt.isEmpty {
            let upper = activeExt.uppercased()
            if upper != "VAULT" && upper != "EXT:VAULT" {
                return []
            }
        }

        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let lang = context.preferredLanguage
        let isZh = lang.lowercased().hasPrefix("zh")
        let status = vaultStore.status()

        // Inside secondary extension mode (`VAULT`)
        if let activeExt = query.activeExtensionID, activeExt.uppercased() == "VAULT" || activeExt.uppercased() == "EXT:VAULT" {
            return matchVaultItems(queryText: trimmed, status: status, language: lang, limit: context.maxResults)
        }

        // Exact trigger keyword (`pw`, `vault`, `mm`, `bxk`, `保险库`, `密码`)
        if triggerKeywords.contains(lower) {
            var list = commandLaunchItems(status: status, isZh: isZh, boost: 930.0)
            list.append(contentsOf: matchVaultItems(queryText: "", status: status, language: lang, limit: min(12, context.maxResults)))
            return list
        }

        // Trigger keyword + subcommand / search query (`pw add`, `pw lock`, `pw github`)
        for kw in triggerKeywords where lower.hasPrefix(kw + " ") {
            let remainder = String(trimmed.dropFirst(kw.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let remLower = remainder.lowercased()
            if ["add", "new", "save", "新建", "添加", "存"].contains(remLower) {
                return [quickSaveCommandItem(isZh: isZh, score: 960.0)]
            }
            if ["lock", "锁定"].contains(remLower) {
                return [lockCommandItem(status: status, isZh: isZh, score: 960.0)]
            }
            var list = matchVaultItems(queryText: remainder, status: status, language: lang, limit: context.maxResults)
            if list.isEmpty {
                list.append(openVaultCommandItem(status: status, isZh: isZh, score: 880.0))
                list.append(quickSaveCommandItem(isZh: isZh, score: 870.0))
            }
            return list
        }

        guard !trimmed.isEmpty else { return [] }

        var results = matchVaultItems(queryText: trimmed, status: status, language: lang, limit: min(12, context.maxResults))

        // Prefix/Pinyin match on the Vault command itself (`vau`, `baoxian`, `保险`, `密码`)
        if let eval = SearchQueryMatcher.evaluate(
            spec: ParsedQuerySpec(query: SearchQuery(rawText: trimmed)),
            title: isZh ? "本地保险库" : "Oribar Vault",
            subtitle: "Local Encrypted Vault",
            keywords: triggerKeywords,
            fuzzyEnabled: true
        ) {
            results.append(openVaultCommandItem(status: status, isZh: isZh, score: eval.score - 20.0))
        }

        return Array(results.sorted { $0.score > $1.score }.prefix(context.maxResults))
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        let status = vaultStore.status()
        return matchVaultItems(queryText: subQuery, status: status, language: context.preferredLanguage, limit: context.maxResults)
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        let lang = settingsStore.snapshot.preferredLanguage
        let isZh = lang.lowercased().hasPrefix("zh")

        // Built-in Vault entry commands
        if item.id == "ext:vault:open" {
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                enteredExtensionMode: .vault(itemID: nil, quickAdd: false)
            )
        }
        if item.id == "ext:vault:quickadd" {
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                enteredExtensionMode: .vault(itemID: nil, quickAdd: true)
            )
        }
        if item.id == "ext:vault:lock" {
            vaultStore.lockVault()
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                bannerMessage: isZh ? "保险库已锁定" : "Vault locked"
            )
        }

        guard let itemID = item.metadata["vaultItemID"] else {
            return ActionExecutionResult(shouldDismissLauncher: false)
        }

        switch action.kind {
        case .open, .custom("openVaultItem"):
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                enteredExtensionMode: .vault(itemID: itemID, quickAdd: false)
            )

        case .copy, .copyResult, .custom("copyVaultSecret"):
            return await copySecretForItem(itemID: itemID, copyAccountInstead: false, isZh: isZh)

        case .custom("copyVaultAccount"):
            return await copySecretForItem(itemID: itemID, copyAccountInstead: true, isZh: isZh)

        default:
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                enteredExtensionMode: .vault(itemID: itemID, quickAdd: false)
            )
        }
    }

    // MARK: - Helpers

    private func copySecretForItem(itemID: String, copyAccountInstead: Bool, isZh: Bool) async -> ActionExecutionResult {
        let status = vaultStore.status()
        if status.phase == .uninitialized {
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                enteredExtensionMode: .vault(itemID: nil, quickAdd: false),
                bannerMessage: isZh ? "请先初始化保险库主密码" : "Set up your Vault master password first"
            )
        }

        if status.phase == .locked {
            if status.canUseTouchIDNow {
                do {
                    try await vaultStore.unlockWithBiometrics(
                        reason: isZh ? "验证 Touch ID 以复制保险库凭证" : "Unlock Oribar Vault to copy secret",
                        fallbackTitle: isZh ? "输入主密码" : "Use Master Password"
                    )
                } catch {
                    return ActionExecutionResult(
                        shouldDismissLauncher: true,
                        enteredExtensionMode: .vault(itemID: itemID, quickAdd: false),
                        bannerMessage: isZh ? "请手动输入主密码解锁保险库" : "Unlock Vault with Master Password"
                    )
                }
            } else {
                let msg: String
                if status.requiresMandatoryMasterPassword {
                    msg = isZh
                        ? "已满 \(status.mandatoryPasswordIntervalDays) 天，请手动输入主密码验证"
                        : "\(status.mandatoryPasswordIntervalDays)-day check: enter Master Password"
                } else {
                    msg = isZh ? "保险库已锁定，请先解锁" : "Vault is locked — enter Master Password"
                }
                return ActionExecutionResult(
                    shouldDismissLauncher: true,
                    enteredExtensionMode: .vault(itemID: itemID, quickAdd: false),
                    bannerMessage: msg
                )
            }
        }

        do {
            let decrypted = try vaultStore.decryptItem(id: itemID)
            let clearSeconds = settingsStore.snapshot.vaultClipboardClearSeconds
            if copyAccountInstead {
                if let account = decrypted.payload.effectiveSecondaryAccount(for: decrypted.summary.kind), !account.isEmpty {
                    pasteboardWriter.copyConcealed(account, clearAfterSeconds: clearSeconds)
                    vaultStore.recordUsage(id: itemID)
                    return ActionExecutionResult(
                        shouldDismissLauncher: true,
                        bannerMessage: isZh
                            ? "已隐私复制「\(decrypted.summary.title)」账号（\(clearSeconds)s 自动清除）"
                            : "Copied account for \"\(decrypted.summary.title)\" (clears in \(clearSeconds)s)"
                    )
                }
                return ActionExecutionResult(
                    shouldDismissLauncher: false,
                    bannerMessage: isZh ? "该条目未填写账号字段" : "No account field saved on this item"
                )
            } else {
                let secret = decrypted.payload.effectivePrimarySecret(for: decrypted.summary.kind)
                guard !secret.isEmpty else {
                    return ActionExecutionResult(
                        shouldDismissLauncher: true,
                        enteredExtensionMode: .vault(itemID: itemID, quickAdd: false),
                        bannerMessage: isZh ? "该条目主密文字段为空，已打开详情" : "Primary secret is empty; opened item"
                    )
                }
                pasteboardWriter.copyConcealed(secret, clearAfterSeconds: clearSeconds)
                vaultStore.recordUsage(id: itemID)
                return ActionExecutionResult(
                    shouldDismissLauncher: true,
                    bannerMessage: isZh
                        ? "已隐私复制「\(decrypted.summary.title)」（\(clearSeconds)s 自动清除）"
                        : "Copied secret for \"\(decrypted.summary.title)\" (clears in \(clearSeconds)s)"
                )
            }
        } catch {
            return ActionExecutionResult(
                shouldDismissLauncher: true,
                enteredExtensionMode: .vault(itemID: itemID, quickAdd: false),
                bannerMessage: (error as? VaultError)?.localizedMessage(language: settingsStore.snapshot.preferredLanguage) ?? error.localizedDescription
            )
        }
    }

    private func matchVaultItems(
        queryText: String,
        status: VaultStatusSnapshot,
        language: String,
        limit: Int
    ) -> [SearchItem] {
        guard let summaries = try? vaultStore.listSummaries(), !summaries.isEmpty else {
            return []
        }
        let isZh = language.lowercased().hasPrefix("zh")
        let spec = ParsedQuerySpec(query: SearchQuery(rawText: queryText))

        var out: [SearchItem] = []
        for summary in summaries {
            let eval: SearchQueryMatcher.MatchEvaluation?
            if spec.isEmpty {
                eval = SearchQueryMatcher.MatchEvaluation(score: 520.0 + (summary.isPinned ? 40.0 : 0.0), matchRanges: [])
            } else {
                eval = SearchQueryMatcher.evaluate(
                    spec: spec,
                    title: summary.title,
                    subtitle: summary.subtitle,
                    keywords: summary.tags + [summary.kind.displayName, summary.kind.chineseDisplayName, "vault", "pw"],
                    fuzzyEnabled: true
                )
            }
            guard let eval else { continue }

            let kindLabel = summary.kind.localizedTitle(language: language)
            let lockPrefix: String
            let lockStatusValue: String
            switch status.phase {
            case .unlocked:
                lockPrefix = ""
                lockStatusValue = isZh ? "已解锁（回车隐私复制）" : "Unlocked (Enter to copy concealed)"
            case .locked:
                lockPrefix = "🔒 "
                if status.requiresMandatoryMasterPassword {
                    lockStatusValue = isZh
                        ? "已锁定（已满 \(status.mandatoryPasswordIntervalDays) 天，需手动输入主密码）"
                        : "Locked (\(status.mandatoryPasswordIntervalDays)-day master password check required)"
                } else if status.canUseTouchIDNow {
                    lockStatusValue = isZh
                        ? "已锁定（Touch ID 可用，剩 \(status.daysUntilMandatoryPassword) 天）"
                        : "Locked (Touch ID ready · \(status.daysUntilMandatoryPassword)d left)"
                } else {
                    lockStatusValue = isZh ? "已锁定（需主密码解锁）" : "Locked (Master Password required)"
                }
            case .uninitialized:
                lockPrefix = "🔒 "
                lockStatusValue = isZh ? "未初始化" : "Not initialized"
            }

            let subtitleParts = [
                "\(lockPrefix)\(kindLabel)",
                summary.subtitle.isEmpty ? nil : summary.subtitle
            ].compactMap { $0 }

            let primaryCopyTitle: String = {
                if status.phase == .locked {
                    return isZh ? "解锁并复制密文" : "Unlock & Copy Secret"
                }
                return isZh ? "复制\(summary.kind.chinesePrimarySecretLabel)" : "Copy \(summary.primarySecretLabel)"
            }()

            var actions: [ActionItem] = [
                ActionItem(
                    id: "vaultCopySecret",
                    kind: .custom("copyVaultSecret"),
                    title: primaryCopyTitle,
                    iconName: status.phase == .locked ? "lock.open.fill" : "doc.on.doc.fill",
                    commandBadge: "C",
                    isPrimary: true
                )
            ]
            if summary.hasSecondaryAccount {
                actions.append(ActionItem(
                    id: "vaultCopyAccount",
                    kind: .custom("copyVaultAccount"),
                    title: isZh ? "复制账号 / 副字段" : "Copy Account",
                    iconName: "person.crop.circle",
                    commandBadge: "U"
                ))
            }
            actions.append(ActionItem(
                id: "vaultOpenItem",
                kind: .open,
                title: isZh ? "在保险库中打开" : "Open in Vault",
                iconName: "lock.shield",
                commandBadge: "O"
            ))

            var rows: [MetadataRow] = [
                MetadataRow(label: isZh ? "类型" : "Kind", value: kindLabel),
                MetadataRow(label: isZh ? "密文" : "Secret", value: "••••••••••••"),
                MetadataRow(label: isZh ? "安全状态" : "Status", value: lockStatusValue)
            ]
            if !summary.subtitle.isEmpty {
                rows.append(MetadataRow(label: isZh ? "备注标识" : "Hint", value: summary.subtitle))
            }
            if !summary.tags.isEmpty {
                rows.append(MetadataRow(label: isZh ? "标签" : "Tags", value: summary.tags.joined(separator: ", ")))
            }
            rows.append(MetadataRow(
                label: isZh ? "更新时间" : "Modified",
                value: DateFormatter.localizedString(from: summary.updatedAt, dateStyle: .medium, timeStyle: .short)
            ))

            out.append(SearchItem(
                id: "vault:\(summary.id)",
                title: summary.title,
                subtitle: subtitleParts.joined(separator: " · "),
                category: .vault,
                iconName: status.phase == .locked ? "lock.fill" : summary.kind.iconName,
                keywords: summary.tags,
                score: eval.score + (summary.isPinned ? 35.0 : 0.0) - 10.0,
                matchRanges: eval.matchRanges,
                actions: actions,
                preview: .metadata(
                    title: summary.title,
                    subtitle: "\(lockPrefix)\(kindLabel)",
                    iconPath: nil,
                    rows: rows
                ),
                metadata: [
                    "vaultItemID": summary.id,
                    "vaultKind": summary.kind.rawValue
                ]
            ))
        }

        out.sort { $0.score > $1.score }
        return Array(out.prefix(limit))
    }

    private func commandLaunchItems(status: VaultStatusSnapshot, isZh: Bool, boost: Double) -> [SearchItem] {
        var items: [SearchItem] = [
            openVaultCommandItem(status: status, isZh: isZh, score: boost),
            quickSaveCommandItem(isZh: isZh, score: boost - 10.0)
        ]
        if status.phase == .unlocked {
            items.append(lockCommandItem(status: status, isZh: isZh, score: boost - 20.0))
        }
        return items
    }

    private func openVaultCommandItem(status: VaultStatusSnapshot, isZh: Bool, score: Double) -> SearchItem {
        let subtitle: String
        switch status.phase {
        case .uninitialized:
            subtitle = isZh ? "首次使用：设置主密码与 Touch ID（本地 AES-256-GCM 加密）" : "First-time setup: Master Password & Touch ID (AES-256-GCM)"
        case .locked:
            subtitle = isZh
                ? "已锁定 · 共 \(status.itemCount) 条记录（快捷键 ⌥K）"
                : "Locked · \(status.itemCount) items (⌥K)"
        case .unlocked:
            subtitle = isZh
                ? "已解锁 · 共 \(status.itemCount) 条记录（快捷键 ⌥K）"
                : "Unlocked · \(status.itemCount) items (⌥K)"
        }
        return SearchItem(
            id: "ext:vault:open",
            title: isZh ? "Oribar 本地保险库" : "Oribar Local Vault",
            subtitle: subtitle,
            category: .vault,
            iconName: "lock.shield.fill",
            keywords: triggerKeywords,
            supportsSecondaryMode: true,
            score: score,
            actions: [
                ActionItem(id: "openVault", kind: .open, title: isZh ? "打开保险库" : "Open Vault", iconName: "lock.shield.fill", commandBadge: "O", isPrimary: true)
            ],
            preview: .markdown(
                title: isZh ? "Oribar 本地保险库" : "Oribar Local Vault",
                markdown: isZh
                    ? "本地 AES-256-GCM 加密保存账号密码、API Key、服务器凭证、私密备忘与卡证信息。\n\n- 锁定状态下标题可搜，密文全程加密\n- 日常 Touch ID 快捷解锁，每 14 天强制手动验证主密码\n- 复制密文自动防剪贴板记录并 30 秒自动清空"
                    : "Local AES-256-GCM encrypted vault for logins, API keys, servers, secret notes, and cards.\n\n- Titles searchable when locked; payloads encrypted at rest\n- Touch ID quick unlock + 14-day mandatory manual Master Password check\n- Concealed clipboard copy with 30s auto-clear"
            )
        )
    }

    private func quickSaveCommandItem(isZh: Bool, score: Double) -> SearchItem {
        SearchItem(
            id: "ext:vault:quickadd",
            title: isZh ? "快速存入保险库" : "Quick Save to Vault",
            subtitle: isZh ? "立即录入新凭证并本地 AES-256-GCM 加密保存" : "Create and encrypt a new secret entry immediately",
            category: .vault,
            iconName: "plus.circle.fill",
            keywords: ["pw add", "vault add", "快速存", "新建密码"],
            score: score,
            actions: [
                ActionItem(id: "quickAddVault", kind: .newDocument, title: isZh ? "快速录入" : "Quick Save", iconName: "plus.circle.fill", commandBadge: "N", isPrimary: true)
            ]
        )
    }

    private func lockCommandItem(status: VaultStatusSnapshot, isZh: Bool, score: Double) -> SearchItem {
        SearchItem(
            id: "ext:vault:lock",
            title: isZh ? "立即锁定保险库" : "Lock Local Vault",
            subtitle: status.phase == .unlocked
                ? (isZh ? "立即清空内存解密密钥并锁定" : "Clear decryption key from memory immediately")
                : (isZh ? "保险库当前已处于锁定状态" : "Vault is already locked"),
            category: .vault,
            iconName: "lock.fill",
            keywords: ["pw lock", "vault lock", "锁定保险库"],
            score: score,
            actions: [
                ActionItem(id: "lockVault", kind: .execute, title: isZh ? "立即锁定" : "Lock Now", iconName: "lock.fill", commandBadge: "L", isPrimary: true)
            ]
        )
    }
}
