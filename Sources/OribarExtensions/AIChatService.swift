import Foundation
import OribarCore

// MARK: - Provider Presets & Configuration

public enum AIProviderPreset: String, Codable, Hashable, Sendable, CaseIterable {
    case openAI
    case deepSeek
    case alibabaBailian
    case siliconFlow
    case custom

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .alibabaBailian: return "Alibaba Bailian (DeepSeek)"
        case .siliconFlow: return "SiliconFlow (DeepSeek)"
        case .custom: return "Custom OpenAI-Compatible"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1/chat/completions"
        case .deepSeek: return "https://api.deepseek.com/v1/chat/completions"
        case .alibabaBailian: return "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
        case .siliconFlow: return "https://api.siliconflow.cn/v1/chat/completions"
        case .custom: return ""
        }
    }

    public var defaultModels: [String] {
        switch self {
        case .openAI: return ["gpt-4o", "gpt-4o-mini", "gpt-4-turbo", "gpt-3.5-turbo"]
        case .deepSeek: return ["deepseek-chat", "deepseek-reasoner"]
        case .alibabaBailian: return ["deepseek-v3", "deepseek-r1", "qwen-max"]
        case .siliconFlow: return ["deepseek-ai/DeepSeek-V3", "deepseek-ai/DeepSeek-R1"]
        case .custom: return ["gpt-4o-mini", "deepseek-chat"]
        }
    }
}

public struct AIChatConfiguration: Codable, Hashable, Sendable {
    public var preset: AIProviderPreset
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var temperature: Double
    public var allowKeylessProxy: Bool

    public init(
        preset: AIProviderPreset = .openAI,
        baseURL: String = AIProviderPreset.openAI.defaultBaseURL,
        apiKey: String = "",
        model: String = "gpt-4o-mini",
        temperature: Double = 0.7,
        allowKeylessProxy: Bool = false
    ) {
        self.preset = preset
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.temperature = temperature
        self.allowKeylessProxy = allowKeylessProxy
    }

    public static var deepSeekDefault: AIChatConfiguration {
        AIChatConfiguration(
            preset: .deepSeek,
            baseURL: AIProviderPreset.deepSeek.defaultBaseURL,
            apiKey: "",
            model: "deepseek-chat"
        )
    }

    public var resolvedEndpointURL: URL? {
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = raw.isEmpty ? preset.defaultBaseURL : raw
        guard !effective.isEmpty else { return nil }
        return OpenAITranslateProvider.normalizedChatEndpoint(effective)
    }

    public var setupState: AIConfigurationState {
        guard let url = resolvedEndpointURL, url.scheme?.hasPrefix("http") == true else {
            return .missingEndpoint(
                title: "API Base URL Required",
                message: "Open Settings → Extensions → GPT AI and enter a valid OpenAI or DeepSeek Base URL (e.g. https://api.deepseek.com/)."
            )
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedKey.isEmpty && !(preset == .custom && allowKeylessProxy) {
            return .missingAPIKey(
                title: "API Key Required",
                message: "Open Settings → Extensions → GPT AI to enter your \(preset.displayName) API Key, or select a keyless forward proxy."
            )
        }
        return .ready
    }
}

public enum AIConfigurationState: Hashable, Sendable {
    case ready
    case missingAPIKey(title: String, message: String)
    case missingEndpoint(title: String, message: String)

    public var isConfigured: Bool {
        if case .ready = self { return true }
        return false
    }

    public var actionMessage: String? {
        switch self {
        case .ready: return nil
        case .missingAPIKey(_, let msg), .missingEndpoint(_, let msg): return msg
        }
    }
}

// MARK: - Roles, Sessions & Messages

public struct AIRole: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var iconName: String
    public var systemPrompt: String
    public var preferredModel: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        iconName: String = "sparkles",
        systemPrompt: String,
        preferredModel: String? = nil
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.systemPrompt = systemPrompt
        self.preferredModel = preferredModel
    }

    public static let defaultRoles: [AIRole] = [
        AIRole(
            id: "role.oribar.default",
            name: "Oribar AI",
            iconName: "sparkles",
            systemPrompt: "You are Oribar AI, a concise and helpful macOS productivity assistant. Format responses cleanly in Markdown when appropriate."
        ),
        AIRole(
            id: "role.translator",
            name: "CN↔EN Translator",
            iconName: "character.book.closed",
            systemPrompt: "You are a professional Chinese-English translator. Translate Chinese into natural US English and non-Chinese into fluent Simplified Chinese. Output only the translation."
        ),
        AIRole(
            id: "role.regex",
            name: "Regex Generator",
            iconName: "chevron.left.forwardslash.chevron.right",
            systemPrompt: "Act as a regular expression generator. Provide the exact regex inside a fenced code block plus a brief match summary."
        ),
        AIRole(
            id: "role.code.explain",
            name: "Explain Code",
            iconName: "doc.text.magnifyingglass",
            systemPrompt: "Explain the provided code step-by-step, highlighting inputs, outputs, complexity, and edge cases."
        ),
        AIRole(
            id: "role.code.bugs",
            name: "Find Bugs",
            iconName: "ladybug",
            systemPrompt: "Review the provided code for bugs, race conditions, security issues, and edge cases. Provide fixed code blocks."
        ),
        AIRole(
            id: "role.text.polish",
            name: "Rewrite & Polish",
            iconName: "wand.and.stars",
            systemPrompt: "Fix spelling and grammar, improve clarity and flow, and preserve the original meaning."
        )
    ]
}

public enum AIMessageRole: String, Codable, Hashable, Sendable {
    case system
    case user
    case assistant
}

public struct AIMessage: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let sessionID: String
    public let role: AIMessageRole
    public var content: String
    public var reasoningContent: String?
    public let model: String?
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        sessionID: String,
        role: AIMessageRole,
        content: String,
        reasoningContent: String? = nil,
        model: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.model = model
        self.timestamp = timestamp
    }
}

public struct AIChatSession: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var roleID: String?
    public var model: String
    public var systemPrompt: String
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String = "New Conversation",
        roleID: String? = nil,
        model: String = "gpt-4o-mini",
        systemPrompt: String = AIRole.defaultRoles[0].systemPrompt,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.roleID = roleID
        self.model = model
        self.systemPrompt = systemPrompt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct AIStreamDelta: Hashable, Sendable {
    public let contentDelta: String
    public let reasoningDelta: String
    public let accumulatedContent: String
    public let accumulatedReasoning: String
    public let finishReason: String?
    public let isDone: Bool

    public init(
        contentDelta: String,
        reasoningDelta: String,
        accumulatedContent: String,
        accumulatedReasoning: String,
        finishReason: String? = nil,
        isDone: Bool = false
    ) {
        self.contentDelta = contentDelta
        self.reasoningDelta = reasoningDelta
        self.accumulatedContent = accumulatedContent
        self.accumulatedReasoning = accumulatedReasoning
        self.finishReason = finishReason
        self.isDone = isDone
    }
}

// MARK: - Markdown & Code-Block Parser

public struct AICodeBlock: Identifiable, Hashable, Sendable {
    public let id: String
    public let language: String?
    public let code: String

    public init(id: String = UUID().uuidString, language: String?, code: String) {
        self.id = id
        self.language = language
        self.code = code
    }
}

public enum AIMarkdownBlock: Identifiable, Hashable, Sendable {
    case heading(id: String, level: Int, text: String)
    case codeBlock(AICodeBlock)
    case blockquote(id: String, text: String)
    case listItem(id: String, marker: String, text: String)
    case paragraph(id: String, text: String)

    public var id: String {
        switch self {
        case .heading(let id, _, _),
             .blockquote(let id, _),
             .listItem(let id, _, _),
             .paragraph(let id, _):
            return id
        case .codeBlock(let block):
            return block.id
        }
    }
}

public enum AIMarkdownParser {
    /// Extracts fenced code blocks (` ```lang ... ``` `) from Markdown assistant messages.
    public static func extractCodeBlocks(from markdown: String) -> [AICodeBlock] {
        parseBlocks(from: markdown).compactMap { block in
            if case .codeBlock(let codeBlock) = block { return codeBlock }
            return nil
        }
    }

    public static func containsCodeBlock(_ markdown: String) -> Bool {
        !extractCodeBlocks(from: markdown).isEmpty
    }

    /// Parses Markdown text into structured blocks for rich AI chat rendering & code copying.
    public static func parseBlocks(from markdown: String) -> [AIMarkdownBlock] {
        let lines = markdown.components(separatedBy: "\n")
        var blocks: [AIMarkdownBlock] = []
        var paragraphBuffer: [String] = []

        var inCodeBlock = false
        var codeLang: String?
        var codeLines: [String] = []
        var blockIndex = 0

        func flushParagraph() {
            let joined = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(id: "p_\(blockIndex)", text: joined))
                blockIndex += 1
            }
            paragraphBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if !inCodeBlock {
                    flushParagraph()
                    inCodeBlock = true
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLang = lang.isEmpty ? nil : lang
                    codeLines = []
                } else {
                    blocks.append(.codeBlock(AICodeBlock(
                        id: "code_\(blockIndex)",
                        language: codeLang,
                        code: codeLines.joined(separator: "\n")
                    )))
                    blockIndex += 1
                    inCodeBlock = false
                    codeLang = nil
                    codeLines = []
                }
                continue
            }

            if inCodeBlock {
                codeLines.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            // Headings (`#` .. `######`)
            if let headingRange = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                flushParagraph()
                let hashes = trimmed[headingRange].trimmingCharacters(in: .whitespaces)
                let text = String(trimmed[headingRange.upperBound...])
                blocks.append(.heading(id: "h_\(blockIndex)", level: hashes.count, text: text))
                blockIndex += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let text = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                blocks.append(.blockquote(id: "bq_\(blockIndex)", text: text))
                blockIndex += 1
                continue
            }

            // List item (`- `, `* `, `1. `)
            if let listRange = trimmed.range(of: #"^(?:[-*+]|\d+\.)\s+"#, options: .regularExpression) {
                flushParagraph()
                let marker = String(trimmed[listRange]).trimmingCharacters(in: .whitespaces)
                let text = String(trimmed[listRange.upperBound...])
                blocks.append(.listItem(id: "li_\(blockIndex)", marker: marker, text: text))
                blockIndex += 1
                continue
            }

            paragraphBuffer.append(line)
        }

        if inCodeBlock {
            blocks.append(.codeBlock(AICodeBlock(
                id: "code_\(blockIndex)",
                language: codeLang,
                code: codeLines.joined(separator: "\n")
            )))
        } else {
            flushParagraph()
        }

        return blocks
    }
}

// MARK: - Errors

public enum AIChatError: Error, LocalizedError, Sendable {
    case notConfigured(AIConfigurationState)
    case emptyMessage
    case cancelled
    case invalidSSEPayload(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let state):
            return state.actionMessage ?? "AI Chat is not configured"
        case .emptyMessage:
            return "Message cannot be empty"
        case .cancelled:
            return "Generation cancelled"
        case .invalidSSEPayload(let detail):
            return "Invalid stream payload: \(detail)"
        }
    }
}

// MARK: - AIChatService (Streaming SSE + Multi-Turn SQLite Persistence)

public final class AIChatService: @unchecked Sendable {
    private static let configKey = "oribar.aichat.config.v1"
    private static let rolesKey = "oribar.aichat.roles.v1"

    /// Prefix of the opaque reference persisted in SQLite instead of the real API key.
    public static let secretReferencePrefix = "oribar-secret-ref:"

    private let store: SQLiteStore?
    private let transport: HTTPTransport
    private let secretStore: SecretStoring
    private let lock = NSLock()
    private var secretReferenceID: String?

    private var _configuration: AIChatConfiguration
    private var _roles: [AIRole]
    private var activeTask: Task<Void, Never>?

    public init(
        store: SQLiteStore? = nil,
        transport: HTTPTransport = URLSessionHTTPTransport.shared,
        configuration: AIChatConfiguration? = nil,
        secretStore: SecretStoring? = nil
    ) throws {
        self.store = store
        self.transport = transport
        self.secretStore = secretStore ?? SecretStoreDefaults.default

        if let store {
            try store.execute("""
                CREATE TABLE IF NOT EXISTS ai_sessions (
                    id TEXT NOT NULL PRIMARY KEY,
                    title TEXT NOT NULL,
                    role_id TEXT,
                    model TEXT NOT NULL,
                    system_prompt TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                """)
            try store.execute("""
                CREATE TABLE IF NOT EXISTS ai_messages (
                    id TEXT NOT NULL PRIMARY KEY,
                    session_id TEXT NOT NULL,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL,
                    reasoning_content TEXT,
                    model TEXT,
                    timestamp REAL NOT NULL,
                    FOREIGN KEY(session_id) REFERENCES ai_sessions(id) ON DELETE CASCADE
                );
                """)
            try store.execute("CREATE INDEX IF NOT EXISTS idx_ai_messages_session ON ai_messages(session_id, timestamp);")
        }

        let saved = store.flatMap { try? $0.codable(AIChatConfiguration.self, forKey: Self.configKey) }
        self.secretReferenceID = saved.flatMap { Self.referenceID(fromStoredKey: $0.apiKey) }
        var needsLegacySecretMigration = false
        if let configuration {
            self._configuration = configuration
        } else if var saved {
            if Self.referenceID(fromStoredKey: saved.apiKey) != nil {
                saved.apiKey = Self.resolveStoredAPIKey(saved.apiKey, secretStore: self.secretStore)
            } else if !saved.apiKey.isEmpty {
                // Legacy plaintext key in SQLite: migrate it into the secret store and scrub it below.
                needsLegacySecretMigration = true
            }
            self._configuration = saved
        } else {
            self._configuration = AIChatConfiguration()
        }

        if let store, let savedRoles = try? store.codable([AIRole].self, forKey: Self.rolesKey), !savedRoles.isEmpty {
            self._roles = savedRoles
        } else {
            self._roles = AIRole.defaultRoles
        }

        if needsLegacySecretMigration {
            try? persistConfigurationScrubbingSecret(self._configuration)
        }
    }

    public var configuration: AIChatConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return _configuration
    }

    public var configurationState: AIConfigurationState {
        configuration.setupState
    }

    public func updateConfiguration(_ newConfig: AIChatConfiguration) throws {
        lock.lock()
        _configuration = newConfig
        lock.unlock()
        try persistConfigurationScrubbingSecret(newConfig)
    }

    // MARK: - Secret (API Key) Persistence

    private static func referenceID(fromStoredKey stored: String) -> String? {
        guard stored.hasPrefix(secretReferencePrefix) else { return nil }
        let ref = String(stored.dropFirst(secretReferencePrefix.count))
        return ref.isEmpty ? nil : ref
    }

    private static func secretAccount(for referenceID: String) -> String {
        "ai.provider.apiKey.\(referenceID)"
    }

    private static func resolveStoredAPIKey(_ stored: String, secretStore: SecretStoring) -> String {
        guard let ref = referenceID(fromStoredKey: stored) else { return stored }
        return (try? secretStore.readSecret(account: secretAccount(for: ref))) ?? ""
    }

    /// Persists `config` to SQLite with the API key replaced by an opaque secret reference.
    /// The real key lives only in `secretStore` (Keychain in production).
    private func persistConfigurationScrubbingSecret(_ config: AIChatConfiguration) throws {
        guard let store else { return }
        var persisted = config
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let existingRef = secretReferenceID
        lock.unlock()
        if trimmedKey.isEmpty {
            if let existingRef {
                try? secretStore.deleteSecret(account: Self.secretAccount(for: existingRef))
            }
            lock.lock()
            secretReferenceID = nil
            lock.unlock()
            persisted.apiKey = ""
        } else {
            let ref = existingRef ?? UUID().uuidString
            try secretStore.writeSecret(config.apiKey, account: Self.secretAccount(for: ref))
            lock.lock()
            secretReferenceID = ref
            lock.unlock()
            persisted.apiKey = Self.secretReferencePrefix + ref
        }
        try store.setCodableScrubbingPreviousValue(persisted, forKey: Self.configKey)
    }

    public var roles: [AIRole] {
        lock.lock()
        defer { lock.unlock() }
        return _roles
    }

    public func saveRoles(_ newRoles: [AIRole]) throws {
        lock.lock()
        _roles = newRoles
        lock.unlock()
        try store?.setCodable(newRoles, forKey: Self.rolesKey)
    }

    // MARK: - Session & History CRUD

    @discardableResult
    public func createSession(
        title: String = "New Conversation",
        role: AIRole? = nil,
        model: String? = nil
    ) throws -> AIChatSession {
        let cfg = configuration
        let selectedRole = role ?? roles.first ?? AIRole.defaultRoles[0]
        let resolvedModel = model ?? selectedRole.preferredModel ?? cfg.model
        let session = AIChatSession(
            title: title,
            roleID: selectedRole.id,
            model: resolvedModel,
            systemPrompt: selectedRole.systemPrompt
        )
        try saveSession(session)
        return session
    }

    public func saveSession(_ session: AIChatSession) throws {
        guard let store else { return }
        try store.execute("""
            INSERT INTO ai_sessions (id, title, role_id, model, system_prompt, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                role_id = excluded.role_id,
                model = excluded.model,
                system_prompt = excluded.system_prompt,
                updated_at = excluded.updated_at;
            """, parameters: [
            .text(session.id),
            .text(session.title),
            session.roleID.map { .text($0) } ?? .null,
            .text(session.model),
            .text(session.systemPrompt),
            .double(session.createdAt.timeIntervalSince1970),
            .double(session.updatedAt.timeIntervalSince1970)
        ])
    }

    public func listSessions() throws -> [AIChatSession] {
        guard let store else { return [] }
        let rows = try store.query("""
            SELECT id, title, role_id, model, system_prompt, created_at, updated_at
            FROM ai_sessions
            ORDER BY updated_at DESC;
            """)
        return rows.compactMap { row in
            guard let id = row.text("id"),
                  let title = row.text("title"),
                  let model = row.text("model"),
                  let sysPrompt = row.text("system_prompt") else { return nil }
            return AIChatSession(
                id: id,
                title: title,
                roleID: row.text("role_id"),
                model: model,
                systemPrompt: sysPrompt,
                createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
                updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
            )
        }
    }

    public func session(id: String) throws -> AIChatSession? {
        try listSessions().first { $0.id == id }
    }

    public func deleteSession(id: String) throws {
        guard let store else { return }
        try store.execute("DELETE FROM ai_sessions WHERE id = ?;", parameters: [.text(id)])
    }

    public func loadMessages(sessionID: String) throws -> [AIMessage] {
        guard let store else { return [] }
        let rows = try store.query("""
            SELECT id, session_id, role, content, reasoning_content, model, timestamp
            FROM ai_messages
            WHERE session_id = ?
            ORDER BY timestamp ASC;
            """, parameters: [.text(sessionID)])
        return rows.compactMap { row in
            guard let id = row.text("id"),
                  let sid = row.text("session_id"),
                  let roleRaw = row.text("role"),
                  let role = AIMessageRole(rawValue: roleRaw),
                  let content = row.text("content") else { return nil }
            return AIMessage(
                id: id,
                sessionID: sid,
                role: role,
                content: content,
                reasoningContent: row.text("reasoning_content"),
                model: row.text("model"),
                timestamp: Date(timeIntervalSince1970: row.double("timestamp") ?? 0)
            )
        }
    }

    public func appendMessage(_ message: AIMessage) throws {
        guard let store else { return }
        try store.execute("""
            INSERT INTO ai_messages (id, session_id, role, content, reasoning_content, model, timestamp)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                content = excluded.content,
                reasoning_content = excluded.reasoning_content;
            """, parameters: [
            .text(message.id),
            .text(message.sessionID),
            .text(message.role.rawValue),
            .text(message.content),
            message.reasoningContent.map { .text($0) } ?? .null,
            message.model.map { .text($0) } ?? .null,
            .double(message.timestamp.timeIntervalSince1970)
        ])
    }

    public func exportSessionMarkdown(sessionID: String) throws -> String {
        let sess = try session(id: sessionID)
        let messages = try loadMessages(sessionID: sessionID)
        var lines: [String] = []
        if let sess {
            lines.append("# \(sess.title)")
            lines.append("")
            lines.append("*Model:* `\(sess.model)`")
            lines.append("")
        }
        for msg in messages {
            let speaker = msg.role == .user ? "Me" : (msg.role == .assistant ? "Assistant" : "System")
            lines.append("## \(speaker)")
            if let reasoning = msg.reasoningContent, !reasoning.isEmpty {
                lines.append("<details><summary>Reasoning</summary>\n\n\(reasoning)\n\n</details>\n")
            }
            lines.append(msg.content)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Streaming Chat Request (SSE OpenAI / DeepSeek)

    public func stopStreaming() {
        lock.lock()
        let task = activeTask
        activeTask = nil
        lock.unlock()
        task?.cancel()
    }

    /// Sends a user message in `sessionID` and streams SSE chunks (`delta.content` + DeepSeek `delta.reasoning_content`).
    public func streamMessage(
        _ userText: String,
        in sessionID: String,
        overrideModel: String? = nil
    ) -> AsyncThrowingStream<AIStreamDelta, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        throw AIChatError.emptyMessage
                    }

                    let cfg = self.configuration
                    let state = cfg.setupState
                    guard state.isConfigured, let endpointURL = cfg.resolvedEndpointURL else {
                        throw AIChatError.notConfigured(state)
                    }

                    var currentSession = try self.session(id: sessionID) ?? AIChatSession(
                        id: sessionID,
                        title: String(trimmed.prefix(40)),
                        model: overrideModel ?? cfg.model
                    )
                    if currentSession.title == "New Conversation" {
                        currentSession.title = String(trimmed.prefix(40))
                    }
                    let modelToUse = overrideModel ?? (cfg.model.isEmpty ? currentSession.model : cfg.model)
                    currentSession.model = modelToUse
                    currentSession.updatedAt = Date()
                    try self.saveSession(currentSession)

                    let priorMessages = try self.loadMessages(sessionID: currentSession.id)
                    let userMsg = AIMessage(sessionID: currentSession.id, role: .user, content: trimmed, model: modelToUse)
                    try self.appendMessage(userMsg)

                    var apiMessages: [[String: String]] = []
                    if !currentSession.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        apiMessages.append(["role": "system", "content": currentSession.systemPrompt])
                    }
                    for m in priorMessages where m.role != .system {
                        apiMessages.append(["role": m.role.rawValue, "content": m.content])
                    }
                    apiMessages.append(["role": "user", "content": trimmed])

                    var req = URLRequest(url: endpointURL)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !key.isEmpty {
                        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                    }
                    let payload: [String: Any] = [
                        "model": modelToUse,
                        "messages": apiMessages,
                        "stream": true,
                        "temperature": cfg.temperature
                    ]
                    req.httpBody = try JSONSerialization.data(withJSONObject: payload)

                    let (lineStream, http) = try await self.transport.bytes(for: req)
                    guard (200..<300).contains(http.statusCode) else {
                        throw HTTPTransportError.httpStatus(http.statusCode, "Chat API returned status \(http.statusCode)")
                    }

                    var accContent = ""
                    var accReasoning = ""
                    var lastFinishReason: String?

                    for try await rawLine in lineStream {
                        if Task.isCancelled { break }
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !line.isEmpty, line.hasPrefix("data:") else { continue }
                        let dataStr = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if dataStr == "[DONE]" {
                            continuation.yield(AIStreamDelta(
                                contentDelta: "",
                                reasoningDelta: "",
                                accumulatedContent: accContent,
                                accumulatedReasoning: accReasoning,
                                finishReason: lastFinishReason ?? "stop",
                                isDone: true
                            ))
                            break
                        }

                        if let chunk = Self.parseSSEChunk(dataStr) {
                            accContent += chunk.contentDelta
                            accReasoning += chunk.reasoningDelta
                            if let fr = chunk.finishReason {
                                lastFinishReason = fr
                            }
                            continuation.yield(AIStreamDelta(
                                contentDelta: chunk.contentDelta,
                                reasoningDelta: chunk.reasoningDelta,
                                accumulatedContent: accContent,
                                accumulatedReasoning: accReasoning,
                                finishReason: chunk.finishReason,
                                isDone: false
                            ))
                        }
                    }

                    if !accContent.isEmpty || !accReasoning.isEmpty {
                        let assistantMsg = AIMessage(
                            sessionID: currentSession.id,
                            role: .assistant,
                            content: accContent,
                            reasoningContent: accReasoning.isEmpty ? nil : accReasoning,
                            model: modelToUse
                        )
                        try self.appendMessage(assistantMsg)
                        currentSession.updatedAt = Date()
                        try self.saveSession(currentSession)
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            self.lock.lock()
            self.activeTask = task
            self.lock.unlock()

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Convenience non-streaming helper collecting all streamed deltas into the final `AIMessage`.
    public func sendMessageAndCollect(
        _ userText: String,
        in sessionID: String,
        overrideModel: String? = nil
    ) async throws -> AIMessage {
        var finalContent = ""
        var finalReasoning = ""
        for try await delta in streamMessage(userText, in: sessionID, overrideModel: overrideModel) {
            finalContent = delta.accumulatedContent
            finalReasoning = delta.accumulatedReasoning
        }
        return AIMessage(
            sessionID: sessionID,
            role: .assistant,
            content: finalContent,
            reasoningContent: finalReasoning.isEmpty ? nil : finalReasoning,
            model: overrideModel ?? configuration.model
        )
    }

    public static func parseSSEChunk(_ jsonString: String) -> (contentDelta: String, reasoningDelta: String, finishReason: String?)? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }
        let finishReason = first["finish_reason"] as? String
        let delta = first["delta"] as? [String: Any]
        let message = first["message"] as? [String: Any]
        let source = delta ?? message ?? [:]
        let content = source["content"] as? String ?? ""
        let reasoning = source["reasoning_content"] as? String ?? ""
        return (content, reasoning, finishReason)
    }
}
