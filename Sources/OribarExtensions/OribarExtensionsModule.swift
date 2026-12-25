import AppKit
import Foundation
import OribarCore

/// Unified `SearchProvider` and service facade for `OribarExtensions`:
/// - Calculator, Chinese Uppercase Numerals (`人民币大写`), Unit & 150+ Currency Converter (`CalculatorEngine`)
/// - Aggregated Multi-Engine Translation & TTS (`TranslationService`)
/// - Streaming GPT AI & DeepSeek Chat (`AIChatService`)
/// - DevTools: JSON, Unix Timestamp, IP Lookup, Kill Process, UUID/Base/URL/Base64/Regex (`DevToolsEngine`)
/// - All 19 Oribar System Commands + Utilities + `>` Terminal Runner (`SystemCommandProvider`, `TerminalRunner`)
public final class OribarExtensionsModule: SearchProvider, @unchecked Sendable {
    public let providerID = "io.oribar.extensions"
    public let displayName = "Extensions & Tools"
    public let supportedCategories: [SearchCategory] = [
        .extensionTool, .systemCommand, .calculator, .currency, .devTool
    ]
    public let supportsExtensionMode = true
    public let triggerKeywords = [
        "ip", "ut", "ts", "time", "unix", "json", "kill", "uuid", "base64", "url", "base",
        ">", "translate", "翻译", "ai", "gpt", "deepseek", "calc", "人民币大写"
    ]

    public let calculatorEngine: CalculatorEngine
    public let translationService: TranslationService
    public let aiChatService: AIChatService?
    public let devToolsEngine: DevToolsEngine
    public let systemCommandProvider: SystemCommandProvider
    public let terminalRunner: TerminalRunner

    private let copyToPasteboard: @Sendable (String) -> Void

    public init(
        sqliteStore: SQLiteStore? = nil,
        settingsStore: SettingsStore? = .shared,
        transport: HTTPTransport = URLSessionHTTPTransport.shared,
        systemExecutor: SystemCommandExecutor = LiveSystemCommandExecutor.shared,
        allowFreeWebTranslateFallback: Bool = true,
        copyToPasteboard: @escaping @Sendable (String) -> Void = { text in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
    ) {
        let resolvedSettings = settingsStore
        self.calculatorEngine = CalculatorEngine(
            unitConverter: UnitConversionEngine(),
            currencyConverter: CurrencyConverter(store: sqliteStore)
        )
        self.translationService = TranslationService(
            store: sqliteStore,
            settingsStore: resolvedSettings,
            transport: transport,
            allowFreeWebFallback: allowFreeWebTranslateFallback
        )
        self.aiChatService = try? AIChatService(store: sqliteStore, transport: transport)
        self.devToolsEngine = DevToolsEngine(transport: transport)
        self.systemCommandProvider = SystemCommandProvider(
            settingsStore: resolvedSettings,
            sqliteStore: sqliteStore,
            executor: systemExecutor
        )
        self.terminalRunner = TerminalRunner(
            settingsStore: resolvedSettings,
            executor: systemExecutor
        )
        self.copyToPasteboard = copyToPasteboard
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        let trimmed = query.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // If scoped to an unrelated extension ID, skip
        if let activeID = query.activeExtensionID,
           !activeID.hasPrefix("ext."),
           !["TRANSLATE", "AI", "CALCULATOR", "DEVTOOLS", "TERMINAL", "SYS"].contains(activeID.uppercased()) {
            return []
        }

        // Skip file navigation paths (`~` / `/`)
        if query.isPathNavigation {
            return []
        }

        var results: [SearchItem] = []

        // 1. Terminal Runner (`>` prefix)
        if trimmed.hasPrefix(">") {
            results.append(contentsOf: terminalRunner.searchItems(for: query))
            return results
        }

        // 2. Calculator, Units, Currency
        results.append(contentsOf: calculatorEngine.searchItems(for: trimmed))

        // 3. DevTools (JSON, Unix Timestamp, IP, Kill, UUID, Base64, URL, Base)
        results.append(contentsOf: await devToolsEngine.searchItems(for: query))

        // 4. System Commands (19 core + extras)
        results.append(contentsOf: systemCommandProvider.searchItems(for: query))

        // 5. Built-in Extension Entry Items (`Translate`, `GPT AI`)
        results.append(contentsOf: builtInExtensionLaunchItems(for: trimmed))

        return Array(results.sorted { $0.score > $1.score }.prefix(context.maxResults))
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        if item.id.hasPrefix("ext.devtools.") {
            // Tab on "IP Lookup: 8.8.8.8" looks up that address, not this Mac's, until another one is typed (BUG-O45).
            let typed = subQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            return await devToolsEngine.enterExtension(itemID: item.id, subQuery: typed.isEmpty ? item.metadata["targetIP"] ?? "" : typed)
        }
        if item.id == "ext.syscmd.ejectVolume" {
            let volumes = systemCommandProvider.mountedEjectableVolumeItems()
            if subQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                return volumes
            }
            return volumes.filter { $0.title.localizedCaseInsensitiveContains(subQuery) }
        }
        if item.id.hasPrefix("ext.terminal.") {
            let synthetic = SearchQuery(rawText: "> \(subQuery)", mode: .hybrid)
            return terminalRunner.searchItems(for: synthetic)
        }
        return []
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        switch action.kind {
        case .copyResult, .copy:
            let text = item.metadata["result"] ?? item.title
            copyToPasteboard(text)
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied: \(text)")

        case .copyExpression:
            let expr = item.metadata["expression"] ?? item.subtitle
            copyToPasteboard(expr)
            return ActionExecutionResult(shouldDismissLauncher: false, updatedQuery: item.metadata["result"])

        case .copyPath:
            if let path = item.filePath ?? item.metadata["path"] {
                copyToPasteboard(path)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied path")
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        case .killProcess:
            let pidStr = item.metadata["pid"] ?? item.metadata["topPID"] ?? ""
            guard let pid = Int32(pidStr) else {
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "No target PID")
            }
            let res = ProcessManagerTool.terminateProcess(pid: pid, force: false)
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: res.message)

        case .forceKillProcess:
            let pidStr = item.metadata["pid"] ?? item.metadata["topPID"] ?? ""
            guard let pid = Int32(pidStr) else {
                return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: "No target PID")
            }
            let res = ProcessManagerTool.terminateProcess(pid: pid, force: true)
            return ActionExecutionResult(shouldDismissLauncher: false, bannerMessage: res.message)

        case .execute:
            if item.id.hasPrefix("ext.syscmd."),
               let cmdID = item.metadata["commandID"] {
                let outcome = try await systemCommandProvider.execute(
                    commandID: cmdID,
                    volumePath: item.metadata["volumePath"]
                )
                return ActionExecutionResult(
                    shouldDismissLauncher: outcome.enteredExtensionMode == nil,
                    enteredExtensionMode: outcome.enteredExtensionMode,
                    bannerMessage: outcome.message
                )
            }
            if item.id.hasPrefix("ext.terminal.") {
                let cmd = item.metadata["command"] ?? ""
                let res = try await terminalRunner.executeCommand(cmd)
                return ActionExecutionResult(
                    shouldDismissLauncher: false,
                    bannerMessage: "Exit \(res.exitCode): \(res.combinedOutput.prefix(200))"
                )
            }
            return ActionExecutionResult(shouldDismissLauncher: true)

        case .custom(let customID):
            switch customID {
            case "copyChineseUppercase":
                if let uc = item.metadata["uppercase"] {
                    copyToPasteboard(uc)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied: \(uc)")
                }
            case "copyMinified":
                if let min = item.metadata["minified"] {
                    copyToPasteboard(min)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied minified JSON")
                }
            case "copyUTS":
                if let s = item.metadata["seconds"] {
                    copyToPasteboard(s)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied Unix seconds: \(s)")
                }
            case "copyUTSMS":
                if let ms = item.metadata["milliseconds"] {
                    copyToPasteboard(ms)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied Unix millis: \(ms)")
                }
            case "copyAllIP":
                if let all = item.metadata["allIPs"] {
                    copyToPasteboard(all)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied all local IPs")
                }
            case "copyLowerUUID":
                if let low = item.metadata["lowercase"] {
                    copyToPasteboard(low)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied lowercase UUID")
                }
            case "copyColorHex":
                if let hex = item.metadata["hex"] {
                    copyToPasteboard(hex)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(hex)")
                }
            case "copyColorRGB":
                if let rgb = item.metadata["rgb"] {
                    copyToPasteboard(rgb)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(rgb)")
                }
            case "copyColorHSL":
                if let hsl = item.metadata["hsl"] {
                    copyToPasteboard(hsl)
                    return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Copied \(hsl)")
                }
            case "openInTerminal":
                let cmd = item.metadata["command"]
                _ = try await terminalRunner.openInPreferredTerminal(command: cmd)
                return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: "Sent command to terminal")
            case "openTranslate":
                return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .translate)
            case "openAIChat":
                return ActionExecutionResult(shouldDismissLauncher: false, enteredExtensionMode: .gptAI)
            case "enterExtension":
                return ActionExecutionResult(
                    shouldDismissLauncher: false,
                    enteredExtensionMode: .inAppSearch(extensionID: item.id, title: item.title)
                )
            default:
                break
            }
            return ActionExecutionResult(shouldDismissLauncher: false)

        default:
            return ActionExecutionResult()
        }
    }

    private func builtInExtensionLaunchItems(for raw: String) -> [SearchItem] {
        let lower = raw.lowercased()
        let pinyin = PinyinEngine.shared
        var list: [SearchItem] = []

        let translateNames = ["translate", "翻译", "fy", "fanyi", "速译"]
        if translateNames.contains(where: { $0.hasPrefix(lower) || lower.hasPrefix($0) }) ||
           pinyin.match(query: raw, in: "聚合翻译") != nil {
            list.append(SearchItem(
                id: "ext.tool.translate",
                title: "Oribar Translate",
                subtitle: "Aggregate Multi-Engine Translation & TTS (⌥D)",
                category: .extensionTool,
                iconName: "character.bubble.fill",
                keywords: ["translate", "翻译", "fy"],
                score: 900.0,
                actions: [
                    ActionItem(id: "openTranslate", kind: .custom("openTranslate"), title: "Open Translate", iconName: "arrow.up.forward.app", isPrimary: true)
                ],
                preview: .markdown(title: "Oribar Translate", markdown: "Supports Google, DeepL, Baidu, Youdao, Tencent, Caiyun, GPT & Apple Translate with Markdown preservation.")
            ))
        }

        let aiNames = ["ai", "gpt", "chatgpt", "deepseek", "问问"]
        if aiNames.contains(where: { $0 == lower || ($0.count >= 3 && $0.hasPrefix(lower)) }) ||
           pinyin.match(query: raw, in: "GPT AI") != nil {
            let stateMsg = aiChatService?.configurationState.actionMessage ?? "Ready for OpenAI / DeepSeek streaming chat"
            list.append(SearchItem(
                id: "ext.tool.aichat",
                title: "GPT AI & DeepSeek",
                subtitle: "Streaming AI Chat & Role Prompts (⌥I)",
                category: .extensionTool,
                iconName: "sparkles",
                keywords: ["ai", "gpt", "deepseek"],
                score: 895.0,
                actions: [
                    ActionItem(id: "openAI", kind: .custom("openAIChat"), title: "Open AI Chat", iconName: "sparkles", isPrimary: true)
                ],
                preview: .markdown(title: "GPT AI & DeepSeek", markdown: stateMsg)
            ))
        }

        return list
    }
}
