import Foundation

/// 4 snippet categories in Oribar (`文本`, `源代码`, `脚本`, `AI 提示`).
public enum SnippetCategory: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case sourceCode
    case script
    case aiPrompt

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .sourceCode: return "Source Code"
        case .script: return "Script"
        case .aiPrompt: return "AI Prompt"
        }
    }

    public var chineseDisplayName: String {
        switch self {
        case .text: return "文本"
        case .sourceCode: return "源代码"
        case .script: return "脚本"
        case .aiPrompt: return "AI 提示"
        }
    }
}

/// Supported script languages for executable snippets.
public enum SnippetScriptLanguage: String, Codable, Hashable, Sendable, CaseIterable {
    case bash
    case appleScript
    case javascript
    case python3
    case ruby
    case swift

    public var displayName: String {
        switch self {
        case .bash: return "Bash"
        case .appleScript: return "AppleScript"
        case .javascript: return "JavaScript"
        case .python3: return "Python 3"
        case .ruby: return "Ruby"
        case .swift: return "Swift"
        }
    }
}

/// Script output disposition modes (`粘贴`, `拷贝`, `静默`, `顶部通知`).
public enum SnippetOutputMode: String, Codable, Hashable, Sendable, CaseIterable {
    case paste
    case copy
    case silent
    case topNotification

    public var displayName: String {
        switch self {
        case .paste: return "Paste"
        case .copy: return "Copy"
        case .silent: return "Silent"
        case .topNotification: return "Top Notification"
        }
    }

    public var chineseDisplayName: String {
        switch self {
        case .paste: return "粘贴"
        case .copy: return "拷贝"
        case .silent: return "静默"
        case .topNotification: return "顶部通知"
        }
    }
}

public struct SnippetGroup: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var colorHex: String
    public var sortOrder: Int
    public var isBuiltIn: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        colorHex: String = "#0088FE",
        sortOrder: Int = 0,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isBuiltIn = isBuiltIn
    }
}

public struct SnippetItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var content: String
    public var category: SnippetCategory
    public var codeLanguage: String?
    public var scriptLanguage: SnippetScriptLanguage?
    public var outputMode: SnippetOutputMode
    public var groupID: String?
    public var triggerKeyword: String?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var usageCount: Int
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        title: String,
        content: String,
        category: SnippetCategory = .text,
        codeLanguage: String? = nil,
        scriptLanguage: SnippetScriptLanguage? = nil,
        outputMode: SnippetOutputMode = .paste,
        groupID: String? = nil,
        triggerKeyword: String? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        usageCount: Int = 0,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.category = category
        self.codeLanguage = codeLanguage
        self.scriptLanguage = scriptLanguage
        self.outputMode = outputMode
        self.groupID = groupID
        self.triggerKeyword = triggerKeyword
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.usageCount = usageCount
        self.isEnabled = isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.content = try container.decode(String.self, forKey: .content)
        self.category = try container.decode(SnippetCategory.self, forKey: .category)
        self.codeLanguage = try container.decodeIfPresent(String.self, forKey: .codeLanguage)
        self.scriptLanguage = try container.decodeIfPresent(SnippetScriptLanguage.self, forKey: .scriptLanguage)
        self.outputMode = try container.decode(SnippetOutputMode.self, forKey: .outputMode)
        self.groupID = try container.decodeIfPresent(String.self, forKey: .groupID)
        self.triggerKeyword = try container.decodeIfPresent(String.self, forKey: .triggerKeyword)
        self.sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.usageCount = try container.decodeIfPresent(Int.self, forKey: .usageCount) ?? 0
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

/// Interactive form field parsed from `{input:...}`, `{multiline:...}`, `{dropdown:...}`, `{checkbox:...}`.
public enum SnippetFormFieldKind: String, Codable, Hashable, Sendable {
    case singleLineInput
    case multiLineInput
    case dropdown
    case checkbox
}

public struct SnippetFormField: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let kind: SnippetFormFieldKind
    public let name: String
    public let defaultValue: String
    public let options: [String]
    public let rawPlaceholder: String

    public init(
        id: String = UUID().uuidString,
        kind: SnippetFormFieldKind,
        name: String,
        defaultValue: String = "",
        options: [String] = [],
        rawPlaceholder: String
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.defaultValue = defaultValue
        self.options = options
        self.rawPlaceholder = rawPlaceholder
    }
}

public struct SnippetScriptExecutionResult: Hashable, Sendable {
    public let output: String
    public let standardError: String
    public let exitCode: Int32

    public init(output: String, standardError: String = "", exitCode: Int32 = 0) {
        self.output = output
        self.standardError = standardError
        self.exitCode = exitCode
    }
}

/// Execution context for deterministic dynamic placeholder expansion.
public struct SnippetEvaluationContext: Sendable {
    public var now: Date
    public var timeZone: TimeZone
    public var locale: Locale
    public var clipboardText: String
    public var formValues: [String: String]
    public var uuidProvider: @Sendable () -> String
    public var randomProvider: @Sendable (_ range: ClosedRange<Int>?, _ length: Int?) -> String
    public var scriptTimeout: TimeInterval

    public init(
        now: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX"),
        clipboardText: String = "",
        formValues: [String: String] = [:],
        uuidProvider: @escaping @Sendable () -> String = { UUID().uuidString },
        randomProvider: @escaping @Sendable (_ range: ClosedRange<Int>?, _ length: Int?) -> String = SnippetEvaluationContext.defaultRandomProvider,
        scriptTimeout: TimeInterval = 10.0
    ) {
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
        self.clipboardText = clipboardText
        self.formValues = formValues
        self.uuidProvider = uuidProvider
        self.randomProvider = randomProvider
        self.scriptTimeout = scriptTimeout
    }

    public static let defaultRandomProvider: @Sendable (_ range: ClosedRange<Int>?, _ length: Int?) -> String = { range, length in
        if let range {
            return String(Int.random(in: range))
        }
        if let length, length > 0 {
            let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
            return String((0..<length).map { _ in alphabet.randomElement()! })
        }
        return String(format: "%06d", Int.random(in: 0...999_999))
    }
}

public struct SnippetEvaluationResult: Hashable, Sendable {
    public let renderedText: String
    public let cursorOffset: Int?
    public let cursorUTF16Offset: Int?
    public let interactiveFields: [SnippetFormField]
    public let outputMode: SnippetOutputMode
    public let scriptExitCode: Int32?
    public let scriptError: String?

    public init(
        renderedText: String,
        cursorOffset: Int? = nil,
        cursorUTF16Offset: Int? = nil,
        interactiveFields: [SnippetFormField] = [],
        outputMode: SnippetOutputMode = .paste,
        scriptExitCode: Int32? = nil,
        scriptError: String? = nil
    ) {
        self.renderedText = renderedText
        self.cursorOffset = cursorOffset
        self.cursorUTF16Offset = cursorUTF16Offset
        self.interactiveFields = interactiveFields
        self.outputMode = outputMode
        self.scriptExitCode = scriptExitCode
        self.scriptError = scriptError
    }
}

/// Portable `.orisnp` JSON import/export archive format.
public struct SnippetArchive: Codable, Hashable, Sendable {
    public let format: String
    public let version: Int
    public let exportedAt: Date
    public let groups: [SnippetGroup]
    public let snippets: [SnippetItem]

    public init(
        format: String = "io.oribar.orisnp",
        version: Int = 1,
        exportedAt: Date = Date(),
        groups: [SnippetGroup],
        snippets: [SnippetItem]
    ) {
        self.format = format
        self.version = version
        self.exportedAt = exportedAt
        self.groups = groups
        self.snippets = snippets
    }
}

public struct SnippetTriggerMatch: Hashable, Sendable {
    public let snippet: SnippetItem
    public let matchedKeyword: String
    public let replacementUTF16Length: Int

    public init(snippet: SnippetItem, matchedKeyword: String, replacementUTF16Length: Int) {
        self.snippet = snippet
        self.matchedKeyword = matchedKeyword
        self.replacementUTF16Length = replacementUTF16Length
    }
}
