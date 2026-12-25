import AppKit
import Darwin
import Foundation
import OribarCore

// MARK: - 1. JSON Formatter (Arbitrary-Precision Parser + Tree + Escape)

public enum JSONValueType: String, Codable, Hashable, Sendable {
    case object
    case array
    case string
    case number
    case bool
    case null
}

public struct JSONTreeNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let key: String
    public let valueType: JSONValueType
    public let displayValue: String
    public let children: [JSONTreeNode]

    public init(
        id: String = UUID().uuidString,
        key: String,
        valueType: JSONValueType,
        displayValue: String,
        children: [JSONTreeNode] = []
    ) {
        self.id = id
        self.key = key
        self.valueType = valueType
        self.displayValue = displayValue
        self.children = children
    }
}

public struct JSONValidationResult: Hashable, Sendable {
    public let isValid: Bool
    public let errorMessage: String?
    public let errorLine: Int?
    public let errorColumn: Int?

    public init(isValid: Bool, errorMessage: String? = nil, errorLine: Int? = nil, errorColumn: Int? = nil) {
        self.isValid = isValid
        self.errorMessage = errorMessage
        self.errorLine = errorLine
        self.errorColumn = errorColumn
    }
}

public enum JSONFormatterError: Error, LocalizedError, Equatable, Sendable {
    case syntaxError(message: String, line: Int, column: Int)
    case emptyInput

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "JSON input is empty"
        case .syntaxError(let message, let line, let column):
            return "JSON syntax error at line \(line), column \(column): \(message)"
        }
    }
}

public enum JSONFormatterTool {
    /// Indirect lossless JSON AST preserving exact raw number lexemes.
    private indirect enum JSONNode {
        case object([(keyRaw: String, keyDecoded: String, value: JSONNode)])
        case array([JSONNode])
        case string(raw: String, decoded: String)
        case number(raw: String)
        case bool(Bool)
        case null
    }

    public static func looksLikeJSON(_ input: String) -> Bool {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]"))
    }

    public static func validate(_ raw: String) -> JSONValidationResult {
        do {
            _ = try parseAST(raw)
            return JSONValidationResult(isValid: true)
        } catch let err as JSONFormatterError {
            switch err {
            case .emptyInput:
                return JSONValidationResult(isValid: false, errorMessage: err.localizedDescription, errorLine: 1, errorColumn: 1)
            case .syntaxError(let msg, let line, let col):
                return JSONValidationResult(isValid: false, errorMessage: msg, errorLine: line, errorColumn: col)
            }
        } catch {
            return JSONValidationResult(isValid: false, errorMessage: error.localizedDescription, errorLine: 1, errorColumn: 1)
        }
    }

    public static func prettyPrint(_ raw: String, indentSpaces: Int = 2, sortKeys: Bool = false) throws -> String {
        let ast = try parseAST(raw)
        let indentUnit = String(repeating: " ", count: max(1, indentSpaces))
        return render(ast, indentUnit: indentUnit, depth: 0, pretty: true, sortKeys: sortKeys)
    }

    public static func minify(_ raw: String) throws -> String {
        let ast = try parseAST(raw)
        return render(ast, indentUnit: "", depth: 0, pretty: false, sortKeys: false)
    }

    /// Escapes raw text as a JSON string literal content (without surrounding outer quotes unless requested).
    public static func escapeString(_ raw: String, includeOuterQuotes: Bool = false) -> String {
        var escaped = ""
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x22: escaped += "\\\""
            case 0x5C: escaped += "\\\\"
            case 0x08: escaped += "\\b"
            case 0x0C: escaped += "\\f"
            case 0x0A: escaped += "\\n"
            case 0x0D: escaped += "\\r"
            case 0x09: escaped += "\\t"
            case 0x00..<0x20:
                escaped += String(format: "\\u%04x", scalar.value)
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return includeOuterQuotes ? "\"\(escaped)\"" : escaped
    }

    /// Unescapes an escaped JSON string (with or without outer quotes).
    public static func unescapeString(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let wrapped: String
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2 {
            wrapped = trimmed
        } else {
            wrapped = "\"\(trimmed)\""
        }
        let ast = try parseAST(wrapped)
        if case .string(_, let decoded) = ast {
            return decoded
        }
        throw JSONFormatterError.syntaxError(message: "Expected JSON string", line: 1, column: 1)
    }

    public static func buildTree(_ raw: String) throws -> JSONTreeNode {
        let ast = try parseAST(raw)
        return toTreeNode(ast, key: "root", path: "$")
    }

    // MARK: - Lossless Recursive-Descent JSON Parser

    private static func parseAST(_ input: String) throws -> JSONNode {
        var parser = LosslessParser(input: input)
        return try parser.parseRoot()
    }

    private struct LosslessParser {
        let chars: [UnicodeScalar]
        var index = 0
        var line = 1
        var column = 1

        init(input: String) {
            self.chars = Array(input.unicodeScalars)
        }

        var isAtEnd: Bool { index >= chars.count }
        var peek: UnicodeScalar? { isAtEnd ? nil : chars[index] }

        mutating func advance() {
            guard !isAtEnd else { return }
            if chars[index] == "\n" {
                line += 1
                column = 1
            } else {
                column += 1
            }
            index += 1
        }

        mutating func skipWhitespace() {
            while let c = peek, (c == " " || c == "\t" || c == "\n" || c == "\r") {
                advance()
            }
        }

        func fail(_ message: String) -> JSONFormatterError {
            .syntaxError(message: message, line: line, column: column)
        }

        mutating func parseRoot() throws -> JSONNode {
            skipWhitespace()
            if isAtEnd {
                throw JSONFormatterError.emptyInput
            }
            let node = try parseValue()
            skipWhitespace()
            if !isAtEnd {
                throw fail("Unexpected trailing characters")
            }
            return node
        }

        mutating func parseValue() throws -> JSONNode {
            skipWhitespace()
            guard let ch = peek else {
                throw fail("Unexpected end of JSON")
            }
            switch ch {
            case "{": return try parseObject()
            case "[": return try parseArray()
            case "\"":
                let (raw, decoded) = try parseString()
                return .string(raw: raw, decoded: decoded)
            case "t": return try parseLiteral("true", node: .bool(true))
            case "f": return try parseLiteral("false", node: .bool(false))
            case "n": return try parseLiteral("null", node: .null)
            case "-", "0"..."9": return try parseNumber()
            default:
                throw fail("Unexpected character '\(ch)'")
            }
        }

        mutating func parseObject() throws -> JSONNode {
            advance() // '{'
            skipWhitespace()
            var entries: [(String, String, JSONNode)] = []
            if peek == "}" {
                advance()
                return .object(entries)
            }
            while true {
                skipWhitespace()
                guard peek == "\"" else {
                    throw fail("Expected string key in object")
                }
                let (keyRaw, keyDecoded) = try parseString()
                skipWhitespace()
                guard peek == ":" else {
                    throw fail("Expected ':' after object key")
                }
                advance()
                let val = try parseValue()
                entries.append((keyRaw, keyDecoded, val))
                skipWhitespace()
                if peek == "," {
                    advance()
                    continue
                } else if peek == "}" {
                    advance()
                    return .object(entries)
                } else {
                    throw fail("Expected ',' or '}' in object")
                }
            }
        }

        mutating func parseArray() throws -> JSONNode {
            advance() // '['
            skipWhitespace()
            var items: [JSONNode] = []
            if peek == "]" {
                advance()
                return .array(items)
            }
            while true {
                let val = try parseValue()
                items.append(val)
                skipWhitespace()
                if peek == "," {
                    advance()
                    continue
                } else if peek == "]" {
                    advance()
                    return .array(items)
                } else {
                    throw fail("Expected ',' or ']' in array")
                }
            }
        }

        mutating func parseString() throws -> (raw: String, decoded: String) {
            let startIdx = index
            advance() // opening '"'
            while let ch = peek {
                if ch == "\"" {
                    advance()
                    let raw = String(String.UnicodeScalarView(chars[startIdx..<index]))
                    // Use JSONDecoder/JSONSerialization on the validated slice to decode UTF-16 surrogates cleanly
                    if let data = raw.data(using: .utf8),
                       let decoded = try? JSONDecoder().decode(String.self, from: data) {
                        return (raw, decoded)
                    }
                    throw fail("Invalid UTF-8/Unicode escape in string")
                } else if ch == "\\" {
                    advance()
                    guard let esc = peek else {
                        throw fail("Unterminated escape sequence")
                    }
                    switch esc {
                    case "\"", "\\", "/", "b", "f", "n", "r", "t":
                        advance()
                    case "u":
                        advance()
                        for _ in 0..<4 {
                            guard let hex = peek, isHexScalar(hex) else {
                                throw fail("Invalid \\uXXXX escape")
                            }
                            advance()
                        }
                    default:
                        throw fail("Invalid escape '\\\(esc)'")
                    }
                } else if ch.value < 0x20 {
                    throw fail("Unescaped control character in string")
                } else {
                    advance()
                }
            }
            throw fail("Unterminated string literal")
        }

        mutating func parseNumber() throws -> JSONNode {
            let startIdx = index
            if peek == "-" { advance() }
            guard let firstDigit = peek else { throw fail("Invalid number") }
            if firstDigit == "0" {
                advance()
                if let next = peek, next >= "0" && next <= "9" {
                    throw fail("Leading zero not allowed in JSON number")
                }
            } else if firstDigit >= "1" && firstDigit <= "9" {
                advance()
                while let d = peek, d >= "0" && d <= "9" {
                    advance()
                }
            } else {
                throw fail("Invalid number")
            }

            if peek == "." {
                advance()
                guard let fracFirst = peek, fracFirst >= "0" && fracFirst <= "9" else {
                    throw fail("Expected digit after decimal point")
                }
                while let d = peek, d >= "0" && d <= "9" {
                    advance()
                }
            }

            if peek == "e" || peek == "E" {
                advance()
                if peek == "+" || peek == "-" {
                    advance()
                }
                guard let expFirst = peek, expFirst >= "0" && expFirst <= "9" else {
                    throw fail("Expected digit in exponent")
                }
                while let d = peek, d >= "0" && d <= "9" {
                    advance()
                }
            }

            let raw = String(String.UnicodeScalarView(chars[startIdx..<index]))
            return .number(raw: raw)
        }

        mutating func parseLiteral(_ expected: String, node: JSONNode) throws -> JSONNode {
            for target in expected.unicodeScalars {
                guard peek == target else {
                    throw fail("Expected '\(expected)'")
                }
                advance()
            }
            return node
        }

        private func isHexScalar(_ s: UnicodeScalar) -> Bool {
            (s >= "0" && s <= "9") || (s >= "a" && s <= "f") || (s >= "A" && s <= "F")
        }
    }

    private static func render(
        _ node: JSONNode,
        indentUnit: String,
        depth: Int,
        pretty: Bool,
        sortKeys: Bool
    ) -> String {
        switch node {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let raw): return raw
        case .string(let raw, _): return raw
        case .array(let items):
            if items.isEmpty { return "[]" }
            let renderedItems = items.map { render($0, indentUnit: indentUnit, depth: depth + 1, pretty: pretty, sortKeys: sortKeys) }
            if !pretty {
                return "[" + renderedItems.joined(separator: ",") + "]"
            }
            let childIndent = String(repeating: indentUnit, count: depth + 1)
            let closingIndent = String(repeating: indentUnit, count: depth)
            return "[\n" + renderedItems.map { "\(childIndent)\($0)" }.joined(separator: ",\n") + "\n\(closingIndent)]"

        case .object(let entries):
            if entries.isEmpty { return "{}" }
            let ordered = sortKeys ? entries.sorted { $0.keyDecoded < $1.keyDecoded } : entries
            let pairs = ordered.map { entry in
                let valStr = render(entry.value, indentUnit: indentUnit, depth: depth + 1, pretty: pretty, sortKeys: sortKeys)
                return pretty ? "\(entry.keyRaw): \(valStr)" : "\(entry.keyRaw):\(valStr)"
            }
            if !pretty {
                return "{" + pairs.joined(separator: ",") + "}"
            }
            let childIndent = String(repeating: indentUnit, count: depth + 1)
            let closingIndent = String(repeating: indentUnit, count: depth)
            return "{\n" + pairs.map { "\(childIndent)\($0)" }.joined(separator: ",\n") + "\n\(closingIndent)}"
        }
    }

    private static func toTreeNode(_ node: JSONNode, key: String, path: String) -> JSONTreeNode {
        switch node {
        case .null:
            return JSONTreeNode(id: path, key: key, valueType: .null, displayValue: "null")
        case .bool(let b):
            return JSONTreeNode(id: path, key: key, valueType: .bool, displayValue: b ? "true" : "false")
        case .number(let raw):
            return JSONTreeNode(id: path, key: key, valueType: .number, displayValue: raw)
        case .string(_, let decoded):
            return JSONTreeNode(id: path, key: key, valueType: .string, displayValue: decoded)
        case .array(let items):
            let children = items.enumerated().map { idx, item in
                toTreeNode(item, key: "[\(idx)]", path: "\(path)[\(idx)]")
            }
            return JSONTreeNode(id: path, key: key, valueType: .array, displayValue: "Array(\(items.count))", children: children)
        case .object(let entries):
            let children = entries.map { entry in
                toTreeNode(entry.value, key: entry.keyDecoded, path: "\(path).\(entry.keyDecoded)")
            }
            return JSONTreeNode(id: path, key: key, valueType: .object, displayValue: "Object(\(entries.count))", children: children)
        }
    }
}

// MARK: - 2. Unix Timestamp Converter

public enum TimestampInputKind: String, Codable, Hashable, Sendable {
    case current
    case seconds
    case milliseconds
    case microseconds
    case nanoseconds
    case dateString
}

public struct TimestampConversion: Hashable, Sendable {
    public let inputText: String
    public let detectedKind: TimestampInputKind
    public let date: Date
    public let unixSeconds: Int64
    public let unixMilliseconds: Int64
    public let iso8601UTC: String
    public let iso8601Local: String
    public let localFormatted: String
    public let utcFormatted: String
    public let rfc2822: String
    public let relativeTime: String

    public init(
        inputText: String,
        detectedKind: TimestampInputKind,
        date: Date,
        referenceDate: Date = Date(),
        timeZone: TimeZone = .current
    ) {
        self.inputText = inputText
        self.detectedKind = detectedKind
        self.date = date
        let secs = date.timeIntervalSince1970
        self.unixSeconds = Int64(secs.rounded(.towardZero))
        self.unixMilliseconds = Int64((secs * 1000.0).rounded())

        let isoUTC = ISO8601DateFormatter()
        isoUTC.timeZone = TimeZone(secondsFromGMT: 0)
        isoUTC.formatOptions = [.withInternetDateTime]
        self.iso8601UTC = isoUTC.string(from: date)

        let isoLocal = ISO8601DateFormatter()
        isoLocal.timeZone = timeZone
        isoLocal.formatOptions = [.withInternetDateTime]
        self.iso8601Local = isoLocal.string(from: date)

        let localFmt = DateFormatter()
        localFmt.calendar = Calendar(identifier: .gregorian)
        localFmt.locale = Locale(identifier: "en_US_POSIX")
        localFmt.timeZone = timeZone
        localFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        self.localFormatted = localFmt.string(from: date)

        let utcFmt = DateFormatter()
        utcFmt.calendar = Calendar(identifier: .gregorian)
        utcFmt.locale = Locale(identifier: "en_US_POSIX")
        utcFmt.timeZone = TimeZone(secondsFromGMT: 0)
        utcFmt.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        self.utcFormatted = utcFmt.string(from: date)

        let rfcFmt = DateFormatter()
        rfcFmt.calendar = Calendar(identifier: .gregorian)
        rfcFmt.locale = Locale(identifier: "en_US_POSIX")
        rfcFmt.timeZone = timeZone
        rfcFmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        self.rfc2822 = rfcFmt.string(from: date)

        let relFmt = RelativeDateTimeFormatter()
        relFmt.locale = Locale(identifier: "en_US")
        relFmt.unitsStyle = .full
        let delta = date.timeIntervalSince(referenceDate)
        if abs(delta) < 1.0 {
            self.relativeTime = "just now"
        } else {
            self.relativeTime = relFmt.localizedString(for: date, relativeTo: referenceDate)
        }
    }
}

public enum UnixTimestampTool {
    public static func current(referenceDate: Date = Date(), timeZone: TimeZone = .current) -> TimestampConversion {
        TimestampConversion(
            inputText: "now",
            detectedKind: .current,
            date: referenceDate,
            referenceDate: referenceDate,
            timeZone: timeZone
        )
    }

    /// Auto-detects whether raw launcher input is a 10-digit (seconds), 13-digit (ms) timestamp, or ISO/datetime string.
    public static func autoDetect(_ raw: String, referenceDate: Date = Date(), timeZone: TimeZone = .current) -> TimestampConversion? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strict 10-digit seconds or 13-digit milliseconds for automatic launcher trigger
        if trimmed.range(of: #"^\d{10}$"#, options: .regularExpression) != nil,
           let val = Double(trimmed) {
            return TimestampConversion(
                inputText: trimmed,
                detectedKind: .seconds,
                date: Date(timeIntervalSince1970: val),
                referenceDate: referenceDate,
                timeZone: timeZone
            )
        }
        if trimmed.range(of: #"^\d{13}$"#, options: .regularExpression) != nil,
           let val = Double(trimmed) {
            return TimestampConversion(
                inputText: trimmed,
                detectedKind: .milliseconds,
                date: Date(timeIntervalSince1970: val / 1000.0),
                referenceDate: referenceDate,
                timeZone: timeZone
            )
        }

        // Unambiguous date/ISO strings
        if trimmed.range(of: #"^\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$"#, options: .regularExpression) != nil,
           let date = parseDateString(trimmed, defaultTimeZone: timeZone) {
            return TimestampConversion(
                inputText: trimmed,
                detectedKind: .dateString,
                date: date,
                referenceDate: referenceDate,
                timeZone: timeZone
            )
        }

        return nil
    }

    /// Explicit conversion supporting any integer/decimal epoch (s / ms / us / ns) or datetime string.
    public static func convert(_ raw: String, referenceDate: Date = Date(), timeZone: TimeZone = .current) -> TimestampConversion? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "now" {
            return current(referenceDate: referenceDate, timeZone: timeZone)
        }

        if let integerVal = Int64(trimmed) {
            let absStr = String(abs(integerVal))
            let (kind, seconds): (TimestampInputKind, Double)
            switch absStr.count {
            case 0...11:
                kind = .seconds
                seconds = Double(integerVal)
            case 12...14:
                kind = .milliseconds
                seconds = Double(integerVal) / 1_000.0
            case 15...17:
                kind = .microseconds
                seconds = Double(integerVal) / 1_000_000.0
            default:
                kind = .nanoseconds
                seconds = Double(integerVal) / 1_000_000_000.0
            }
            return TimestampConversion(
                inputText: trimmed,
                detectedKind: kind,
                date: Date(timeIntervalSince1970: seconds),
                referenceDate: referenceDate,
                timeZone: timeZone
            )
        }

        if let fracSeconds = Double(trimmed) {
            return TimestampConversion(
                inputText: trimmed,
                detectedKind: .seconds,
                date: Date(timeIntervalSince1970: fracSeconds),
                referenceDate: referenceDate,
                timeZone: timeZone
            )
        }

        if let date = parseDateString(trimmed, defaultTimeZone: timeZone) {
            return TimestampConversion(
                inputText: trimmed,
                detectedKind: .dateString,
                date: date,
                referenceDate: referenceDate,
                timeZone: timeZone
            )
        }

        return nil
    }

    public static func parseDateString(_ input: String, defaultTimeZone: TimeZone = .current) -> Date? {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: input) { return d }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: input) { return d }

        let formats = [
            "yyyy-MM-dd HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "yyyy-MM-dd",
            "yyyy/MM/dd",
            "EEE, dd MMM yyyy HH:mm:ss Z"
        ]
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = defaultTimeZone

        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: input) { return d }
        }
        return nil
    }
}

// MARK: - 3. IP Lookup (Local `getifaddrs` + Public IP & Geolocation)

public enum IPAddressFamily: String, Codable, Hashable, Sendable {
    case ipv4
    case ipv6
}

public struct NetworkInterfaceAddress: Identifiable, Hashable, Sendable {
    public let id: String
    public let interfaceName: String
    public let family: IPAddressFamily
    public let address: String
    public let netmask: String?
    public let isLoopback: Bool
    public let isUp: Bool

    public init(
        interfaceName: String,
        family: IPAddressFamily,
        address: String,
        netmask: String?,
        isLoopback: Bool,
        isUp: Bool
    ) {
        self.id = "\(interfaceName):\(family.rawValue):\(address)"
        self.interfaceName = interfaceName
        self.family = family
        self.address = address
        self.netmask = netmask
        self.isLoopback = isLoopback
        self.isUp = isUp
    }
}

public struct IPGeolocationInfo: Codable, Hashable, Sendable {
    public let ip: String
    public let country: String?
    public let region: String?
    public let city: String?
    public let isp: String?
    public let organization: String?
    public let asn: String?
    public let isOfflineFallback: Bool
    public let statusNote: String?

    public init(
        ip: String,
        country: String? = nil,
        region: String? = nil,
        city: String? = nil,
        isp: String? = nil,
        organization: String? = nil,
        asn: String? = nil,
        isOfflineFallback: Bool = false,
        statusNote: String? = nil
    ) {
        self.ip = ip
        self.country = country
        self.region = region
        self.city = city
        self.isp = isp
        self.organization = organization
        self.asn = asn
        self.isOfflineFallback = isOfflineFallback
        self.statusNote = statusNote
    }

    public var locationSummary: String {
        let parts = [city, region, country].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? (statusNote ?? "Unknown location") : parts.joined(separator: ", ")
    }
}

public enum IPLookupTool {
    public static func isValidIPv4(_ str: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, str, &addr) == 1
    }

    public static func isValidIPv6(_ str: String) -> Bool {
        var addr = in6_addr()
        return inet_pton(AF_INET6, str, &addr) == 1
    }

    public static func isValidIPAddress(_ str: String) -> Bool {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidIPv4(trimmed) || isValidIPv6(trimmed)
    }

    public static func classifyIP(_ str: String) -> String {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "127.0.0.1" || trimmed == "::1" { return "Loopback" }
        if isValidIPv4(trimmed) {
            let parts = trimmed.split(separator: ".").compactMap { Int($0) }
            if parts.count == 4 {
                if parts[0] == 10 { return "Private LAN (RFC 1918)" }
                if parts[0] == 172 && (16...31).contains(parts[1]) { return "Private LAN (RFC 1918)" }
                if parts[0] == 192 && parts[1] == 168 { return "Private LAN (RFC 1918)" }
                if parts[0] == 169 && parts[1] == 254 { return "Link-Local" }
            }
            return "Public IPv4"
        }
        if isValidIPv6(trimmed) {
            let lower = trimmed.lowercased()
            if lower.hasPrefix("fe80:") { return "Link-Local IPv6" }
            if lower.hasPrefix("fc") || lower.hasPrefix("fd") { return "Unique Local IPv6" }
            return "Public IPv6"
        }
        return "Invalid IP"
    }

    /// Enumerates all local network interfaces using Darwin `getifaddrs`.
    public static func localInterfaces(includeLoopback: Bool = true) -> [NetworkInterfaceAddress] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(firstAddr) }

        var results: [NetworkInterfaceAddress] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr else { continue }
            let familyRaw = Int32(addr.pointee.sa_family)
            guard familyRaw == AF_INET || familyRaw == AF_INET6 else { continue }

            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if !includeLoopback && isLoopback { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let addrLen = socklen_t(addr.pointee.sa_len)
            let res = getnameinfo(addr, addrLen, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST)
            guard res == 0 else { continue }
            let ipString = String(cString: hostBuffer)

            var maskString: String?
            if let maskAddr = current.pointee.ifa_netmask {
                var maskBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let maskLen = socklen_t(maskAddr.pointee.sa_len)
                if maskLen > 0,
                   getnameinfo(maskAddr, maskLen, &maskBuffer, socklen_t(maskBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    maskString = String(cString: maskBuffer)
                }
            }

            results.append(NetworkInterfaceAddress(
                interfaceName: name,
                family: familyRaw == AF_INET ? .ipv4 : .ipv6,
                address: ipString,
                netmask: maskString,
                isLoopback: isLoopback,
                isUp: isUp
            ))
        }
        return results
    }

    public static func primaryLocalIPv4() -> String? {
        let interfaces = localInterfaces(includeLoopback: false).filter { $0.family == .ipv4 && $0.isUp }
        if let en0 = interfaces.first(where: { $0.interfaceName == "en0" }) {
            return en0.address
        }
        if let en = interfaces.first(where: { $0.interfaceName.hasPrefix("en") }) {
            return en.address
        }
        return interfaces.first?.address
    }

    /// Asks `ipwho.is` where a public address is, or this Mac's own public address when `targetIP` is empty.
    /// Incomplete, private and local addresses are answered here and never sent. When the lookup fails, `ip` is only
    /// what was asked for: never a guess, such as this Mac's address on the local network (BUG-O44).
    public static func lookupPublicIP(
        targetIP: String? = nil,
        transport: HTTPTransport = URLSessionHTTPTransport.shared
    ) async -> IPGeolocationInfo {
        let target = targetIP?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        func failure(_ note: String) -> IPGeolocationInfo {
            IPGeolocationInfo(ip: target, isOfflineFallback: true, statusNote: note)
        }

        let kind = classifyIP(target)
        guard target.isEmpty || kind.hasPrefix("Public") else { return failure(kind) }
        // https only: App Transport Security blocks plain http, and ip-api.com refuses https without a paid key.
        guard let url = URL(string: "https://ipwho.is/\(target)?fields=ip,success,message,country,region,city,connection") else {
            return failure("Invalid IP lookup URL")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4.0

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await transport.data(for: request)
        } catch {
            return failure("Offline (\(error.localizedDescription))")
        }

        struct Reply: Decodable {
            struct Connection: Decodable {
                let asn: Int?
                let org: String?
                let isp: String?
            }
            let ip: String?
            let success: Bool
            let message: String?
            let country: String?
            let region: String?
            let city: String?
            let connection: Connection?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        guard (200..<300).contains(http.statusCode), let reply, reply.success, let ip = reply.ip else {
            return failure(reply?.message ?? "Lookup HTTP \(http.statusCode)")
        }
        return IPGeolocationInfo(
            ip: ip,
            country: reply.country,
            region: reply.region,
            city: reply.city,
            isp: reply.connection?.isp,
            organization: reply.connection?.org,
            asn: reply.connection?.asn.map { "AS\($0)" }
        )
    }
}

// MARK: - 4. Kill Process (`ps` + `NSRunningApplication` + `SIGTERM`/`SIGKILL`)

public struct RunningProcessInfo: Identifiable, Hashable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let ppid: Int32
    public let name: String
    public let executablePath: String
    public let bundleIdentifier: String?
    public let appIconPath: String?
    public let cpuPercent: Double
    public let memoryMB: Double
    public let isGUIApp: Bool
    public let isFrontmost: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        name: String,
        executablePath: String,
        bundleIdentifier: String? = nil,
        appIconPath: String? = nil,
        cpuPercent: Double = 0,
        memoryMB: Double = 0,
        isGUIApp: Bool = false,
        isFrontmost: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.executablePath = executablePath
        self.bundleIdentifier = bundleIdentifier
        self.appIconPath = appIconPath
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
        self.isGUIApp = isGUIApp
        self.isFrontmost = isFrontmost
    }
}

public struct ProcessSignalResult: Hashable, Sendable {
    public let pid: Int32
    public let signal: Int32
    public let succeeded: Bool
    public let message: String
}

public enum ProcessManagerTool {
    /// Lists live macOS processes combining `NSRunningApplication` metadata with `ps` CPU/Memory stats.
    public static func listProcesses(filter: String = "") -> [RunningProcessInfo] {
        let runningApps = NSWorkspace.shared.runningApplications
        var appByPID: [Int32: NSRunningApplication] = [:]
        for app in runningApps {
            appByPID[app.processIdentifier] = app
        }

        let psOutput = runPSCommand()
        var processes = parsePSOutput(psOutput, appByPID: appByPID)

        // Ensure any NSRunningApplication missing from ps output is still represented
        let seenPIDs = Set(processes.map(\.pid))
        for app in runningApps where !seenPIDs.contains(app.processIdentifier) && app.processIdentifier > 0 {
            let exe = app.executableURL?.path ?? app.bundleURL?.path ?? ""
            let name = app.localizedName ?? (exe as NSString).lastPathComponent
            processes.append(RunningProcessInfo(
                pid: app.processIdentifier,
                ppid: 1,
                name: name,
                executablePath: exe,
                bundleIdentifier: app.bundleIdentifier,
                appIconPath: app.bundleURL?.path,
                cpuPercent: 0,
                memoryMB: 0,
                isGUIApp: true,
                isFrontmost: app.isActive
            ))
        }

        let trimmedFilter = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFilter.isEmpty {
            let pinyin = PinyinEngine.shared
            processes = processes.filter { proc in
                proc.name.localizedCaseInsensitiveContains(trimmedFilter) ||
                String(proc.pid).contains(trimmedFilter) ||
                (proc.bundleIdentifier?.localizedCaseInsensitiveContains(trimmedFilter) ?? false) ||
                proc.executablePath.localizedCaseInsensitiveContains(trimmedFilter) ||
                pinyin.match(query: trimmedFilter, in: proc.name) != nil
            }
        }

        return processes.sorted { lhs, rhs in
            if lhs.isFrontmost != rhs.isFrontmost { return lhs.isFrontmost }
            if lhs.isGUIApp != rhs.isGUIApp { return lhs.isGUIApp }
            if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
            return lhs.memoryMB > rhs.memoryMB
        }
    }

    /// Parses `ps -axo pid=,ppid=,%cpu=,rss=,comm=` output (exposed for deterministic unit tests).
    public static func parsePSOutput(_ output: String, appByPID: [Int32: NSRunningApplication] = [:]) -> [RunningProcessInfo] {
        var list: [RunningProcessInfo] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            // Split first 4 whitespace columns: pid, ppid, %cpu, rss; remainder is comm (may contain spaces)
            let scanner = Scanner(string: line)
            scanner.charactersToBeSkipped = .whitespaces
            guard let pid = scanner.scanInt32(),
                  let ppid = scanner.scanInt32(),
                  let cpu = scanner.scanDouble(),
                  let rssKB = scanner.scanDouble() else {
                continue
            }
            let remainingStart = scanner.currentIndex
            let comm = String(line[remainingStart...]).trimmingCharacters(in: .whitespaces)
            guard !comm.isEmpty else { continue }

            let app = appByPID[pid]
            let basename = (comm as NSString).lastPathComponent
            let displayName = app?.localizedName ?? (basename.isEmpty ? comm : basename)
            let memoryMB = (rssKB / 1024.0 * 10.0).rounded() / 10.0

            list.append(RunningProcessInfo(
                pid: pid,
                ppid: ppid,
                name: displayName,
                executablePath: comm,
                bundleIdentifier: app?.bundleIdentifier,
                appIconPath: app?.bundleURL?.path,
                cpuPercent: cpu,
                memoryMB: memoryMB,
                isGUIApp: app != nil && app?.activationPolicy == .regular,
                isFrontmost: app?.isActive ?? false
            ))
        }
        return list
    }

    public static func terminateProcess(pid: Int32, force: Bool = false) -> ProcessSignalResult {
        let sig = force ? SIGKILL : SIGTERM
        guard pid > 1 else {
            return ProcessSignalResult(pid: pid, signal: sig, succeeded: false, message: "Refusing to signal system PID \(pid)")
        }
        guard pid != getpid() else {
            return ProcessSignalResult(pid: pid, signal: sig, succeeded: false, message: "Refusing to signal current process (\(pid))")
        }
        let rc = Darwin.kill(pid, sig)
        if rc == 0 {
            return ProcessSignalResult(
                pid: pid,
                signal: sig,
                succeeded: true,
                message: force ? "Sent SIGKILL to PID \(pid)" : "Sent SIGTERM to PID \(pid)"
            )
        }
        let errText = String(cString: strerror(errno))
        return ProcessSignalResult(pid: pid, signal: sig, succeeded: false, message: "kill(\(pid)) failed: \(errText)")
    }

    private static func runPSCommand() -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,ppid=,%cpu=,rss=,comm="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}

// MARK: - 5. Additional Oribar Dev Utilities (UUID, Base, URL, Base64, Regex)

public struct BaseConversionResult: Hashable, Sendable {
    public let decimal: Int64
    public let binary: String
    public let octal: String
    public let hexadecimal: String
}

public struct RegexMatchResult: Hashable, Sendable {
    public let fullMatch: String
    public let range: NSRange
    public let captureGroups: [String]
}

public enum DevUtilitiesTool {
    public static func generateUUID(uppercase: Bool = true, hyphenated: Bool = true) -> String {
        var str = UUID().uuidString
        if !hyphenated {
            str = str.replacingOccurrences(of: "-", with: "")
        }
        return uppercase ? str.uppercased() : str.lowercased()
    }

    public static func convertBase(_ input: String) -> BaseConversionResult? {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return nil }
        let value: Int64?
        if t.hasPrefix("0x") {
            value = Int64(t.dropFirst(2), radix: 16)
        } else if t.hasPrefix("0b") {
            value = Int64(t.dropFirst(2), radix: 2)
        } else if t.hasPrefix("0o") {
            value = Int64(t.dropFirst(2), radix: 8)
        } else {
            value = Int64(t, radix: 10)
        }
        guard let v = value else { return nil }
        return BaseConversionResult(
            decimal: v,
            binary: "0b" + String(v, radix: 2),
            octal: "0o" + String(v, radix: 8),
            hexadecimal: "0x" + String(v, radix: 16).uppercased()
        )
    }

    public static func encodeURL(_ text: String) -> String {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    public static func decodeURL(_ text: String) -> String {
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? text
    }

    public static func encodeBase64(_ text: String, urlSafe: Bool = false) -> String {
        let b64 = Data(text.utf8).base64EncodedString()
        if !urlSafe { return b64 }
        return b64
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decodeBase64(_ base64: String) -> String? {
        var normalized = base64
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.count % 4
        if remainder > 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: normalized) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func testRegex(pattern: String, in text: String) throws -> [RegexMatchResult] {
        let regex = try NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.map { match in
            let full = ns.substring(with: match.range)
            var groups: [String] = []
            for idx in 1..<match.numberOfRanges {
                let r = match.range(at: idx)
                if r.location != NSNotFound {
                    groups.append(ns.substring(with: r))
                } else {
                    groups.append("")
                }
            }
            return RegexMatchResult(fullMatch: full, range: match.range, captureGroups: groups)
        }
    }
}

public enum ColorInputKind: String, Codable, Hashable, Sendable {
    case hex
    case rgb
    case hsl
}

public struct ColorConversionResult: Hashable, Sendable {
    public let hex: String
    public let hexWithAlpha: String
    public let rgb: String
    public let rgba: String
    public let hsl: String
    public let swiftUICode: String
    public let red: Int
    public let green: Int
    public let blue: Int
    public let alpha: Double
    public let inputKind: ColorInputKind
}

public enum ColorConverterTool {
    public static func parseAndConvert(_ rawInput: String) -> ColorConversionResult? {
        var trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("color ") {
            trimmed = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        }
        guard !trimmed.isEmpty else { return nil }

        if let parsed = parseHex(trimmed) {
            return buildResult(r: parsed.r, g: parsed.g, b: parsed.b, a: parsed.a, kind: .hex)
        }
        if let parsed = parseRGB(trimmed) {
            return buildResult(r: parsed.r, g: parsed.g, b: parsed.b, a: parsed.a, kind: .rgb)
        }
        if let parsed = parseHSL(trimmed) {
            return buildResult(r: parsed.r, g: parsed.g, b: parsed.b, a: parsed.a, kind: .hsl)
        }
        return nil
    }

    private static func parseHex(_ input: String) -> (r: Int, g: Int, b: Int, a: Double)? {
        guard input.hasPrefix("#") else { return nil }
        let body = String(input.dropFirst())
        guard body.allSatisfy({ $0.isHexDigit }) else { return nil }
        let r, g, b, aByte: Int
        switch body.count {
        case 3:
            let chars = Array(body)
            guard let r0 = Int(String(chars[0]), radix: 16),
                  let g0 = Int(String(chars[1]), radix: 16),
                  let b0 = Int(String(chars[2]), radix: 16) else { return nil }
            r = r0 * 17; g = g0 * 17; b = b0 * 17; aByte = 255
        case 6:
            guard let r0 = Int(body.prefix(2), radix: 16),
                  let g0 = Int(body.dropFirst(2).prefix(2), radix: 16),
                  let b0 = Int(body.dropFirst(4).prefix(2), radix: 16) else { return nil }
            r = r0; g = g0; b = b0; aByte = 255
        case 8:
            guard let r0 = Int(body.prefix(2), radix: 16),
                  let g0 = Int(body.dropFirst(2).prefix(2), radix: 16),
                  let b0 = Int(body.dropFirst(4).prefix(2), radix: 16),
                  let a0 = Int(body.dropFirst(6).prefix(2), radix: 16) else { return nil }
            r = r0; g = g0; b = b0; aByte = a0
        default:
            return nil
        }
        return (r, g, b, Double(aByte) / 255.0)
    }

    private static func parseRGB(_ input: String) -> (r: Int, g: Int, b: Int, a: Double)? {
        let pattern = #"^rgba?\(\s*([0-9]{1,3})\s*,\s*([0-9]{1,3})\s*,\s*([0-9]{1,3})(?:\s*,\s*([0-9]*\.?[0-9]+%?))?\s*\)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else {
            return nil
        }
        let ns = input as NSString
        guard let r = Int(ns.substring(with: match.range(at: 1))), (0...255).contains(r),
              let g = Int(ns.substring(with: match.range(at: 2))), (0...255).contains(g),
              let b = Int(ns.substring(with: match.range(at: 3))), (0...255).contains(b) else {
            return nil
        }
        var alpha = 1.0
        let alphaRange = match.range(at: 4)
        if alphaRange.location != NSNotFound {
            let rawAlpha = ns.substring(with: alphaRange)
            if rawAlpha.hasSuffix("%"), let pct = Double(rawAlpha.dropLast()), (0...100).contains(pct) {
                alpha = pct / 100.0
            } else if let v = Double(rawAlpha), (0...1).contains(v) {
                alpha = v
            } else {
                return nil
            }
        }
        return (r, g, b, alpha)
    }

    private static func parseHSL(_ input: String) -> (r: Int, g: Int, b: Int, a: Double)? {
        let pattern = #"^hsla?\(\s*([0-9]+(?:\.[0-9]+)?)\s*,\s*([0-9]+(?:\.[0-9]+)?)%\s*,\s*([0-9]+(?:\.[0-9]+)?)%(?:\s*,\s*([0-9]*\.?[0-9]+%?))?\s*\)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else {
            return nil
        }
        let ns = input as NSString
        guard let hDeg = Double(ns.substring(with: match.range(at: 1))),
              let sPct = Double(ns.substring(with: match.range(at: 2))), (0...100).contains(sPct),
              let lPct = Double(ns.substring(with: match.range(at: 3))), (0...100).contains(lPct) else {
            return nil
        }
        var alpha = 1.0
        let alphaRange = match.range(at: 4)
        if alphaRange.location != NSNotFound {
            let rawAlpha = ns.substring(with: alphaRange)
            if rawAlpha.hasSuffix("%"), let pct = Double(rawAlpha.dropLast()), (0...100).contains(pct) {
                alpha = pct / 100.0
            } else if let v = Double(rawAlpha), (0...1).contains(v) {
                alpha = v
            } else {
                return nil
            }
        }
        let h = ((hDeg.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360.0
        let s = sPct / 100.0
        let l = lPct / 100.0
        func hue2rgb(_ p: Double, _ q: Double, _ tRaw: Double) -> Double {
            var t = tRaw
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }
        let rD, gD, bD: Double
        if s == 0 {
            rD = l; gD = l; bD = l
        } else {
            let q = l < 0.5 ? l * (1 + s) : l + s - l * s
            let p = 2 * l - q
            rD = hue2rgb(p, q, h + 1.0 / 3.0)
            gD = hue2rgb(p, q, h)
            bD = hue2rgb(p, q, h - 1.0 / 3.0)
        }
        return (
            Int((rD * 255.0).rounded()),
            Int((gD * 255.0).rounded()),
            Int((bD * 255.0).rounded()),
            alpha
        )
    }

    private static func buildResult(r: Int, g: Int, b: Int, a: Double, kind: ColorInputKind) -> ColorConversionResult {
        let hex = String(format: "#%02X%02X%02X", r, g, b)
        let aByte = Int((max(0, min(1, a)) * 255.0).rounded())
        let hexAlpha = String(format: "#%02X%02X%02X%02X", r, g, b, aByte)
        let rgbStr = "rgb(\(r), \(g), \(b))"
        let alphaStr = (a >= 0.999) ? "1" : String(format: "%.2f", a)
        let rgbaStr = "rgba(\(r), \(g), \(b), \(alphaStr))"

        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxC = max(rf, max(gf, bf))
        let minC = min(rf, min(gf, bf))
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        let s: Double = delta == 0 ? 0 : delta / (1.0 - abs(2.0 * l - 1.0))
        let hRaw: Double
        if delta == 0 {
            hRaw = 0
        } else if maxC == rf {
            hRaw = 60.0 * (((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0))
        } else if maxC == gf {
            hRaw = 60.0 * ((bf - rf) / delta + 2.0)
        } else {
            hRaw = 60.0 * ((rf - gf) / delta + 4.0)
        }
        let hDeg = Int(((hRaw < 0 ? hRaw + 360.0 : hRaw)).rounded()) % 360
        let sPct = Int((s * 100.0).rounded())
        let lPct = Int((l * 100.0).rounded())
        let hslStr = "hsl(\(hDeg), \(sPct)%, \(lPct)%)"
        let swiftUI = String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", rf, gf, bf)

        return ColorConversionResult(
            hex: hex,
            hexWithAlpha: hexAlpha,
            rgb: rgbStr,
            rgba: rgbaStr,
            hsl: hslStr,
            swiftUICode: swiftUI,
            red: r,
            green: g,
            blue: b,
            alpha: a,
            inputKind: kind
        )
    }
}

// MARK: - Unified DevTools Search Facade

public final class DevToolsEngine: @unchecked Sendable {
    private let transport: HTTPTransport

    public init(transport: HTTPTransport = URLSessionHTTPTransport.shared) {
        self.transport = transport
    }

    public func searchItems(for query: SearchQuery) async -> [SearchItem] {
        let raw = query.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        guard !raw.isEmpty else { return [] }

        var items: [SearchItem] = []

        // 1. Auto-detected or keyword JSON Formatter
        if lower == "json" || lower.hasPrefix("json ") || JSONFormatterTool.looksLikeJSON(raw) {
            let payload = lower.hasPrefix("json ") ? String(raw.dropFirst(5)).trimmingCharacters(in: .whitespaces) : (lower == "json" ? "" : raw)
            if payload.isEmpty {
                items.append(SearchItem(
                    id: "ext.devtools.json",
                    title: "JSON Formatter",
                    subtitle: "Paste JSON or press Tab to format, validate & inspect tree",
                    category: .devTool,
                    iconName: "curlybraces",
                    keywords: ["json", "format", "minify"],
                    supportsSecondaryMode: true,
                    score: 940.0,
                    actions: [
                        ActionItem(id: "enterJSON", kind: .custom("enterExtension"), title: "Open JSON Editor", iconName: "curlybraces", isPrimary: true)
                    ],
                    preview: .json(raw: "", formatted: "Paste JSON to validate and format")
                ))
            } else {
                let validation = JSONFormatterTool.validate(payload)
                let formatted = (try? JSONFormatterTool.prettyPrint(payload)) ?? (validation.errorMessage ?? "Invalid JSON")
                let minified = (try? JSONFormatterTool.minify(payload)) ?? ""
                items.append(SearchItem(
                    id: "ext.devtools.json.live",
                    title: validation.isValid ? "JSON Formatted (Valid)" : "JSON Syntax Error (Line \(validation.errorLine ?? 1))",
                    subtitle: validation.isValid ? "\(payload.count) chars → \(formatted.components(separatedBy: .newlines).count) lines" : (validation.errorMessage ?? "Invalid JSON"),
                    category: .devTool,
                    iconName: "curlybraces",
                    keywords: ["json"],
                    supportsSecondaryMode: true,
                    score: 980.0,
                    actions: [
                        ActionItem(id: "copyFormatted", kind: .copyResult, title: "Copy Pretty JSON", iconName: "doc.on.doc", isPrimary: true),
                        ActionItem(id: "copyMinified", kind: .custom("copyMinified"), title: "Copy Minified", iconName: "arrow.down.right.and.arrow.up.left")
                    ],
                    preview: .json(raw: payload, formatted: formatted),
                    metadata: ["result": formatted, "minified": minified, "raw": payload]
                ))
            }
        }

        // 2. Unix Timestamp Converter (`ut`, `unix`, `ts`, `time`, or auto-detected 10/13-digit epoch / ISO date)
        if let ts = matchTimestampQuery(raw) {
            items.append(SearchItem(
                id: "ext.devtools.unixtime",
                title: ts.detectedKind == .dateString ? "\(ts.unixSeconds) (s) · \(ts.unixMilliseconds) (ms)" : ts.localFormatted,
                subtitle: "Unix Timestamp · \(ts.iso8601UTC) · \(ts.relativeTime)",
                category: .devTool,
                iconName: "clock.arrow.2.circlepath",
                keywords: ["ut", "time", "unix", "ts", "timestamp"],
                supportsSecondaryMode: true,
                score: 975.0,
                actions: [
                    ActionItem(id: "copyDate", kind: .copyResult, title: "Copy Result", iconName: "doc.on.doc", isPrimary: true),
                    ActionItem(id: "copyUTS", kind: .custom("copyUTS"), title: "Copy Unix Seconds", iconName: "number"),
                    ActionItem(id: "copyUTSMS", kind: .custom("copyUTSMS"), title: "Copy Unix Millis", iconName: "number.square")
                ],
                preview: .metadata(
                    title: "Unix Timestamp Converter",
                    subtitle: ts.relativeTime,
                    iconPath: nil,
                    rows: [
                        MetadataRow(label: "Local Time", value: ts.localFormatted),
                        MetadataRow(label: "ISO 8601 (UTC)", value: ts.iso8601UTC),
                        MetadataRow(label: "Unix (Seconds)", value: String(ts.unixSeconds)),
                        MetadataRow(label: "Unix (Millis)", value: String(ts.unixMilliseconds)),
                        MetadataRow(label: "RFC 2822", value: ts.rfc2822)
                    ]
                ),
                metadata: [
                    "result": ts.detectedKind == .dateString ? String(ts.unixSeconds) : ts.localFormatted,
                    "seconds": String(ts.unixSeconds),
                    "milliseconds": String(ts.unixMilliseconds),
                    "isoUTC": ts.iso8601UTC
                ]
            ))
        }

        // 3. IP Lookup (`ip` keyword or pasted IP address)
        if lower == "ip" || lower.hasPrefix("ip ") || IPLookupTool.isValidIPAddress(raw) {
            let target = lower.hasPrefix("ip ") ? String(raw.dropFirst(3)).trimmingCharacters(in: .whitespaces) : (lower == "ip" ? nil : raw)
            let localIP = IPLookupTool.primaryLocalIPv4() ?? "Unavailable"
            let interfaces = IPLookupTool.localInterfaces(includeLoopback: false)
            var rows = interfaces.prefix(4).map { iface in
                MetadataRow(label: "\(iface.interfaceName) (\(iface.family.rawValue.uppercased()))", value: iface.address)
            }
            if let target, IPLookupTool.isValidIPAddress(target) {
                rows.insert(MetadataRow(label: "Classification", value: IPLookupTool.classifyIP(target)), at: 0)
            }
            let summaryAll = interfaces.map { "\($0.interfaceName): \($0.address)" }.joined(separator: "\n")
            items.append(SearchItem(
                id: "ext.devtools.ip",
                title: target.map { "IP Lookup: \($0)" } ?? "Local IP: \(localIP)",
                subtitle: target.map { IPLookupTool.classifyIP($0) } ?? "\(interfaces.count) active interface(s) · Tab for public GeoIP",
                category: .devTool,
                iconName: "network",
                keywords: ["ip", "lan", "network"],
                supportsSecondaryMode: true,
                score: 965.0,
                actions: [
                    ActionItem(id: "copyIP", kind: .copyResult, title: "Copy IP", iconName: "doc.on.doc", isPrimary: true),
                    ActionItem(id: "copyAll", kind: .custom("copyAllIP"), title: "Copy All Interfaces", iconName: "list.bullet.rectangle")
                ],
                preview: .metadata(
                    title: target ?? "Local Network Interfaces",
                    subtitle: localIP,
                    iconPath: nil,
                    rows: rows.isEmpty ? [MetadataRow(label: "Status", value: "No active non-loopback interface")] : rows
                ),
                metadata: [
                    "result": target ?? localIP,
                    "localIP": localIP,
                    "allIPs": summaryAll,
                    "targetIP": target ?? ""
                ]
            ))
        }

        // 4. Kill Process (`kill` keyword)
        if lower == "kill" || lower.hasPrefix("kill ") {
            let sub = lower.hasPrefix("kill ") ? String(raw.dropFirst(5)).trimmingCharacters(in: .whitespaces) : ""
            let procs = ProcessManagerTool.listProcesses(filter: sub)
            let frontApps = procs.filter { $0.isGUIApp }
            let previewLines = frontApps.prefix(8).map { "\($0.name) (PID \($0.pid)) · CPU \(String(format: "%.1f", $0.cpuPercent))% · \(Int($0.memoryMB)) MB" }
            items.append(SearchItem(
                id: "ext.devtools.kill",
                title: sub.isEmpty ? "Quit Apps & Kill Process" : "Kill Process: \(sub)",
                subtitle: "\(frontApps.count) GUI apps · \(procs.count) total processes (Tab to search)",
                category: .devTool,
                iconName: "xmark.octagon.fill",
                keywords: ["kill", "process", "quit"],
                supportsSecondaryMode: true,
                score: 955.0,
                actions: [
                    ActionItem(id: "enterKill", kind: .custom("enterExtension"), title: "Browse Processes", iconName: "list.bullet", isPrimary: true),
                    ActionItem(id: "killFirst", kind: .killProcess, title: "Kill Top Match", iconName: "xmark.circle", requiresConfirmation: true)
                ],
                preview: .text(
                    title: "Running Applications & Processes",
                    body: previewLines.isEmpty ? "No matching GUI applications" : previewLines.joined(separator: "\n"),
                    language: nil
                ),
                metadata: [
                    "filter": sub,
                    "topPID": procs.first.map { String($0.pid) } ?? ""
                ]
            ))
        }

        // 5. Dev Utilities (`uuid`, `base64`, `url`, `base`, `regex`)
        if lower == "uuid" || lower == "guid" {
            let uuid = DevUtilitiesTool.generateUUID(uppercase: true)
            items.append(SearchItem(
                id: "ext.devtools.uuid",
                title: uuid,
                subtitle: "UUID v4 Generator · Press Enter to copy",
                category: .devTool,
                iconName: "key.fill",
                keywords: ["uuid", "guid"],
                score: 930.0,
                actions: [
                    ActionItem(id: "copyUUID", kind: .copyResult, title: "Copy UUID", iconName: "doc.on.doc", isPrimary: true),
                    ActionItem(id: "copyLowerUUID", kind: .custom("copyLowerUUID"), title: "Copy Lowercase", iconName: "textformat.abc")
                ],
                preview: .text(title: "Generated UUID v4", body: "Uppercase: \(uuid)\nLowercase: \(uuid.lowercased())\nCompact:   \(uuid.replacingOccurrences(of: "-", with: "").lowercased())", language: nil),
                metadata: ["result": uuid, "lowercase": uuid.lowercased()]
            ))
        } else if lower.hasPrefix("base64 ") {
            let payload = String(raw.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            let encoded = DevUtilitiesTool.encodeBase64(payload)
            let decoded = DevUtilitiesTool.decodeBase64(payload)
            let body = "Encoded:\n\(encoded)\n\nDecoded:\n\(decoded ?? "(Not valid Base64)")"
            items.append(SearchItem(
                id: "ext.devtools.base64",
                title: decoded ?? encoded,
                subtitle: "Base64 Encoder & Decoder",
                category: .devTool,
                iconName: "lock.shield",
                keywords: ["base64"],
                score: 925.0,
                actions: [ActionItem(id: "copyB64", kind: .copyResult, title: "Copy Result", iconName: "doc.on.doc", isPrimary: true)],
                preview: .text(title: "Base64 Result", body: body, language: nil),
                metadata: ["result": decoded ?? encoded]
            ))
        } else if lower.hasPrefix("url ") {
            let payload = String(raw.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            let encoded = DevUtilitiesTool.encodeURL(payload)
            let decoded = DevUtilitiesTool.decodeURL(payload)
            let primary = payload.contains("%") ? decoded : encoded
            items.append(SearchItem(
                id: "ext.devtools.url",
                title: primary,
                subtitle: "URL Encoder & Decoder",
                category: .devTool,
                iconName: "link",
                keywords: ["url", "encode", "decode"],
                score: 925.0,
                actions: [ActionItem(id: "copyURL", kind: .copyResult, title: "Copy Result", iconName: "doc.on.doc", isPrimary: true)],
                preview: .text(title: "URL Encode / Decode", body: "Encoded: \(encoded)\nDecoded: \(decoded)", language: nil),
                metadata: ["result": primary]
            ))
        } else if lower.hasPrefix("base "), let baseRes = DevUtilitiesTool.convertBase(String(raw.dropFirst(5))) {
            items.append(SearchItem(
                id: "ext.devtools.base",
                title: "\(baseRes.hexadecimal) · \(baseRes.binary)",
                subtitle: "Decimal: \(baseRes.decimal) · Octal: \(baseRes.octal)",
                category: .devTool,
                iconName: "number.circle",
                keywords: ["base", "hex", "bin", "oct"],
                score: 925.0,
                actions: [ActionItem(id: "copyHex", kind: .copyResult, title: "Copy Hex", iconName: "doc.on.doc", isPrimary: true)],
                preview: .metadata(
                    title: "Number Base Converter",
                    subtitle: String(baseRes.decimal),
                    iconPath: nil,
                    rows: [
                        MetadataRow(label: "Decimal", value: String(baseRes.decimal)),
                        MetadataRow(label: "Hexadecimal", value: baseRes.hexadecimal),
                        MetadataRow(label: "Binary", value: baseRes.binary),
                        MetadataRow(label: "Octal", value: baseRes.octal)
                    ]
                ),
                metadata: ["result": baseRes.hexadecimal]
            ))
        }

        // 6. Color Converter (`#RGB`, `#RRGGBB`, `rgb(...)`, `hsl(...)`)
        if let color = ColorConverterTool.parseAndConvert(raw) {
            let primaryValue = (color.inputKind == .hex) ? color.rgb : color.hex
            let primaryTitle = (color.inputKind == .hex)
                ? (color.alpha < 0.999 ? color.rgba : color.rgb)
                : color.hex
            var metaRows: [MetadataRow] = [
                MetadataRow(label: "HEX", value: color.hex),
                MetadataRow(label: "RGB", value: color.alpha < 0.999 ? color.rgba : color.rgb),
                MetadataRow(label: "HSL", value: color.hsl),
                MetadataRow(label: "SwiftUI", value: color.swiftUICode)
            ]
            if color.alpha < 0.999 {
                metaRows.insert(MetadataRow(label: "HEXA", value: color.hexWithAlpha), at: 1)
            }
            items.append(SearchItem(
                id: "ext.devtools.color",
                title: primaryTitle,
                subtitle: "\(color.hex) · \(color.rgb) · \(color.hsl)",
                category: .devTool,
                iconName: "paintpalette.fill",
                keywords: ["color", "hex", "rgb", "hsl"],
                score: 970.0,
                actions: {
                    var acts: [ActionItem] = [
                        ActionItem(
                            id: "copyColorPrimary",
                            kind: .copyResult,
                            title: color.inputKind == .hex ? "Copy RGB" : "Copy HEX",
                            iconName: "doc.on.doc",
                            isPrimary: true
                        )
                    ]
                    if color.inputKind == .hex {
                        acts.append(ActionItem(id: "copyColorHex", kind: .custom("copyColorHex"), title: "Copy HEX", iconName: "number"))
                    } else {
                        acts.append(ActionItem(id: "copyColorRGB", kind: .custom("copyColorRGB"), title: "Copy RGB", iconName: "eyedropper"))
                    }
                    acts.append(ActionItem(id: "copyColorHSL", kind: .custom("copyColorHSL"), title: "Copy HSL", iconName: "dial.medium"))
                    return acts
                }(),
                preview: .metadata(
                    title: color.hex,
                    subtitle: color.rgb,
                    iconPath: nil,
                    rows: metaRows
                ),
                metadata: [
                    "result": primaryValue,
                    "colorHex": color.hex,
                    "hex": color.hex,
                    "rgb": color.rgb,
                    "rgba": color.rgba,
                    "hsl": color.hsl
                ]
            ))
        }

        return items
    }

    public func enterExtension(itemID: String, subQuery: String) async -> [SearchItem] {
        if itemID.hasPrefix("ext.devtools.kill") {
            let procs = ProcessManagerTool.listProcesses(filter: subQuery)
            return procs.prefix(50).map { proc in
                SearchItem(
                    id: "ext.devtools.kill.proc.\(proc.pid)",
                    title: proc.name,
                    subtitle: "PID \(proc.pid) · CPU \(String(format: "%.1f", proc.cpuPercent))% · \(String(format: "%.1f", proc.memoryMB)) MB · \(proc.executablePath)",
                    category: .devTool,
                    iconName: proc.isGUIApp ? "app.badge" : "gearshape",
                    iconPath: proc.appIconPath,
                    filePath: proc.executablePath,
                    bundleIdentifier: proc.bundleIdentifier,
                    score: proc.isFrontmost ? 950 : 800,
                    actions: [
                        ActionItem(id: "killProc", kind: .killProcess, title: "Kill (SIGTERM)", iconName: "xmark.circle", isPrimary: true),
                        ActionItem(id: "forceKillProc", kind: .forceKillProcess, title: "Force Kill (SIGKILL)", iconName: "bolt.slash.circle", requiresConfirmation: true),
                        ActionItem(id: "copyPath", kind: .copyPath, title: "Copy Path", iconName: "doc.on.doc")
                    ],
                    preview: .metadata(
                        title: proc.name,
                        subtitle: proc.bundleIdentifier ?? proc.executablePath,
                        iconPath: proc.appIconPath,
                        rows: [
                            MetadataRow(label: "PID", value: String(proc.pid)),
                            MetadataRow(label: "Parent PID", value: String(proc.ppid)),
                            MetadataRow(label: "CPU", value: String(format: "%.1f%%", proc.cpuPercent)),
                            MetadataRow(label: "Memory", value: String(format: "%.1f MB", proc.memoryMB)),
                            MetadataRow(label: "Path", value: proc.executablePath)
                        ]
                    ),
                    metadata: ["pid": String(proc.pid), "path": proc.executablePath]
                )
            }
        }

        if itemID.hasPrefix("ext.devtools.ip") {
            let target = subQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let geo = await IPLookupTool.lookupPublicIP(targetIP: target, transport: transport)
            let ownTitle = geo.ip.isEmpty ? "Public IP Unavailable" : "Public IP: \(geo.ip)"
            return [
                SearchItem(
                    id: "ext.devtools.ip.public",
                    title: target.isEmpty ? ownTitle : "IP Lookup: \(target)",
                    subtitle: geo.locationSummary + (geo.isp.map { " · \($0)" } ?? ""),
                    category: .devTool,
                    iconName: "globe",
                    score: 990.0,
                    actions: geo.ip.isEmpty ? [] : [
                        ActionItem(id: "copyPublicIP", kind: .copyResult, title: "Copy IP", iconName: "doc.on.doc", isPrimary: true)
                    ],
                    preview: .metadata(
                        title: target.isEmpty ? "Public IP & Geolocation" : "IP Geolocation",
                        subtitle: geo.ip.isEmpty ? geo.locationSummary : geo.ip,
                        iconPath: nil,
                        rows: [
                            MetadataRow(label: "IP Address", value: geo.ip.isEmpty ? "—" : geo.ip),
                            MetadataRow(label: "Location", value: geo.locationSummary),
                            MetadataRow(label: "ISP", value: geo.isp ?? "—"),
                            MetadataRow(label: "ASN", value: geo.asn ?? "—")
                        ]
                    ),
                    metadata: ["result": geo.ip]
                )
            ]
        }

        return []
    }

    private func matchTimestampQuery(_ raw: String) -> TimestampConversion? {
        let lower = raw.lowercased()
        let prefixes = ["unix ", "ut ", "ts ", "time ", "timestamp "]
        if lower == "unix" || lower == "ut" || lower == "ts" || lower == "time" || lower == "timestamp" {
            return UnixTimestampTool.current()
        }
        for p in prefixes where lower.hasPrefix(p) {
            let arg = String(raw.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            return UnixTimestampTool.convert(arg)
        }
        return UnixTimestampTool.autoDetect(raw)
    }
}
