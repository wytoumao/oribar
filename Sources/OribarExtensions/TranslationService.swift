import AVFoundation
import CryptoKit
import Foundation
import OribarCore
import NaturalLanguage

// MARK: - HTTP Transport Abstraction

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse)
}

public enum HTTPTransportError: Error, LocalizedError, Sendable {
    case invalidResponse
    case httpStatus(Int, String)
    case missingCredentials(String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid HTTP response"
        case .httpStatus(let code, let body):
            return "HTTP \(code): \(body)"
        case .missingCredentials(let detail):
            return "Missing credentials: \(detail)"
        case .decodingFailed(let detail):
            return "Failed to decode response: \(detail)"
        }
    }
}

public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
    public static let shared = URLSessionHTTPTransport()

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HTTPTransportError.invalidResponse
        }
        return (data, http)
    }

    public func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
        let (asyncBytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HTTPTransportError.invalidResponse
        }
        if !(200..<300).contains(http.statusCode) {
            var errorBody = ""
            for try await line in asyncBytes.lines {
                errorBody += line + "\n"
                if errorBody.count > 2048 { break }
            }
            throw HTTPTransportError.httpStatus(http.statusCode, errorBody.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let stream = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in asyncBytes.lines {
                        if Task.isCancelled { break }
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
        return (stream, http)
    }
}

// MARK: - Language Enumeration & Auto Detection

public enum TranslationLanguage: String, Codable, Hashable, Sendable, CaseIterable {
    case auto = "auto"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"
    case de = "de"
    case es = "es"
    case ru = "ru"
    case it = "it"
    case pt = "pt"
    case ar = "ar"
    case th = "th"
    case vi = "vi"
    case nl = "nl"

    public var displayName: String {
        switch self {
        case .auto: return "Auto Detect"
        case .zhHans: return "Simplified Chinese"
        case .zhHant: return "Traditional Chinese"
        case .en: return "English"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        case .fr: return "French"
        case .de: return "German"
        case .es: return "Spanish"
        case .ru: return "Russian"
        case .it: return "Italian"
        case .pt: return "Portuguese"
        case .ar: return "Arabic"
        case .th: return "Thai"
        case .vi: return "Vietnamese"
        case .nl: return "Dutch"
        }
    }

    public var speechLocaleCode: String {
        switch self {
        case .auto, .en: return "en-US"
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .ja: return "ja-JP"
        case .ko: return "ko-KR"
        case .fr: return "fr-FR"
        case .de: return "de-DE"
        case .es: return "es-ES"
        case .ru: return "ru-RU"
        case .it: return "it-IT"
        case .pt: return "pt-BR"
        case .ar: return "ar-SA"
        case .th: return "th-TH"
        case .vi: return "vi-VN"
        case .nl: return "nl-NL"
        }
    }

    public var googleCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        default: return rawValue
        }
    }

    public var deepLCode: String {
        switch self {
        case .auto: return "AUTO"
        case .zhHans, .zhHant: return "ZH"
        case .en: return "EN"
        case .pt: return "PT-PT"
        default: return rawValue.uppercased()
        }
    }

    public var baiduCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans: return "zh"
        case .zhHant: return "cht"
        case .ja: return "jp"
        case .ko: return "kor"
        case .fr: return "fra"
        case .es: return "spa"
        case .ar: return "ara"
        case .vi: return "vie"
        default: return rawValue
        }
    }

    public var youdaoCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans: return "zh-CHS"
        case .zhHant: return "zh-CHT"
        default: return rawValue
        }
    }

    public var tencentCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans: return "zh"
        case .zhHant: return "zh-TW"
        default: return rawValue
        }
    }

    public var caiyunCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans, .zhHant: return "zh"
        case .en: return "en"
        case .ja: return "ja"
        default: return "en"
        }
    }
}

public enum LanguageDetector {
    /// Detects the dominant language using Apple's `NaturalLanguage.NLLanguageRecognizer`
    /// augmented with Unicode script heuristics for short inputs.
    public static func detect(_ text: String) -> TranslationLanguage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .en }

        // Check Kana / Hangul first (unambiguous even in short phrases containing Kanji)
        if containsUnicodeRange(trimmed, ranges: [0x3040...0x309F, 0x30A0...0x30FF]) {
            return .ja
        }
        if containsUnicodeRange(trimmed, ranges: [0xAC00...0xD7AF, 0x1100...0x11FF]) {
            return .ko
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        if let dominant = recognizer.dominantLanguage {
            switch dominant {
            case .simplifiedChinese: return .zhHans
            case .traditionalChinese: return .zhHant
            case .english: return .en
            case .japanese: return .ja
            case .korean: return .ko
            case .french: return .fr
            case .german: return .de
            case .spanish: return .es
            case .russian: return .ru
            case .italian: return .it
            case .portuguese: return .pt
            case .arabic: return .ar
            case .thai: return .th
            case .vietnamese: return .vi
            case .dutch: return .nl
            default: break
            }
        }

        // Script fallback for 1-3 character Chinese or ASCII inputs
        if containsUnicodeRange(trimmed, ranges: [0x4E00...0x9FFF, 0x3400...0x4DBF]) {
            return .zhHans
        }
        if containsUnicodeRange(trimmed, ranges: [0x0400...0x04FF]) {
            return .ru
        }
        if containsUnicodeRange(trimmed, ranges: [0x0600...0x06FF]) {
            return .ar
        }
        return .en
    }

    public static func defaultTargetLanguage(for source: TranslationLanguage) -> TranslationLanguage {
        switch source {
        case .zhHans, .zhHant:
            return .en
        default:
            return .zhHans
        }
    }

    private static func containsUnicodeRange(_ text: String, ranges: [ClosedRange<UInt32>]) -> Bool {
        for scalar in text.unicodeScalars {
            for r in ranges where r.contains(scalar.value) {
                return true
            }
        }
        return false
    }
}

// MARK: - Identifier Case Converter (Oribar CMD+1..N varName copy formats)

public enum IdentifierCaseFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case original
    case camelCase   // varName
    case pascalCase  // VarName
    case snakeCase   // var_name
    case constantCase // VAR_NAME
    case kebabCase   // var-name

    public var displayName: String {
        switch self {
        case .original: return "Original"
        case .camelCase: return "varName"
        case .pascalCase: return "VarName"
        case .snakeCase: return "var_name"
        case .constantCase: return "VAR_NAME"
        case .kebabCase: return "var-name"
        }
    }

    public func convert(_ input: String) -> String {
        guard self != .original else { return input }
        let words = splitIntoWords(input)
        guard !words.isEmpty else { return input }

        switch self {
        case .original:
            return input
        case .camelCase:
            return words.enumerated().map { idx, w in
                idx == 0 ? w.lowercased() : capitalizedWord(w)
            }.joined()
        case .pascalCase:
            return words.map(capitalizedWord).joined()
        case .snakeCase:
            return words.map { $0.lowercased() }.joined(separator: "_")
        case .constantCase:
            return words.map { $0.uppercased() }.joined(separator: "_")
        case .kebabCase:
            return words.map { $0.lowercased() }.joined(separator: "-")
        }
    }

    private func capitalizedWord(_ word: String) -> String {
        guard let first = word.first else { return "" }
        return String(first).uppercased() + word.dropFirst().lowercased()
    }

    private func splitIntoWords(_ input: String) -> [String] {
        // Split camelCase boundaries and non-alphanumeric separators
        var tokens: [String] = []
        var current = ""
        for ch in input {
            if ch.isLetter || ch.isNumber {
                if ch.isUppercase && !current.isEmpty && (current.last?.isLowercase == true || current.last?.isNumber == true) {
                    tokens.append(current)
                    current = String(ch)
                } else {
                    current.append(ch)
                }
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}

// MARK: - Markdown-Preserving Translation Helper

public struct MarkdownShield: Hashable, Sendable {
    public let token: String
    public let original: String
}

public enum MarkdownTranslationPreserver {
    /// Checks whether a string contains notable Markdown formatting.
    public static func containsMarkdown(_ text: String) -> Bool {
        let patterns = [
            #"(?m)^#{1,6}\s+"#,
            #"```[\s\S]*?```"#,
            #"`[^`\n]+`"#,
            #"\*\*[^*\n]+\*\*"#,
            #"\[[^\]]+\]\([^)]+\)"#,
            #"(?m)^>\s+"#,
            #"(?m)^[-*+]\s+"#,
            #"(?m)^\d+\.\s+"#
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// Translates Markdown line-by-line / block-by-block while preserving fenced code blocks,
    /// inline code spans, link/image URLs, LaTeX math, heading markers, blockquotes, and list prefixes.
    public static func translatePreservingMarkdown(
        _ markdown: String,
        translateSegment: @Sendable (String) async throws -> String
    ) async throws -> String {
        let lines = markdown.components(separatedBy: "\n")
        var outputLines: [String] = []
        var inFencedCodeBlock = false
        var fenceDelimiter = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = trimmed.hasPrefix("```") ? "```" : "~~~"
                if !inFencedCodeBlock {
                    inFencedCodeBlock = true
                    fenceDelimiter = marker
                } else if marker == fenceDelimiter {
                    inFencedCodeBlock = false
                    fenceDelimiter = ""
                }
                outputLines.append(line)
                continue
            }

            if inFencedCodeBlock || trimmed.isEmpty {
                outputLines.append(line)
                continue
            }

            // Preserve leading Markdown structural markers (`# `, `> `, `- `, `1. `, `- [ ] `)
            let (prefix, body) = splitMarkdownLinePrefix(line)
            if body.trimmingCharacters(in: .whitespaces).isEmpty {
                outputLines.append(line)
                continue
            }

            // Shield inline code, LaTeX, and link/image URLs
            let (shieldedBody, shields) = shieldInlineMarkdown(body)
            if shieldedBody.trimmingCharacters(in: .whitespaces).isEmpty {
                outputLines.append(line)
                continue
            }

            let translatedBody = try await translateSegment(shieldedBody)
            let restoredBody = restoreInlineMarkdown(translatedBody, shields: shields)
            outputLines.append(prefix + restoredBody)
        }

        return outputLines.joined(separator: "\n")
    }

    public static func splitMarkdownLinePrefix(_ line: String) -> (prefix: String, body: String) {
        let patterns = [
            #"^(\s*(?:>\s*)+)"#,
            #"^(\s*#{1,6}\s+)"#,
            #"^(\s*[-*+]\s+\[[ xX]\]\s+)"#,
            #"^(\s*[-*+]\s+)"#,
            #"^(\s*\d+\.\s+)"#
        ]
        var remaining = line
        var accumulatedPrefix = ""
        var matchedAny = true
        while matchedAny {
            matchedAny = false
            for p in patterns {
                if let range = remaining.range(of: p, options: .regularExpression) {
                    accumulatedPrefix += String(remaining[range])
                    remaining = String(remaining[range.upperBound...])
                    matchedAny = true
                    break
                }
            }
        }
        return (accumulatedPrefix, remaining)
    }

    public static func shieldInlineMarkdown(_ text: String) -> (String, [MarkdownShield]) {
        var result = text
        var shields: [MarkdownShield] = []
        var counter = 0

        func replacePattern(_ pattern: String, keepGroup1AndShieldGroup2: Bool = false) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return }

            var mutable = result
            for m in matches.reversed() {
                if keepGroup1AndShieldGroup2, m.numberOfRanges >= 3,
                   let r2 = Range(m.range(at: 2), in: mutable) {
                    let originalURL = String(mutable[r2])
                    let token = "__ORB_URL_\(counter)__"
                    counter += 1
                    shields.append(MarkdownShield(token: token, original: originalURL))
                    mutable.replaceSubrange(r2, with: token)
                } else if let r = Range(m.range(at: 0), in: mutable) {
                    let original = String(mutable[r])
                    let token = "__ORB_CODE_\(counter)__"
                    counter += 1
                    shields.append(MarkdownShield(token: token, original: original))
                    mutable.replaceSubrange(r, with: token)
                }
            }
            result = mutable
        }

        // 1. Inline code spans
        replacePattern(#"`[^`\n]+`"#)
        // 2. Display / inline LaTeX math
        replacePattern(#"\$\$[^$]+\$\$"#)
        replacePattern(#"\$[^$\n]+\$"#)
        // 3. Markdown link/image URLs `[label](URL)` -> preserve URL, translate label
        replacePattern(#"(\!?\[[^\]]*\]\()([^)\s]+(?:\s+"[^"]*")?)(\))"# , keepGroup1AndShieldGroup2: true)

        return (result, shields)
    }

    public static func restoreInlineMarkdown(_ text: String, shields: [MarkdownShield]) -> String {
        var restored = text
        for shield in shields {
            restored = restored.replacingOccurrences(of: shield.token, with: shield.original)
            // Some translators add spaces around underscores/tokens
            let spaced = shield.token.replacingOccurrences(of: "__", with: "__ ")
            restored = restored.replacingOccurrences(of: spaced, with: shield.original)
        }
        return restored
    }
}

// MARK: - Models & Results

public struct TranslationRequest: Hashable, Sendable {
    public let text: String
    public let sourceLanguage: TranslationLanguage
    public let targetLanguage: TranslationLanguage
    public let preserveMarkdown: Bool

    public init(
        text: String,
        sourceLanguage: TranslationLanguage = .auto,
        targetLanguage: TranslationLanguage = .zhHans,
        preserveMarkdown: Bool = true
    ) {
        self.text = text
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.preserveMarkdown = preserveMarkdown
    }
}

public struct TranslationEngineResult: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let serviceIdentifier: String
    public let displayName: String
    public let detectedSourceLanguage: TranslationLanguage
    public let targetLanguage: TranslationLanguage
    public let translatedText: String
    public let isMarkdown: Bool
    public let errorMessage: String?
    public let needsConfiguration: Bool
    public let latencyMs: Int

    public var isSuccess: Bool {
        errorMessage == nil && !translatedText.isEmpty
    }

    public init(
        id: String = UUID().uuidString,
        serviceIdentifier: String,
        displayName: String,
        detectedSourceLanguage: TranslationLanguage,
        targetLanguage: TranslationLanguage,
        translatedText: String,
        isMarkdown: Bool = false,
        errorMessage: String? = nil,
        needsConfiguration: Bool = false,
        latencyMs: Int = 0
    ) {
        self.id = id
        self.serviceIdentifier = serviceIdentifier
        self.displayName = displayName
        self.detectedSourceLanguage = detectedSourceLanguage
        self.targetLanguage = targetLanguage
        self.translatedText = translatedText
        self.isMarkdown = isMarkdown
        self.errorMessage = errorMessage
        self.needsConfiguration = needsConfiguration
        self.latencyMs = latencyMs
    }
}

public struct TranslationHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let sourceText: String
    public let sourceLanguage: TranslationLanguage
    public let targetLanguage: TranslationLanguage
    public let results: [TranslationEngineResult]
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        sourceText: String,
        sourceLanguage: TranslationLanguage,
        targetLanguage: TranslationLanguage,
        results: [TranslationEngineResult],
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sourceText = sourceText
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.results = results
        self.timestamp = timestamp
    }
}

// MARK: - Provider Signing Helpers (Exposed for Testing & Verification)

public enum TranslationCryptoSigner {
    /// Baidu Fanyi MD5 signature: `md5(appID + query + salt + secretKey)` lowercase hex.
    public static func baiduSign(appID: String, query: String, salt: String, secretKey: String) -> String {
        let raw = appID + query + salt + secretKey
        let digest = Insecure.MD5.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Youdao v3 SHA256 signature:
    /// `input = q.count <= 20 ? q : q.prefix(10) + "\(q.count)" + q.suffix(10)`
    /// `sha256(appKey + input + salt + curtime + appSecret)` lowercase hex.
    public static func youdaoTruncate(_ query: String) -> String {
        let chars = Array(query)
        guard chars.count > 20 else { return query }
        let prefix = String(chars.prefix(10))
        let suffix = String(chars.suffix(10))
        return "\(prefix)\(chars.count)\(suffix)"
    }

    public static func youdaoSign(appKey: String, query: String, salt: String, curtime: String, appSecret: String) -> String {
        let input = youdaoTruncate(query)
        let raw = appKey + input + salt + curtime + appSecret
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Tencent Cloud TC3-HMAC-SHA256 Authorization header generator.
    public static func tencentTC3Authorization(
        secretID: String,
        secretKey: String,
        host: String = "tmt.tencentcloudapi.com",
        service: String = "tmt",
        payloadData: Data,
        timestamp: Int64
    ) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateString = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))

        let payloadHash = sha256Hex(payloadData)
        let canonicalHeaders = "content-type:application/json; charset=utf-8\nhost:\(host)\n"
        let signedHeaders = "content-type;host"
        let canonicalRequest = "POST\n/\n\n\(canonicalHeaders)\n\(signedHeaders)\n\(payloadHash)"
        let hashedCanonicalRequest = sha256Hex(Data(canonicalRequest.utf8))

        let credentialScope = "\(dateString)/\(service)/tc3_request"
        let stringToSign = "TC3-HMAC-SHA256\n\(timestamp)\n\(credentialScope)\n\(hashedCanonicalRequest)"

        let secretDate = hmacSHA256(key: Data("TC3\(secretKey)".utf8), message: Data(dateString.utf8))
        let secretService = hmacSHA256(key: secretDate, message: Data(service.utf8))
        let secretSigning = hmacSHA256(key: secretService, message: Data("tc3_request".utf8))
        let signatureBytes = hmacSHA256(key: secretSigning, message: Data(stringToSign.utf8))
        let signature = signatureBytes.map { String(format: "%02x", $0) }.joined()

        return "TC3-HMAC-SHA256 Credential=\(secretID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func hmacSHA256(key: Data, message: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symKey)
        return Data(mac)
    }
}

// MARK: - Provider Protocol & Built-In Offline Dictionary

public protocol TranslationEngineProvider: Sendable {
    var serviceIdentifier: String { get }
    func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult
}

/// Built-in offline bilingual dictionary & free web translator fallback so unconfigured environments
/// return useful word definitions (IPA + POS + examples in Markdown) and phrases without crashing.
public enum OfflineBilingualDictionary {
    public struct Entry: Sendable {
        public let word: String
        public let ukIPA: String
        public let usIPA: String
        public let definitions: [(pos: String, meaning: String)]
        public let exampleEN: String
        public let exampleZH: String
    }

    public static let entries: [String: Entry] = {
        let list: [Entry] = [
            Entry(word: "hello", ukIPA: "/həˈləʊ/", usIPA: "/həˈloʊ/", definitions: [("int.", "你好；喂"), ("n.", "问候，招呼")], exampleEN: "Hello, how can I help you today?", exampleZH: "你好，今天我有什么可以帮你的？"),
            Entry(word: "world", ukIPA: "/wɜːld/", usIPA: "/wɜːrld/", definitions: [("n.", "世界；地球；领域")], exampleEN: "Hello, world!", exampleZH: "你好，世界！"),
            Entry(word: "search", ukIPA: "/sɜːtʃ/", usIPA: "/sɜːrtʃ/", definitions: [("v.", "搜索，查找"), ("n.", "搜寻，检索")], exampleEN: "Press Option+Space to search files instantly.", exampleZH: "按下 Option+Space 即可即时搜索文件。"),
            Entry(word: "clipboard", ukIPA: "/ˈklɪpbɔːd/", usIPA: "/ˈklɪpbɔːrd/", definitions: [("n.", "剪贴板；带夹写字板")], exampleEN: "Copied text is saved to your clipboard history.", exampleZH: "复制的文本会保存到你的剪贴板历史中。"),
            Entry(word: "translate", ukIPA: "/trænsˈleɪt/", usIPA: "/trænsˈleɪt/", definitions: [("v.", "翻译，转化；解释")], exampleEN: "Translate selected text with one shortcut.", exampleZH: "使用一个快捷键即可翻译选中的文本。"),
            Entry(word: "screenshot", ukIPA: "/ˈskriːnʃɒt/", usIPA: "/ˈskriːnʃɑːt/", definitions: [("n.", "屏幕截图"), ("v.", "截取屏幕")], exampleEN: "Take a screenshot and annotate it.", exampleZH: "截取屏幕画面并进行标注。"),
            Entry(word: "shortcut", ukIPA: "/ˈʃɔːtkʌt/", usIPA: "/ˈʃɔːrtkʌt/", definitions: [("n.", "快捷键；捷径")], exampleEN: "Assign a global shortcut for quick launch.", exampleZH: "为快速启动分配全局快捷键。"),
            Entry(word: "window", ukIPA: "/ˈwɪndəʊ/", usIPA: "/ˈwɪndoʊ/", definitions: [("n.", "窗口；窗户")], exampleEN: "Tile the active window to the left half.", exampleZH: "将当前窗口平铺到屏幕左半边。"),
            Entry(word: "algorithm", ukIPA: "/ˈælɡərɪðəm/", usIPA: "/ˈælɡərɪðəm/", definitions: [("n.", "算法，运算法则")], exampleEN: "Frecency ranking improves search accuracy.", exampleZH: "Frecency 排序算法提升了搜索准确度。"),
            Entry(word: "database", ukIPA: "/ˈdeɪtəbeɪs/", usIPA: "/ˈdeɪtəbeɪs/", definitions: [("n.", "数据库，资料库")], exampleEN: "History entries are stored in a local SQLite database.", exampleZH: "历史记录存储在本地 SQLite 数据库中。"),
            Entry(word: "network", ukIPA: "/ˈnetwɜːk/", usIPA: "/ˈnetwɜːrk/", definitions: [("n.", "网络；网状系统")], exampleEN: "Check local network interfaces and IP address.", exampleZH: "检查本地网络接口和 IP 地址。"),
            Entry(word: "process", ukIPA: "/ˈprəʊses/", usIPA: "/ˈprɑːses/", definitions: [("n.", "进程；过程"), ("v.", "处理，加工")], exampleEN: "Terminate a hung background process.", exampleZH: "终止无响应的后台进程。"),
            Entry(word: "settings", ukIPA: "/ˈsetɪŋz/", usIPA: "/ˈsetɪŋz/", definitions: [("n.", "设置，偏好配置")], exampleEN: "Open Settings to customize themes.", exampleZH: "打开设置以自定义主题。"),
            Entry(word: "snippet", ukIPA: "/ˈsnɪpɪt/", usIPA: "/ˈsnɪpɪt/", definitions: [("n.", "代码片段；文本片段")], exampleEN: "Expand dynamic date placeholders in a snippet.", exampleZH: "在文本片段中展开动态日期占位符。"),
            Entry(word: "history", ukIPA: "/ˈhɪstri/", usIPA: "/ˈhɪstəri/", definitions: [("n.", "历史；历史记录")], exampleEN: "Browse your recent translation history.", exampleZH: "浏览你最近的翻译历史记录。"),
            Entry(word: "markdown", ukIPA: "/ˈmɑːkdaʊn/", usIPA: "/ˈmɑːrkdaʊn/", definitions: [("n.", "Markdown 轻量级标记语言")], exampleEN: "Preserve Markdown formatting while translating.", exampleZH: "在翻译时保留 Markdown 格式。")
        ]
        var dict: [String: Entry] = [:]
        for item in list {
            dict[item.word.lowercased()] = item
        }
        return dict
    }()

    public static let phraseMap: [String: String] = [
        "hello": "你好",
        "hello world": "你好，世界",
        "hello, world": "你好，世界",
        "good morning": "早上好",
        "thank you": "谢谢你",
        "goodbye": "再见",
        "search": "搜索",
        "clipboard": "剪贴板",
        "screenshot": "截图",
        "translate": "翻译",
        "settings": "设置",
        "你好": "Hello",
        "你好世界": "Hello, world",
        "你好，世界": "Hello, world",
        "谢谢": "Thank you",
        "搜索": "Search",
        "剪贴板": "Clipboard",
        "截图": "Screenshot",
        "翻译": "Translate",
        "设置": "Settings",
        "早上好": "Good morning",
        "再见": "Goodbye"
    ]

    public static func formatDictionaryMarkdown(_ entry: Entry) -> String {
        var lines: [String] = []
        lines.append("**\(entry.word)**  `US \(entry.usIPA)` · `UK \(entry.ukIPA)`")
        for def in entry.definitions {
            lines.append("- *\(def.pos)* \(def.meaning)")
        }
        lines.append("")
        lines.append("> \(entry.exampleEN)")
        lines.append("> \(entry.exampleZH)")
        return lines.joined(separator: "\n")
    }

    public static func fallbackTranslate(_ text: String, to target: TranslationLanguage) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if let entry = entries[lower], (target == .zhHans || target == .zhHant) {
            return formatDictionaryMarkdown(entry)
        }
        if let mapped = phraseMap[lower] ?? phraseMap[trimmed] {
            return mapped
        }
        return nil
    }

    /// Concise plain-text translation without phonetics, POS tags, examples, or Markdown markers.
    public static func conciseTranslate(_ text: String, to target: TranslationLanguage) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if let mapped = phraseMap[lower] ?? phraseMap[trimmed] {
            return mapped
        }
        if let entry = entries[lower], (target == .zhHans || target == .zhHant),
           let firstMeaning = entry.definitions.first?.meaning {
            return primarySense(from: firstMeaning)
        }
        return nil
    }

    /// Strips dictionary Markdown formatting down to concise translated text for screenshot overlays.
    public static func stripDictionaryMarkdown(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        for line in lines where line.hasPrefix("- *") {
            if let closeStar = line.range(of: "* ") {
                let meaning = String(line[closeStar.upperBound...]).trimmingCharacters(in: .whitespaces)
                let cleaned = primarySense(from: meaning)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func primarySense(from meaning: String) -> String {
        let separators = CharacterSet(charactersIn: "；，;,")
        return meaning.components(separatedBy: separators).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? meaning
    }
}

// MARK: - Built-In & All Provider Implementations

public struct BuiltInTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier: String
    public let allowFreeWebFallback: Bool

    public init(serviceIdentifier: String = "aiDictionary", allowFreeWebFallback: Bool = true) {
        self.serviceIdentifier = serviceIdentifier
        self.allowFreeWebFallback = allowFreeWebFallback
    }

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Single-word dictionary fast-path matching `AI Dictionary` (Markdown only when requested)
        if serviceIdentifier == "aiDictionary",
           request.preserveMarkdown,
           !trimmed.contains("\n"),
           trimmed.split(whereSeparator: \.isWhitespace).count <= 2,
           let entry = OfflineBilingualDictionary.entries[trimmed.lowercased()],
           (resolvedTarget == .zhHans || resolvedTarget == .zhHant) {
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: OfflineBilingualDictionary.formatDictionaryMarkdown(entry),
                isMarkdown: true,
                latencyMs: elapsedMs(since: start)
            )
        }

        // If OpenAI/custom API key is configured on aiDictionary, use LLM prompt
        if let apiKey = config.apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let llm = OpenAITranslateProvider(serviceIdentifier: config.serviceIdentifier)
            return await llm.translate(
                request: request,
                detectedSource: detectedSource,
                resolvedTarget: resolvedTarget,
                config: config,
                transport: transport
            )
        }

        // Free web fallback via Google GTX (or offline bilingual dictionary if offline)
        if allowFreeWebFallback {
            if let gtxTranslated = try? await translateViaFreeWeb(
                text: request.text,
                from: detectedSource,
                to: resolvedTarget,
                preserveMarkdown: request.preserveMarkdown,
                transport: transport
            ), !gtxTranslated.isEmpty {
                return TranslationEngineResult(
                    serviceIdentifier: config.serviceIdentifier,
                    displayName: config.displayName,
                    detectedSourceLanguage: detectedSource,
                    targetLanguage: resolvedTarget,
                    translatedText: gtxTranslated,
                    isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(gtxTranslated),
                    latencyMs: elapsedMs(since: start)
                )
            }
        }

        if !request.preserveMarkdown,
           let concise = OfflineBilingualDictionary.conciseTranslate(trimmed, to: resolvedTarget) {
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: concise,
                isMarkdown: false,
                latencyMs: elapsedMs(since: start)
            )
        }

        if let offline = OfflineBilingualDictionary.fallbackTranslate(trimmed, to: resolvedTarget) {
            let finalOffline = request.preserveMarkdown ? offline : OfflineBilingualDictionary.stripDictionaryMarkdown(offline)
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: finalOffline,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(finalOffline),
                latencyMs: elapsedMs(since: start)
            )
        }

        // Graceful unconfigured fallback (never crashes)
        return TranslationEngineResult(
            serviceIdentifier: config.serviceIdentifier,
            displayName: config.displayName,
            detectedSourceLanguage: detectedSource,
            targetLanguage: resolvedTarget,
            translatedText: "[\(resolvedTarget.displayName)] \(trimmed)",
            isMarkdown: false,
            errorMessage: "Offline fallback (configure API key or connect to network for live translation)",
            needsConfiguration: true,
            latencyMs: elapsedMs(since: start)
        )
    }

    private func translateViaFreeWeb(
        text: String,
        from: TranslationLanguage,
        to: TranslationLanguage,
        preserveMarkdown: Bool,
        transport: HTTPTransport
    ) async throws -> String {
        let performCall: @Sendable (String) async throws -> String = { segment in
            var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
            comps.queryItems = [
                URLQueryItem(name: "client", value: "gtx"),
                URLQueryItem(name: "sl", value: from.googleCode),
                URLQueryItem(name: "tl", value: to.googleCode),
                URLQueryItem(name: "dt", value: "t"),
                URLQueryItem(name: "q", value: segment)
            ]
            var req = URLRequest(url: comps.url!)
            req.timeoutInterval = 5.0
            let (data, http) = try await transport.data(for: req)
            guard (200..<300).contains(http.statusCode) else {
                throw HTTPTransportError.httpStatus(http.statusCode, "Google free endpoint failed")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = json.first as? [Any] else {
                throw HTTPTransportError.decodingFailed("Unexpected GTX JSON")
            }
            let pieces = sentences.compactMap { ($0 as? [Any])?.first as? String }
            return pieces.joined()
        }

        if preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(text) {
            return try await MarkdownTranslationPreserver.translatePreservingMarkdown(text, translateSegment: performCall)
        }
        return try await performCall(text)
    }
}

public struct AppleLocalTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "appleViaShortcuts"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        // Check whether Apple Shortcut "Oribar Translation" exists locally; never block UI or prompt interactively
        let shortcutName: String? = await {
            if await checkShortcutExists(named: "Oribar Translation") {
                return "Oribar Translation"
            }
            return nil
        }()
        if let shortcutName,
           let output = await runShortcut(named: shortcutName, input: request.text),
           !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: output.trimmingCharacters(in: .whitespacesAndNewlines),
                isMarkdown: false,
                latencyMs: elapsedMs(since: start)
            )
        }

        return TranslationEngineResult(
            serviceIdentifier: config.serviceIdentifier,
            displayName: config.displayName,
            detectedSourceLanguage: detectedSource,
            targetLanguage: resolvedTarget,
            translatedText: "",
            errorMessage: "Install the 'Oribar Translation' shortcut in Apple Shortcuts to enable local Apple Translate.",
            needsConfiguration: true,
            latencyMs: elapsedMs(since: start)
        )
    }

    private func checkShortcutExists(named name: String) async -> Bool {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/shortcuts") else { return false }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = ["list"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()
                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let text = String(data: data, encoding: .utf8) ?? ""
                    continuation.resume(returning: text.components(separatedBy: .newlines).contains(name))
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private func runShortcut(named name: String, input: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = ["run", name]
                let inPipe = Pipe()
                let outPipe = Pipe()
                process.standardInput = inPipe
                process.standardOutput = outPipe
                process.standardError = Pipe()
                do {
                    try process.run()
                    if let data = input.data(using: .utf8) {
                        inPipe.fileHandleForWriting.write(data)
                    }
                    try? inPipe.fileHandleForWriting.close()
                    process.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(returning: String(data: outData, encoding: .utf8))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

public struct GoogleTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "google"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        guard let apiKey = config.apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "Google Cloud Translate API key is required")
        }

        do {
            let result = try await runMaybeMarkdown(request: request) { segment in
                var comps = URLComponents(string: config.endpointURL ?? "https://translation.googleapis.com/language/translate/v2")!
                comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
                var req = URLRequest(url: comps.url!)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                var body: [String: Any] = [
                    "q": segment,
                    "target": resolvedTarget.googleCode,
                    "format": "text"
                ]
                if request.sourceLanguage != .auto {
                    body["source"] = request.sourceLanguage.googleCode
                }
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, http) = try await transport.data(for: req)
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                struct Response: Decodable {
                    struct Payload: Decodable {
                        struct Translation: Decodable { let translatedText: String }
                        let translations: [Translation]
                    }
                    let data: Payload
                }
                let decoded = try JSONDecoder().decode(Response.self, from: data)
                return decoded.data.translations.first?.translatedText ?? ""
            }
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: result,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }
}

public struct DeepLTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "deepL"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        guard let apiKey = config.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty else {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "DeepL API key is required")
        }

        do {
            let endpoint = config.endpointURL ?? (apiKey.hasSuffix(":fx")
                ? "https://api-free.deepl.com/v2/translate"
                : "https://api.deepl.com/v2/translate")
            let result = try await runMaybeMarkdown(request: request) { segment in
                var req = URLRequest(url: URL(string: endpoint)!)
                req.httpMethod = "POST"
                req.setValue("DeepL-Auth-Key \(apiKey)", forHTTPHeaderField: "Authorization")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                var body: [String: Any] = [
                    "text": [segment],
                    "target_lang": resolvedTarget.deepLCode
                ]
                if request.sourceLanguage != .auto {
                    body["source_lang"] = request.sourceLanguage.deepLCode
                }
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, http) = try await transport.data(for: req)
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                struct Response: Decodable {
                    struct Item: Decodable { let text: String }
                    let translations: [Item]
                }
                let decoded = try JSONDecoder().decode(Response.self, from: data)
                return decoded.translations.first?.text ?? ""
            }
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: result,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }
}

public struct BaiduTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "baidu"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        guard let appID = config.appID?.trimmingCharacters(in: .whitespacesAndNewlines), !appID.isEmpty,
              let secretKey = config.secretKey?.trimmingCharacters(in: .whitespacesAndNewlines), !secretKey.isEmpty else {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "Baidu APP ID and Secret Key are required")
        }

        do {
            let result = try await runMaybeMarkdown(request: request) { segment in
                let salt = String(Int.random(in: 100000...99999999))
                let sign = TranslationCryptoSigner.baiduSign(appID: appID, query: segment, salt: salt, secretKey: secretKey)
                var comps = URLComponents(string: config.endpointURL ?? "https://fanyi-api.baidu.com/api/trans/vip/translate")!
                comps.queryItems = [
                    URLQueryItem(name: "q", value: segment),
                    URLQueryItem(name: "from", value: request.sourceLanguage.baiduCode),
                    URLQueryItem(name: "to", value: resolvedTarget.baiduCode),
                    URLQueryItem(name: "appid", value: appID),
                    URLQueryItem(name: "salt", value: salt),
                    URLQueryItem(name: "sign", value: sign)
                ]
                var req = URLRequest(url: comps.url!)
                req.httpMethod = "GET"
                let (data, http) = try await transport.data(for: req)
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                struct Response: Decodable {
                    struct TransResult: Decodable { let dst: String }
                    let trans_result: [TransResult]?
                    let error_code: String?
                    let error_msg: String?
                }
                let decoded = try JSONDecoder().decode(Response.self, from: data)
                if let errCode = decoded.error_code {
                    throw HTTPTransportError.httpStatus(Int(errCode) ?? 500, decoded.error_msg ?? "Baidu API error")
                }
                return decoded.trans_result?.map(\.dst).joined(separator: "\n") ?? ""
            }
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: result,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }
}

public struct YoudaoTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "youdao"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        guard let appID = config.appID?.trimmingCharacters(in: .whitespacesAndNewlines), !appID.isEmpty,
              let appSecret = config.secretKey?.trimmingCharacters(in: .whitespacesAndNewlines), !appSecret.isEmpty else {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "Youdao APP ID and Secret Key are required")
        }

        do {
            let result = try await runMaybeMarkdown(request: request) { segment in
                let salt = UUID().uuidString
                let curtime = String(Int(Date().timeIntervalSince1970))
                let sign = TranslationCryptoSigner.youdaoSign(
                    appKey: appID,
                    query: segment,
                    salt: salt,
                    curtime: curtime,
                    appSecret: appSecret
                )

                var req = URLRequest(url: URL(string: config.endpointURL ?? "https://openapi.youdao.com/api")!)
                req.httpMethod = "POST"
                req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                var form = URLComponents()
                form.queryItems = [
                    URLQueryItem(name: "q", value: segment),
                    URLQueryItem(name: "from", value: request.sourceLanguage.youdaoCode),
                    URLQueryItem(name: "to", value: resolvedTarget.youdaoCode),
                    URLQueryItem(name: "appKey", value: appID),
                    URLQueryItem(name: "salt", value: salt),
                    URLQueryItem(name: "sign", value: sign),
                    URLQueryItem(name: "signType", value: "v3"),
                    URLQueryItem(name: "curtime", value: curtime)
                ]
                req.httpBody = form.percentEncodedQuery?.data(using: .utf8)
                let (data, http) = try await transport.data(for: req)
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                struct Response: Decodable {
                    let errorCode: String
                    let translation: [String]?
                }
                let decoded = try JSONDecoder().decode(Response.self, from: data)
                guard decoded.errorCode == "0" else {
                    throw HTTPTransportError.httpStatus(Int(decoded.errorCode) ?? 500, "Youdao errorCode \(decoded.errorCode)")
                }
                return decoded.translation?.joined(separator: "\n") ?? ""
            }
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: result,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }
}

public struct TencentTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "tencent"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        guard let secretID = config.appID?.trimmingCharacters(in: .whitespacesAndNewlines), !secretID.isEmpty,
              let secretKey = config.secretKey?.trimmingCharacters(in: .whitespacesAndNewlines), !secretKey.isEmpty else {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "Tencent Secret ID and Secret Key are required")
        }

        do {
            let result = try await runMaybeMarkdown(request: request) { segment in
                let host = "tmt.tencentcloudapi.com"
                let timestamp = Int64(Date().timeIntervalSince1970)
                let payloadObj: [String: Any] = [
                    "SourceText": segment,
                    "Source": request.sourceLanguage.tencentCode,
                    "Target": resolvedTarget.tencentCode,
                    "ProjectId": 0
                ]
                let payloadData = try JSONSerialization.data(withJSONObject: payloadObj)
                let authHeader = TranslationCryptoSigner.tencentTC3Authorization(
                    secretID: secretID,
                    secretKey: secretKey,
                    host: host,
                    payloadData: payloadData,
                    timestamp: timestamp
                )

                var req = URLRequest(url: URL(string: config.endpointURL ?? "https://tmt.tencentcloudapi.com")!)
                req.httpMethod = "POST"
                req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                req.setValue(host, forHTTPHeaderField: "Host")
                req.setValue("TextTranslate", forHTTPHeaderField: "X-TC-Action")
                req.setValue("2018-03-21", forHTTPHeaderField: "X-TC-Version")
                req.setValue(String(timestamp), forHTTPHeaderField: "X-TC-Timestamp")
                req.setValue("ap-guangzhou", forHTTPHeaderField: "X-TC-Region")
                req.setValue(authHeader, forHTTPHeaderField: "Authorization")
                req.httpBody = payloadData

                let (data, http) = try await transport.data(for: req)
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                struct Response: Decodable {
                    struct Inner: Decodable {
                        struct TCError: Decodable { let Code: String; let Message: String }
                        let TargetText: String?
                        let Error: TCError?
                    }
                    let Response: Inner
                }
                let decoded = try JSONDecoder().decode(Response.self, from: data)
                if let err = decoded.Response.Error {
                    throw HTTPTransportError.httpStatus(400, "\(err.Code): \(err.Message)")
                }
                return decoded.Response.TargetText ?? ""
            }
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: result,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }
}

public struct CaiyunTranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier = "caiyun"

    public init() {}

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        guard let token = (config.apiKey ?? config.secretKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "Caiyun API Token is required")
        }

        do {
            let result = try await runMaybeMarkdown(request: request) { segment in
                var req = URLRequest(url: URL(string: config.endpointURL ?? "https://api.interpreter.caiyunai.com/v1/translator")!)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("token \(token)", forHTTPHeaderField: "X-Authorization")
                let srcCode = request.sourceLanguage == .auto ? "auto" : detectedSource.caiyunCode
                let body: [String: Any] = [
                    "source": [segment],
                    "trans_type": "\(srcCode)2\(resolvedTarget.caiyunCode)",
                    "request_id": UUID().uuidString,
                    "detect": request.sourceLanguage == .auto
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, http) = try await transport.data(for: req)
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                struct Response: Decodable {
                    let target: [String]
                }
                let decoded = try JSONDecoder().decode(Response.self, from: data)
                return decoded.target.joined(separator: "\n")
            }
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: result,
                isMarkdown: request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }
}

public struct OpenAITranslateProvider: TranslationEngineProvider {
    public let serviceIdentifier: String

    public init(serviceIdentifier: String = "chatgpt") {
        self.serviceIdentifier = serviceIdentifier
    }

    public func translate(
        request: TranslationRequest,
        detectedSource: TranslationLanguage,
        resolvedTarget: TranslationLanguage,
        config: TranslateServiceConfig,
        transport: HTTPTransport
    ) async -> TranslationEngineResult {
        let start = Date()
        let apiKey = config.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let customEndpoint = config.endpointURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if apiKey.isEmpty && customEndpoint.isEmpty {
            return unconfiguredResult(config: config, source: detectedSource, target: resolvedTarget, message: "Configure OpenAI / DeepSeek API Key or Custom Endpoint")
        }

        let resolvedURL = Self.normalizedChatEndpoint(customEndpoint.isEmpty ? "https://api.openai.com/v1/chat/completions" : customEndpoint)
        let role = config.roleDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        let systemPrompt = (role?.isEmpty == false)
            ? role!
            : "You are a senior translator who translates accurately while preserving Markdown formatting, code blocks, and links."

        let template = config.promptTemplate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTemplate = (template?.isEmpty == false)
            ? template!
            : "Translate from {fromLang} to {toLang}. Preserve Markdown structure if present. Respond only with the translation.\n\n{text}"

        let prompt = rawTemplate
            .replacingOccurrences(of: "{fromLang}", with: detectedSource.displayName)
            .replacingOccurrences(of: "{toLang}", with: resolvedTarget.displayName)
            .replacingOccurrences(of: "{text}", with: request.text)

        do {
            var req = URLRequest(url: resolvedURL)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let payload: [String: Any] = [
                "model": config.model ?? "gpt-4o-mini",
                "temperature": 0.2,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": prompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, http) = try await transport.data(for: req)
            guard (200..<300).contains(http.statusCode) else {
                throw HTTPTransportError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            struct ChatResp: Decodable {
                struct Choice: Decodable {
                    struct Msg: Decodable { let content: String }
                    let message: Msg
                }
                let choices: [Choice]
            }
            let decoded = try JSONDecoder().decode(ChatResp.self, from: data)
            let text = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return TranslationEngineResult(
                serviceIdentifier: config.serviceIdentifier,
                displayName: config.displayName,
                detectedSourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                translatedText: text,
                isMarkdown: MarkdownTranslationPreserver.containsMarkdown(text),
                latencyMs: elapsedMs(since: start)
            )
        } catch {
            return errorResult(config: config, source: detectedSource, target: resolvedTarget, error: error, start: start)
        }
    }

    public static func normalizedChatEndpoint(_ raw: String) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed) ?? URL(string: "https://api.openai.com/v1/chat/completions")!
        }
        let noTrailingSlash = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        if noTrailingSlash.hasSuffix("/v1") || noTrailingSlash.contains("/compatible-mode/v1") {
            return URL(string: noTrailingSlash + "/chat/completions")!
        }
        return URL(string: noTrailingSlash + "/v1/chat/completions")!
    }
}

private func runMaybeMarkdown(
    request: TranslationRequest,
    segmentCall: @Sendable (String) async throws -> String
) async throws -> String {
    if request.preserveMarkdown && MarkdownTranslationPreserver.containsMarkdown(request.text) {
        return try await MarkdownTranslationPreserver.translatePreservingMarkdown(request.text, translateSegment: segmentCall)
    }
    return try await segmentCall(request.text)
}

private func unconfiguredResult(
    config: TranslateServiceConfig,
    source: TranslationLanguage,
    target: TranslationLanguage,
    message: String
) -> TranslationEngineResult {
    TranslationEngineResult(
        serviceIdentifier: config.serviceIdentifier,
        displayName: config.displayName,
        detectedSourceLanguage: source,
        targetLanguage: target,
        translatedText: "",
        errorMessage: message,
        needsConfiguration: true
    )
}

private func errorResult(
    config: TranslateServiceConfig,
    source: TranslationLanguage,
    target: TranslationLanguage,
    error: Error,
    start: Date
) -> TranslationEngineResult {
    TranslationEngineResult(
        serviceIdentifier: config.serviceIdentifier,
        displayName: config.displayName,
        detectedSourceLanguage: source,
        targetLanguage: target,
        translatedText: "",
        errorMessage: error.localizedDescription,
        needsConfiguration: false,
        latencyMs: elapsedMs(since: start)
    )
}

private func elapsedMs(since start: Date) -> Int {
    max(0, Int(Date().timeIntervalSince(start) * 1000))
}

// MARK: - TTS Pronunciation Wrapper (`AVSpeechSynthesizer`)

public final class SpeechSynthesizerService: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var _isSpeaking = false
    public var lastSpokenLanguageCode: String?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public var isSpeaking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isSpeaking
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        lock.lock()
        _isSpeaking = true
        lock.unlock()
    }

    public func speak(_ text: String, language: TranslationLanguage? = nil, rate: Float = AVSpeechUtteranceDefaultSpeechRate) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let resolvedLang = (language == nil || language == .auto) ? LanguageDetector.detect(trimmed) : language!
        let voiceCode = resolvedLang.speechLocaleCode

        stop()

        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        if let voice = AVSpeechSynthesisVoice(language: voiceCode) {
            utterance.voice = voice
        }

        lock.lock()
        lastSpokenLanguageCode = voiceCode
        _isSpeaking = true
        lock.unlock()

        synthesizer.speak(utterance)
    }

    public func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        lock.lock()
        _isSpeaking = false
        lock.unlock()
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        lock.lock()
        _isSpeaking = false
        lock.unlock()
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        lock.lock()
        _isSpeaking = false
        lock.unlock()
    }
}

// MARK: - TranslationService Coordinator & History Persistence (`translateHistory_v2`)

public final class TranslationService: @unchecked Sendable {
    public static let historyKey = "translateHistory_v2"
    public static let maxHistoryCount = 100

    private let store: SQLiteStore?
    private let settingsStore: SettingsStore?
    private let transport: HTTPTransport
    private let providers: [String: TranslationEngineProvider]
    public let speechService: SpeechSynthesizerService

    private let lock = NSLock()
    private var cachedConfigs: [TranslateServiceConfig]

    public init(
        store: SQLiteStore? = nil,
        settingsStore: SettingsStore? = nil,
        transport: HTTPTransport = URLSessionHTTPTransport.shared,
        allowFreeWebFallback: Bool = true,
        speechService: SpeechSynthesizerService = SpeechSynthesizerService(),
        initialConfigs: [TranslateServiceConfig]? = nil
    ) {
        self.store = store
        self.settingsStore = settingsStore
        self.transport = transport
        self.speechService = speechService
        self.cachedConfigs = initialConfigs
            ?? settingsStore?.snapshot.translateServices
            ?? SettingsSnapshot.defaultTranslateServices

        let map: [String: TranslationEngineProvider] = [
            "aiDictionary": BuiltInTranslateProvider(serviceIdentifier: "aiDictionary", allowFreeWebFallback: allowFreeWebFallback),
            "builtIn": BuiltInTranslateProvider(serviceIdentifier: "builtIn", allowFreeWebFallback: allowFreeWebFallback),
            "appleViaShortcuts": AppleLocalTranslateProvider(),
            "google": GoogleTranslateProvider(),
            "deepL": DeepLTranslateProvider(),
            "baidu": BaiduTranslateProvider(),
            "youdao": YoudaoTranslateProvider(),
            "tencent": TencentTranslateProvider(),
            "caiyun": CaiyunTranslateProvider(),
            "chatgpt": OpenAITranslateProvider(serviceIdentifier: "chatgpt"),
            "oribarGemini": OpenAITranslateProvider(serviceIdentifier: "oribarGemini"),
            "oribarClaude": OpenAITranslateProvider(serviceIdentifier: "oribarClaude")
        ]
        self.providers = map
    }

    public func configuredServices() -> [TranslateServiceConfig] {
        if let settingsStore {
            return settingsStore.snapshot.translateServices
        }
        lock.lock()
        defer { lock.unlock() }
        return cachedConfigs
    }

    public func setConfiguredServices(_ configs: [TranslateServiceConfig]) {
        lock.lock()
        cachedConfigs = configs
        lock.unlock()
        settingsStore?.update { $0.translateServices = configs }
    }

    public func detectLanguage(_ text: String) -> TranslationLanguage {
        LanguageDetector.detect(text)
    }

    /// Translates `request` across all enabled engines in parallel using `withTaskGroup`,
    /// preserving Markdown structure and persisting successful results to `translateHistory_v2`.
    public func translate(
        _ request: TranslationRequest,
        saveToHistory: Bool = true
    ) async -> [TranslationEngineResult] {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let detectedSource = request.sourceLanguage == .auto
            ? LanguageDetector.detect(trimmed)
            : request.sourceLanguage

        let resolvedTarget: TranslationLanguage
        if request.sourceLanguage == .auto && request.targetLanguage == detectedSource {
            resolvedTarget = LanguageDetector.defaultTargetLanguage(for: detectedSource)
        } else if request.targetLanguage == .auto {
            resolvedTarget = LanguageDetector.defaultTargetLanguage(for: detectedSource)
        } else {
            resolvedTarget = request.targetLanguage
        }

        var enabled = configuredServices().filter(\.isEnabled)
        if enabled.isEmpty {
            enabled = [
                TranslateServiceConfig(
                    serviceIdentifier: "aiDictionary",
                    displayName: "AI Dictionary",
                    isEnabled: true
                )
            ]
        }

        let orderedResults = await withTaskGroup(of: (Int, TranslationEngineResult).self) { group in
            for (index, cfg) in enabled.enumerated() {
                let provider = providers[cfg.serviceIdentifier]
                    ?? OpenAITranslateProvider(serviceIdentifier: cfg.serviceIdentifier)
                let tp = self.transport
                group.addTask {
                    let res = await provider.translate(
                        request: request,
                        detectedSource: detectedSource,
                        resolvedTarget: resolvedTarget,
                        config: cfg,
                        transport: tp
                    )
                    return (index, res)
                }
            }

            var collected: [(Int, TranslationEngineResult)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }

        if saveToHistory {
            let entry = TranslationHistoryEntry(
                sourceText: trimmed,
                sourceLanguage: detectedSource,
                targetLanguage: resolvedTarget,
                results: orderedResults
            )
            try? appendHistory(entry)
        }

        return orderedResults
    }

    /// Clean async translation method for Screenshot Translate integration.
    public func translateForScreenshot(
        _ text: String,
        to targetLanguage: TranslationLanguage? = nil
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        let detected = LanguageDetector.detect(trimmed)
        let target = targetLanguage ?? LanguageDetector.defaultTargetLanguage(for: detected)
        if let concise = OfflineBilingualDictionary.conciseTranslate(trimmed, to: target) {
            return concise
        }
        let results = await translate(
            TranslationRequest(text: trimmed, sourceLanguage: .auto, targetLanguage: target, preserveMarkdown: false),
            saveToHistory: false
        )
        if let plain = results.first(where: { $0.isSuccess && !$0.isMarkdown }) {
            return OfflineBilingualDictionary.stripDictionaryMarkdown(plain.translatedText)
        }
        if let best = results.first(where: { $0.isSuccess }) {
            return OfflineBilingualDictionary.stripDictionaryMarkdown(best.translatedText)
        }
        return text
    }

    /// Returns a `@Sendable (String) async throws -> String` closure directly compatible with `OribarCapture`.
    public func makeScreenshotTranslator(
        targetLanguage: TranslationLanguage? = nil
    ) -> @Sendable (String) async throws -> String {
        return { [weak self] text in
            guard let self else { return text }
            return try await self.translateForScreenshot(text, to: targetLanguage)
        }
    }

    public func speak(_ text: String, language: TranslationLanguage? = nil) {
        speechService.speak(text, language: language)
    }

    public func stopSpeaking() {
        speechService.stop()
    }

    // MARK: - SQLite `translateHistory_v2` Persistence

    public func loadHistory() -> [TranslationHistoryEntry] {
        guard let store else { return [] }
        return (try? store.codable([TranslationHistoryEntry].self, forKey: Self.historyKey)) ?? []
    }

    public func appendHistory(_ entry: TranslationHistoryEntry) throws {
        guard let store else { return }
        var current = loadHistory()
        current.removeAll {
            $0.sourceText == entry.sourceText && $0.targetLanguage == entry.targetLanguage
        }
        current.insert(entry, at: 0)
        if current.count > Self.maxHistoryCount {
            current = Array(current.prefix(Self.maxHistoryCount))
        }
        try store.setCodable(current, forKey: Self.historyKey)
    }

    public func clearHistory() throws {
        guard let store else { return }
        try store.setValue(nil, forKey: Self.historyKey)
    }
}
