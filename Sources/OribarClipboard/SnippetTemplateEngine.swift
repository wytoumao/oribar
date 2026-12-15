import Foundation
import JavaScriptCore

/// Pluggable execution engine for Shell, AppleScript, JavaScript, Python3, Ruby, and Swift script snippets.
public protocol SnippetScriptEvaluating: Sendable {
    func evaluate(
        script: String,
        language: SnippetScriptLanguage,
        timeout: TimeInterval
    ) async throws -> SnippetScriptExecutionResult
}

/// Hook-based evaluator allowing custom closures (e.g. in-process JS or mocked shells) with fallback to `ProcessSnippetScriptEvaluator`.
public final class HookableSnippetScriptEvaluator: SnippetScriptEvaluating, @unchecked Sendable {
    public typealias LanguageHook = @Sendable (String, TimeInterval) async throws -> SnippetScriptExecutionResult

    private let lock = NSLock()
    private var hooks: [SnippetScriptLanguage: LanguageHook] = [:]
    private let fallback: SnippetScriptEvaluating

    public init(
        fallback: SnippetScriptEvaluating = ProcessSnippetScriptEvaluator(),
        initialHooks: [SnippetScriptLanguage: LanguageHook] = [:]
    ) {
        self.fallback = fallback
        self.hooks = initialHooks
    }

    public func registerHook(for language: SnippetScriptLanguage, hook: @escaping LanguageHook) {
        lock.lock()
        hooks[language] = hook
        lock.unlock()
    }

    public func removeHook(for language: SnippetScriptLanguage) {
        lock.lock()
        hooks.removeValue(forKey: language)
        lock.unlock()
    }

    private func hook(for language: SnippetScriptLanguage) -> LanguageHook? {
        lock.withLock { hooks[language] }
    }

    public func evaluate(
        script: String,
        language: SnippetScriptLanguage,
        timeout: TimeInterval
    ) async throws -> SnippetScriptExecutionResult {
        if let hook = hook(for: language) {
            return try await hook(script, timeout)
        }
        return try await fallback.evaluate(script: script, language: language, timeout: timeout)
    }
}

/// Executes snippet scripts via macOS system interpreters (`/bin/bash`, `osascript`, `python3`, `ruby`, `swift`)
/// or in-process `JavaScriptCore` when enabled.
public struct ProcessSnippetScriptEvaluator: SnippetScriptEvaluating {
    public let trimTrailingNewline: Bool
    public let useJavaScriptCoreForJS: Bool

    public init(trimTrailingNewline: Bool = true, useJavaScriptCoreForJS: Bool = true) {
        self.trimTrailingNewline = trimTrailingNewline
        self.useJavaScriptCoreForJS = useJavaScriptCoreForJS
    }

    public func evaluate(
        script: String,
        language: SnippetScriptLanguage,
        timeout: TimeInterval = 10.0
    ) async throws -> SnippetScriptExecutionResult {
        if language == .javascript && useJavaScriptCoreForJS {
            return evaluateJavaScriptInProcess(script)
        }

        switch language {
        case .bash:
            return try await runProcess(executable: "/bin/bash", arguments: ["-c", script], timeout: timeout)
        case .appleScript:
            return try await runProcess(executable: "/usr/bin/osascript", arguments: ["-e", script], timeout: timeout)
        case .javascript:
            return try await runProcess(executable: "/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", script], timeout: timeout)
        case .python3:
            return try await runProcess(executable: "/usr/bin/python3", arguments: ["-c", script], timeout: timeout)
        case .ruby:
            return try await runProcess(executable: "/usr/bin/ruby", arguments: ["-e", script], timeout: timeout)
        case .swift:
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("oribar_snippet_\(UUID().uuidString).swift")
            try Data(script.utf8).write(to: tempURL, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            return try await runProcess(executable: "/usr/bin/swift", arguments: [tempURL.path], timeout: timeout)
        }
    }

    private func evaluateJavaScriptInProcess(_ script: String) -> SnippetScriptExecutionResult {
        guard let context = JSContext() else {
            return SnippetScriptExecutionResult(output: "", standardError: "Failed to initialize JSContext", exitCode: 1)
        }
        var capturedError: String?
        context.exceptionHandler = { _, exception in
            capturedError = exception?.toString() ?? "Unknown JS exception"
        }
        let value = context.evaluateScript(script)
        if let capturedError {
            return SnippetScriptExecutionResult(output: "", standardError: capturedError, exitCode: 1)
        }
        guard let value, !value.isUndefined, !value.isNull else {
            return SnippetScriptExecutionResult(output: "", standardError: "", exitCode: 0)
        }
        return SnippetScriptExecutionResult(output: value.toString() ?? "", standardError: "", exitCode: 0)
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> SnippetScriptExecutionResult {
        let trim = trimTrailingNewline
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let completionLock = NSLock()
            var finished = false

            let finish: (Result<SnippetScriptExecutionResult, Error>) -> Void = { result in
                completionLock.lock()
                guard !finished else {
                    completionLock.unlock()
                    return
                }
                finished = true
                completionLock.unlock()
                continuation.resume(with: result)
            }

            let timeoutTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timeoutTimer.schedule(deadline: .now() + max(0.1, timeout))
            timeoutTimer.setEventHandler {
                if process.isRunning {
                    process.terminate()
                }
                finish(.failure(ClipboardError.scriptExecutionFailed("Script timed out after \(timeout)s")))
            }

            process.terminationHandler = { proc in
                timeoutTimer.cancel()
                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                var outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

                if trim {
                    while outStr.hasSuffix("\r") || outStr.hasSuffix("\n") {
                        outStr.removeLast()
                    }
                }
                finish(.success(SnippetScriptExecutionResult(
                    output: outStr,
                    standardError: errStr,
                    exitCode: proc.terminationStatus
                )))
            }

            do {
                try process.run()
                timeoutTimer.resume()
            } catch {
                timeoutTimer.cancel()
                finish(.failure(ClipboardError.scriptExecutionFailed(error.localizedDescription)))
            }
        }
    }
}

/// Tokenizing template engine supporting all Oribar dynamic placeholders (`{date}`, `{date:format}`,
/// `{time}`, `{datetime}`, `{clipboard}`, `{uuid}`, `{random}`, `{cursor}`), interactive form fields,
/// and script execution hooks.
public final class SnippetTemplateEngine: @unchecked Sendable {
    private enum Token: Equatable {
        case literal(String)
        case date(format: String?)
        case time(format: String?)
        case datetime(format: String?)
        case clipboard
        case uuid
        case random(range: ClosedRange<Int>?, length: Int?)
        case cursor
        case formField(SnippetFormField)
    }

    public let scriptEvaluator: SnippetScriptEvaluating

    public init(scriptEvaluator: SnippetScriptEvaluating = ProcessSnippetScriptEvaluator()) {
        self.scriptEvaluator = scriptEvaluator
    }

    /// Extracts interactive form fields (`{input:...}`, `{multiline:...}`, `{dropdown:...}`, `{checkbox:...}`).
    public func extractInteractiveFields(from template: String) -> [SnippetFormField] {
        tokenize(template).compactMap { token in
            if case .formField(let field) = token {
                return field
            }
            return nil
        }
    }

    /// Synchronously renders text/code/prompt snippet templates and computes exact `{cursor}` offsets.
    public func renderTemplate(
        _ template: String,
        context: SnippetEvaluationContext = SnippetEvaluationContext(),
        outputMode: SnippetOutputMode = .paste
    ) -> SnippetEvaluationResult {
        let tokens = tokenize(template)
        var rendered = ""
        var cursorCharOffset: Int?
        var cursorUTF16Offset: Int?
        var fields: [SnippetFormField] = []

        for token in tokens {
            switch token {
            case .literal(let s):
                rendered += s

            case .date(let customFormat):
                rendered += formatDate(context.now, format: customFormat ?? "yyyy-MM-dd", context: context)

            case .time(let customFormat):
                rendered += formatDate(context.now, format: customFormat ?? "HH:mm", context: context)

            case .datetime(let customFormat):
                rendered += formatDate(context.now, format: customFormat ?? "yyyy-MM-dd HH:mm:ss", context: context)

            case .clipboard:
                rendered += context.clipboardText

            case .uuid:
                rendered += context.uuidProvider()

            case .random(let range, let length):
                rendered += context.randomProvider(range, length)

            case .cursor:
                if cursorCharOffset == nil {
                    cursorCharOffset = rendered.count
                    cursorUTF16Offset = rendered.utf16.count
                }

            case .formField(let field):
                fields.append(field)
                if let provided = context.formValues[field.name] ?? context.formValues[field.rawPlaceholder] {
                    if field.kind == .checkbox {
                        rendered += resolveCheckboxValue(provided, field: field)
                    } else {
                        rendered += provided
                    }
                } else {
                    if field.kind == .checkbox {
                        rendered += resolveCheckboxValue(field.defaultValue, field: field)
                    } else {
                        rendered += field.defaultValue
                    }
                }
            }
        }

        return SnippetEvaluationResult(
            renderedText: rendered,
            cursorOffset: cursorCharOffset,
            cursorUTF16Offset: cursorUTF16Offset,
            interactiveFields: fields,
            outputMode: outputMode
        )
    }

    /// Evaluates a full `SnippetItem` (expanding placeholders and executing scripts when `category == .script`).
    public func evaluate(
        snippet: SnippetItem,
        context: SnippetEvaluationContext = SnippetEvaluationContext()
    ) async throws -> SnippetEvaluationResult {
        let preExpanded = renderTemplate(snippet.content, context: context, outputMode: snippet.outputMode)

        guard snippet.category == .script else {
            return preExpanded
        }

        let language = snippet.scriptLanguage ?? .bash
        let execResult = try await scriptEvaluator.evaluate(
            script: preExpanded.renderedText,
            language: language,
            timeout: context.scriptTimeout
        )

        if execResult.exitCode != 0 && execResult.output.isEmpty {
            return SnippetEvaluationResult(
                renderedText: "",
                cursorOffset: nil,
                cursorUTF16Offset: nil,
                interactiveFields: preExpanded.interactiveFields,
                outputMode: snippet.outputMode,
                scriptExitCode: execResult.exitCode,
                scriptError: execResult.standardError.isEmpty ? "Exit code \(execResult.exitCode)" : execResult.standardError
            )
        }

        return SnippetEvaluationResult(
            renderedText: execResult.output,
            cursorOffset: nil,
            cursorUTF16Offset: nil,
            interactiveFields: preExpanded.interactiveFields,
            outputMode: snippet.outputMode,
            scriptExitCode: execResult.exitCode,
            scriptError: execResult.standardError.isEmpty ? nil : execResult.standardError
        )
    }

    // MARK: - Tokenizer

    private func tokenize(_ template: String) -> [Token] {
        var tokens: [Token] = []
        var literalBuffer = ""
        var idx = template.startIndex

        while idx < template.endIndex {
            if template[idx] == "{",
               let closeIdx = findClosingBrace(in: template, from: template.index(after: idx)) {
                let inner = String(template[template.index(after: idx)..<closeIdx])
                if let parsed = parsePlaceholder(inner) {
                    if !literalBuffer.isEmpty {
                        tokens.append(.literal(literalBuffer))
                        literalBuffer.removeAll(keepingCapacity: true)
                    }
                    tokens.append(parsed)
                    idx = template.index(after: closeIdx)
                    continue
                }
            }
            literalBuffer.append(template[idx])
            idx = template.index(after: idx)
        }

        if !literalBuffer.isEmpty {
            tokens.append(.literal(literalBuffer))
        }
        return tokens
    }

    private func findClosingBrace(in text: String, from start: String.Index) -> String.Index? {
        var cursor = start
        while cursor < text.endIndex {
            let ch = text[cursor]
            if ch == "}" {
                return cursor
            }
            if ch == "{" || ch == "\n" || ch == "\r" {
                return nil
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    private func parsePlaceholder(_ inner: String) -> Token? {
        let raw = inner.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }

        let key: String
        let arg: String?
        if let colon = raw.firstIndex(of: ":") {
            key = String(raw[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let argPart = String(raw[raw.index(after: colon)...])
            arg = argPart.isEmpty ? nil : argPart
        } else {
            key = raw.lowercased()
            arg = nil
        }

        switch key {
        case "date":
            return .date(format: arg)
        case "time":
            return .time(format: arg)
        case "datetime":
            return .datetime(format: arg)
        case "clipboard":
            return arg == nil ? .clipboard : nil
        case "uuid":
            return arg == nil ? .uuid : nil
        case "cursor":
            return arg == nil ? .cursor : nil
        case "random":
            return parseRandomArg(arg)
        case "input":
            return .formField(parseInputField(kind: .singleLineInput, arg: arg ?? "Input", raw: raw))
        case "multiline":
            return .formField(parseInputField(kind: .multiLineInput, arg: arg ?? "Text", raw: raw))
        case "dropdown":
            return .formField(parseDropdownField(arg: arg ?? "", raw: raw))
        case "checkbox":
            return .formField(parseCheckboxField(arg: arg ?? "Option", raw: raw))
        default:
            return nil
        }
    }

    private func parseRandomArg(_ arg: String?) -> Token? {
        guard let arg else {
            return .random(range: nil, length: nil)
        }
        let trimmed = arg.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("..") {
            let bounds = trimmed.components(separatedBy: "..")
            if bounds.count == 2,
               let lo = Int(bounds[0].trimmingCharacters(in: .whitespaces)),
               let hi = Int(bounds[1].trimmingCharacters(in: .whitespaces)),
               lo <= hi {
                return .random(range: lo...hi, length: nil)
            }
            return nil
        }
        if let length = Int(trimmed), length > 0, length <= 128 {
            return .random(range: nil, length: length)
        }
        return nil
    }

    private func parseInputField(kind: SnippetFormFieldKind, arg: String, raw: String) -> SnippetFormField {
        if let eq = arg.firstIndex(of: "=") {
            let name = String(arg[..<eq]).trimmingCharacters(in: .whitespaces)
            let defVal = String(arg[arg.index(after: eq)...])
            return SnippetFormField(kind: kind, name: name, defaultValue: defVal, rawPlaceholder: raw)
        }
        if let colon = arg.firstIndex(of: ":") {
            let name = String(arg[..<colon]).trimmingCharacters(in: .whitespaces)
            let defVal = String(arg[arg.index(after: colon)...])
            return SnippetFormField(kind: kind, name: name, defaultValue: defVal, rawPlaceholder: raw)
        }
        return SnippetFormField(kind: kind, name: arg.trimmingCharacters(in: .whitespaces), defaultValue: "", rawPlaceholder: raw)
    }

    private func parseDropdownField(arg: String, raw: String) -> SnippetFormField {
        func splitOptions(_ rawOptions: String) -> [String] {
            let delimiter: Character = rawOptions.contains("|") ? "|" : ","
            return rawOptions.split(separator: delimiter, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        if let colon = arg.firstIndex(of: ":") {
            let name = String(arg[..<colon]).trimmingCharacters(in: .whitespaces)
            let optionsRaw = String(arg[arg.index(after: colon)...])
            let options = splitOptions(optionsRaw)
            return SnippetFormField(
                kind: .dropdown,
                name: name.isEmpty ? "Selection" : name,
                defaultValue: options.first ?? "",
                options: options,
                rawPlaceholder: raw
            )
        }
        let options = splitOptions(arg)
        return SnippetFormField(
            kind: .dropdown,
            name: "Selection",
            defaultValue: options.first ?? "",
            options: options,
            rawPlaceholder: raw
        )
    }

    private func parseCheckboxField(arg: String, raw: String) -> SnippetFormField {
        if let eq = arg.firstIndex(of: "=") {
            let name = String(arg[..<eq]).trimmingCharacters(in: .whitespaces)
            let checkedVal = String(arg[arg.index(after: eq)...])
            return SnippetFormField(kind: .checkbox, name: name, defaultValue: checkedVal, rawPlaceholder: raw)
        }
        let name = arg.trimmingCharacters(in: .whitespaces)
        return SnippetFormField(kind: .checkbox, name: name, defaultValue: name, rawPlaceholder: raw)
    }

    private func resolveCheckboxValue(_ value: String, field: SnippetFormField) -> String {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "false" || lower == "0" || lower == "no" || lower.isEmpty {
            return ""
        }
        if lower == "true" || lower == "1" || lower == "yes" {
            return field.defaultValue.isEmpty ? field.name : field.defaultValue
        }
        return value
    }

    private func formatDate(_ date: Date, format: String, context: SnippetEvaluationContext) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = context.locale
        df.timeZone = context.timeZone
        df.dateFormat = format
        return df.string(from: date)
    }
}
