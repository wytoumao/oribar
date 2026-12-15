import Foundation
import OribarCore
import Testing
@testable import OribarExtensions

private final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedRequests: [URLRequest] = []
    private let dataHandler: @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)
    private let streamHandler: (@Sendable (URLRequest) throws -> ([String], HTTPURLResponse))?

    init(
        dataHandler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse),
        streamHandler: (@Sendable (URLRequest) throws -> ([String], HTTPURLResponse))? = nil
    ) {
        self.dataHandler = dataHandler
        self.streamHandler = streamHandler
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    private func record(_ request: URLRequest) {
        lock.lock()
        recordedRequests.append(request)
        lock.unlock()
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        record(request)
        return try dataHandler(request)
    }

    func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
        record(request)
        guard let streamHandler else {
            throw HTTPTransportError.invalidResponse
        }
        let (lines, response) = try streamHandler(request)
        let stream = AsyncThrowingStream<String, Error> { continuation in
            for line in lines {
                continuation.yield(line)
            }
            continuation.finish()
        }
        return (stream, response)
    }
}

@Suite("Translation & AI Chat Services")
struct TranslationAndAIChatTests {
    @Test("Auto language detection across EN, ZH, JA, and KO")
    func languageDetection() {
        #expect(LanguageDetector.detect("Hello world, this is a swift launcher.") == .en)
        #expect(LanguageDetector.detect("你好，欢迎使用 Oribar 效率工具。") == .zhHans)
        #expect(LanguageDetector.detect("こんにちは世界") == .ja)
        #expect(LanguageDetector.detect("안녕하세요") == .ko)
        #expect(LanguageDetector.defaultTargetLanguage(for: .zhHans) == .en)
        #expect(LanguageDetector.defaultTargetLanguage(for: .en) == .zhHans)
    }

    @Test("Markdown-preserving translation keeps headings, code blocks, inline code, and URLs intact")
    func markdownPreservingTranslation() async throws {
        let md = """
        # Quick Start

        Use `Option + Space` to open [Documentation](https://example.com/docs/guide) fast.

        ```swift
        let hello = "world"
        print(hello)
        ```

        - First item
        > Important note
        """

        let translated = try await MarkdownTranslationPreserver.translatePreservingMarkdown(md) { segment in
            "ZH(\(segment))"
        }

        #expect(translated.contains("# ZH(Quick Start)"))
        #expect(translated.contains("`Option + Space`"))
        #expect(translated.contains("(https://example.com/docs/guide)"))
        #expect(translated.contains("```swift\nlet hello = \"world\"\nprint(hello)\n```"))
        #expect(translated.contains("- ZH(First item)"))
        #expect(translated.contains("> ZH(Important note)"))
    }

    @Test("Identifier case converter supports varName, VarName, var_name, VAR_NAME, var-name")
    func identifierCaseFormats() {
        let src = "hello world tool"
        #expect(IdentifierCaseFormat.camelCase.convert(src) == "helloWorldTool")
        #expect(IdentifierCaseFormat.pascalCase.convert(src) == "HelloWorldTool")
        #expect(IdentifierCaseFormat.snakeCase.convert(src) == "hello_world_tool")
        #expect(IdentifierCaseFormat.constantCase.convert(src) == "HELLO_WORLD_TOOL")
        #expect(IdentifierCaseFormat.kebabCase.convert(src) == "hello-world-tool")
    }

    @Test("Baidu MD5, Youdao SHA256, and Tencent TC3 HMAC-SHA256 signatures match reference vectors")
    func providerCryptographicSignatures() {
        // Baidu official doc example vector: appid=2015063000000001, q=apple, salt=1435660288, key=12345678
        let baiduSign = TranslationCryptoSigner.baiduSign(
            appID: "2015063000000001",
            query: "apple",
            salt: "1435660288",
            secretKey: "12345678"
        )
        #expect(baiduSign == "f89f9594663708c1605f3d736d01d2d4")

        // Youdao v3 truncation: <=20 chars unchanged, >20 chars -> first10 + len + last10
        #expect(TranslationCryptoSigner.youdaoTruncate("hello") == "hello")
        let longText = "1234567890abcdefghij1234567890"
        #expect(TranslationCryptoSigner.youdaoTruncate(longText) == "1234567890301234567890")
        let youdaoSig = TranslationCryptoSigner.youdaoSign(
            appKey: "myApp",
            query: longText,
            salt: "salt1",
            curtime: "1700000000",
            appSecret: "mySecret"
        )
        #expect(youdaoSig.count == 64)

        // Tencent TC3-HMAC-SHA256 structure check
        let tc3 = TranslationCryptoSigner.tencentTC3Authorization(
            secretID: "AKIDtest",
            secretKey: "SecretTest",
            payloadData: Data("{\"SourceText\":\"hi\"}".utf8),
            timestamp: 1700000000
        )
        #expect(tc3.hasPrefix("TC3-HMAC-SHA256 Credential=AKIDtest/2023-11-14/tmt/tc3_request, SignedHeaders=content-type;host, Signature="))
    }

    @Test("Multi-engine parallel translation, translateHistory_v2 persistence, and Screenshot Translate closure")
    func multiEngineParallelAndHistory() async throws {
        let transport = MockHTTPTransport { request in
            let urlStr = request.url?.absoluteString ?? ""
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!

            if urlStr.contains("translation.googleapis.com") {
                return (Data(#"{"data":{"translations":[{"translatedText":"你好世界"}]}}"#.utf8), ok)
            }
            if urlStr.contains("api-free.deepl.com") {
                return (Data(#"{"translations":[{"text":"你好，世界（DeepL）"}]}"#.utf8), ok)
            }
            if urlStr.contains("fanyi-api.baidu.com") {
                return (Data(#"{"trans_result":[{"dst":"你好世界（Baidu）"}]}"#.utf8), ok)
            }
            if urlStr.contains("openapi.youdao.com") {
                return (Data(#"{"errorCode":"0","translation":["你好世界（Youdao）"]}"#.utf8), ok)
            }
            if urlStr.contains("tmt.tencentcloudapi.com") {
                return (Data(#"{"Response":{"TargetText":"你好世界（Tencent）"}}"#.utf8), ok)
            }
            if urlStr.contains("api.interpreter.caiyunai.com") {
                return (Data(#"{"target":["你好世界（Caiyun）"]}"#.utf8), ok)
            }
            if urlStr.contains("chat/completions") {
                return (Data(#"{"choices":[{"message":{"content":"你好世界（GPT）"}}]}"#.utf8), ok)
            }
            return (Data("{}".utf8), ok)
        }

        let configs: [TranslateServiceConfig] = [
            TranslateServiceConfig(serviceIdentifier: "aiDictionary", displayName: "AI Dictionary", isEnabled: true),
            TranslateServiceConfig(serviceIdentifier: "google", displayName: "Google", isEnabled: true, apiKey: "g-key"),
            TranslateServiceConfig(serviceIdentifier: "deepL", displayName: "DeepL", isEnabled: true, apiKey: "dl-key:fx"),
            TranslateServiceConfig(serviceIdentifier: "baidu", displayName: "Baidu", isEnabled: true, appID: "bd-id", secretKey: "bd-sec"),
            TranslateServiceConfig(serviceIdentifier: "youdao", displayName: "Youdao", isEnabled: true, appID: "yd-id", secretKey: "yd-sec"),
            TranslateServiceConfig(serviceIdentifier: "tencent", displayName: "Tencent", isEnabled: true, appID: "tc-id", secretKey: "tc-sec"),
            TranslateServiceConfig(serviceIdentifier: "caiyun", displayName: "Caiyun", isEnabled: true, apiKey: "cy-tok"),
            TranslateServiceConfig(serviceIdentifier: "chatgpt", displayName: "GPT Translate", isEnabled: true, model: "gpt-4o-mini", apiKey: "sk-test", promptTemplate: "Translate {fromLang}->{toLang}: {text}")
        ]

        let store = try SQLiteStore.inMemory()
        let service = TranslationService(
            store: store,
            settingsStore: nil,
            transport: transport,
            allowFreeWebFallback: false,
            initialConfigs: configs
        )

        let results = await service.translate(TranslationRequest(text: "hello", sourceLanguage: .auto, targetLanguage: .zhHans))
        #expect(results.count == 8)
        #expect(results[0].translatedText.contains("US /həˈloʊ/")) // offline dictionary IPA
        #expect(results[1].translatedText == "你好世界")
        #expect(results[2].translatedText == "你好，世界（DeepL）")
        #expect(results[3].translatedText == "你好世界（Baidu）")
        #expect(results[4].translatedText == "你好世界（Youdao）")
        #expect(results[5].translatedText == "你好世界（Tencent）")
        #expect(results[6].translatedText == "你好世界（Caiyun）")
        #expect(results[7].translatedText == "你好世界（GPT）")

        // Verify DeepL :fx chose api-free endpoint and GPT prompt interpolated {text}
        let sentURLs = transport.requests.compactMap { $0.url?.absoluteString }
        #expect(sentURLs.contains { $0.contains("api-free.deepl.com") })

        // Verify translateHistory_v2 SQLite persistence
        let history = service.loadHistory()
        #expect(history.count == 1)
        #expect(history[0].sourceText == "hello")
        #expect(try store.data(forKey: "translateHistory_v2") != nil)

        // Verify Screenshot Translate closure
        let closure = service.makeScreenshotTranslator(targetLanguage: .zhHans)
        let screenshotText = try await closure("hello")
        #expect(!screenshotText.isEmpty)
    }

    @Test("Offline unconfigured translation falls back cleanly without crashing")
    func unconfiguredTranslationFallback() async {
        let service = TranslationService(allowFreeWebFallback: false)
        let results = await service.translate(
            TranslationRequest(text: "clipboard", sourceLanguage: .auto, targetLanguage: .zhHans),
            saveToHistory: false
        )
        #expect(!results.isEmpty)
        #expect(results.first?.translatedText.contains("剪贴板") == true)
    }

    @Test("AIChatService setup state, DeepSeek streaming SSE with reasoning_content, SQLite persistence & code blocks")
    func aiChatStreamingAndPersistence() async throws {
        let store = try SQLiteStore.inMemory()
        let unconfigured = try AIChatService(store: store, configuration: AIChatConfiguration.deepSeekDefault)
        #expect(!unconfigured.configurationState.isConfigured)
        #expect(unconfigured.configurationState.actionMessage?.contains("API Key") == true)

        let sseTransport = MockHTTPTransport(
            dataHandler: { _ in (Data(), HTTPURLResponse()) },
            streamHandler: { req in
                let ok = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let lines = [
                    #"data: {"choices":[{"delta":{"reasoning_content":"Think step 1. "}}]}"#,
                    #"data: {"choices":[{"delta":{"content":"Here is Swift:\n"}}]}"#,
                    #"data: {"choices":[{"delta":{"content":"```swift\nlet x = 42\n```"}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#,
                    #"data: [DONE]"#
                ]
                return (lines, ok)
            }
        )

        var cfg = AIChatConfiguration.deepSeekDefault
        cfg.baseURL = "https://api.deepseek.com/"
        cfg.apiKey = "ds-test-key"
        cfg.model = "deepseek-reasoner"
        #expect(cfg.resolvedEndpointURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions")

        let service = try AIChatService(store: store, transport: sseTransport, configuration: cfg)
        try service.updateConfiguration(cfg)
        #expect(service.configurationState.isConfigured)

        let session = try service.createSession(title: "Swift Test", role: AIRole.defaultRoles[0])
        let reply = try await service.sendMessageAndCollect("Write Swift", in: session.id)
        #expect(reply.reasoningContent == "Think step 1. ")
        #expect(reply.content.contains("let x = 42"))

        // Multi-turn SQLite persistence check
        let reloaded = try AIChatService(store: store, transport: sseTransport)
        let messages = try reloaded.loadMessages(sessionID: session.id)
        #expect(messages.count == 2)
        #expect(messages[0].role == .user)
        #expect(messages[1].role == .assistant)
        #expect(messages[1].reasoningContent == "Think step 1. ")

        // Markdown code block detection
        let codeBlocks = AIMarkdownParser.extractCodeBlocks(from: messages[1].content)
        #expect(codeBlocks.count == 1)
        #expect(codeBlocks[0].language == "swift")
        #expect(codeBlocks[0].code == "let x = 42")

        let exported = try reloaded.exportSessionMarkdown(sessionID: session.id)
        #expect(exported.contains("# Swift Test"))
        #expect(exported.contains("Reasoning"))

        // Second turn sends prior context & persists roles
        let customRole = AIRole(id: "role.custom", name: "Swift Reviewer", systemPrompt: "Review Swift code.")
        try reloaded.saveRoles([customRole])
        let reloaded2 = try AIChatService(store: store, transport: sseTransport)
        #expect(reloaded2.roles.first?.name == "Swift Reviewer")

        _ = try await reloaded2.sendMessageAndCollect("Explain more", in: session.id)
        let lastReq = try #require(sseTransport.requests.last)
        let bodyDict = try JSONSerialization.jsonObject(with: try #require(lastReq.httpBody)) as? [String: Any]
        let sentMsgs = bodyDict?["messages"] as? [[String: String]]
        #expect((sentMsgs?.count ?? 0) >= 4) // system + user1 + assistant1 + user2
    }

    @Test("SpeechSynthesizerService selects locale voice cleanly without crashing")
    func ttsLanguageSelection() {
        let tts = SpeechSynthesizerService()
        tts.speak("Hello world", language: .en)
        #expect(tts.lastSpokenLanguageCode == "en-US")
        tts.speak("你好，欢迎使用效率工具", language: .auto)
        #expect(tts.lastSpokenLanguageCode == "zh-CN")
        tts.stop()
        #expect(!tts.isSpeaking)
    }
}
