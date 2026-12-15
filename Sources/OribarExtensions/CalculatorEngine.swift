import Foundation
import OribarCore

// MARK: - Errors

public enum CalculatorError: Error, LocalizedError, Equatable, Sendable {
    case emptyExpression
    case invalidExpression(String)
    case incompleteExpression
    case divideByZero
    case remainderByZero
    case domainError(String)
    case overflowOrNaN

    public var errorDescription: String? {
        switch self {
        case .emptyExpression:
            return "Empty expression"
        case .invalidExpression(let detail):
            return "Invalid expression: \(detail)"
        case .incompleteExpression:
            return "Expression incomplete"
        case .divideByZero:
            return "Error: Divide by zero"
        case .remainderByZero:
            return "Error: Remainder by zero"
        case .domainError(let detail):
            return "Math domain error: \(detail)"
        case .overflowOrNaN:
            return "Calculation exceeds numeric limits"
        }
    }
}

// MARK: - Chinese Uppercase Currency Formatter

public enum ChineseCurrencyFormatter {
    private static let digits = ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
    private static let innerUnits = ["", "拾", "佰", "仟"]
    private static let sectionUnits = ["", "万", "亿", "兆"]

    /// Formats a numeric amount into Chinese uppercase financial currency numerals (`人民币大写`),
    /// e.g. `123.45` -> `"壹佰贰拾叁元肆角伍分"`, `100` -> `"壹佰元整"`, `100.05` -> `"壹佰元零伍分"`.
    public static func format(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        let decimal = Decimal(value)
        return format(decimal: decimal)
    }

    public static func format(decimal: Decimal) -> String {
        let isNegative = decimal < 0
        var absDecimal = isNegative ? -decimal : decimal

        var rounded = Decimal()
        NSDecimalRound(&rounded, &absDecimal, 2, .plain)

        var centsDecimal = rounded * 100
        var centsRounded = Decimal()
        NSDecimalRound(&centsRounded, &centsDecimal, 0, .plain)

        let totalCentsString = NSDecimalNumber(decimal: centsRounded).stringValue
        guard let totalCents = UInt64(totalCentsString) else {
            return ""
        }

        if totalCents == 0 {
            return "零元整"
        }

        let yuan = totalCents / 100
        let jiao = Int((totalCents / 10) % 10)
        let fen = Int(totalCents % 10)

        var output = isNegative ? "负" : ""

        if yuan > 0 {
            let yuanDigits = Array(String(yuan)).compactMap { Int(String($0)) }
            let count = yuanDigits.count
            var zeroPending = false
            var sectionHasNonZero = false

            for (index, digit) in yuanDigits.enumerated() {
                let pos = count - 1 - index // 0 = 个, 4 = 万, 8 = 亿, 12 = 兆
                let innerPos = pos % 4
                let sectionPos = pos / 4

                if digit == 0 {
                    zeroPending = true
                } else {
                    if zeroPending {
                        output += digits[0]
                        zeroPending = false
                    }
                    output += digits[digit] + innerUnits[innerPos]
                    sectionHasNonZero = true
                }

                if innerPos == 0 {
                    if sectionPos == 0 {
                        output += "元"
                    } else if sectionHasNonZero {
                        let unit = sectionPos < sectionUnits.count ? sectionUnits[sectionPos] : "兆"
                        output += unit
                    }
                    sectionHasNonZero = false
                }
            }
        }

        if jiao == 0 && fen == 0 {
            output += "整"
        } else if jiao > 0 && fen == 0 {
            output += "\(digits[jiao])角整"
        } else if jiao == 0 && fen > 0 {
            if yuan > 0 {
                output += "零\(digits[fen])分"
            } else {
                output += "\(digits[fen])分"
            }
        } else {
            output += "\(digits[jiao])角\(digits[fen])分"
        }

        return output
    }
}

// MARK: - Math Expression Recursive-Descent Parser

public struct MathParseResult: Hashable, Sendable {
    public let expression: String
    public let value: Double
    public let formattedValue: String
    public let groupedFormattedValue: String
    public let chineseUppercase: String
    public let usedHexOrBinary: Bool

    public init(
        expression: String,
        value: Double,
        formattedValue: String,
        groupedFormattedValue: String,
        chineseUppercase: String,
        usedHexOrBinary: Bool
    ) {
        self.expression = expression
        self.value = value
        self.formattedValue = formattedValue
        self.groupedFormattedValue = groupedFormattedValue
        self.chineseUppercase = chineseUppercase
        self.usedHexOrBinary = usedHexOrBinary
    }
}

public enum MathExpressionParser {
    private enum Token: Equatable {
        case number(Double, isRadixLiteral: Bool)
        case identifier(String)
        case plus
        case minus
        case multiply
        case divide
        case percent
        case power
        case lparen
        case rparen
        case comma
        case eof
    }

    /// Evaluates a mathematical expression using recursive descent.
    public static func evaluate(_ rawInput: String) throws -> MathParseResult {
        var trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("=") {
            trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else {
            throw CalculatorError.emptyExpression
        }

        // Normalize fullwidth/alternate operator glyphs
        let normalized = trimmed
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "＋", with: "+")
            .replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "＊", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "／", with: "/")
            .replacingOccurrences(of: "％", with: "%")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "π", with: "pi")

        let (tokens, usedRadix) = try tokenize(normalized)
        var parser = Parser(tokens: tokens)
        let value = try parser.parse()

        guard value.isFinite else {
            throw CalculatorError.overflowOrNaN
        }

        // Snap floating-point epsilon noise near zero or integers (e.g. sin(pi))
        let snapped = snapNearIntegerOrZero(value)
        let formatted = formatNumber(snapped, grouping: false)
        let grouped = formatNumber(snapped, grouping: true)
        let uppercase = ChineseCurrencyFormatter.format(snapped)

        return MathParseResult(
            expression: trimmed,
            value: snapped,
            formattedValue: formatted,
            groupedFormattedValue: grouped,
            chineseUppercase: uppercase,
            usedHexOrBinary: usedRadix
        )
    }

    public static func formatNumber(_ value: Double, grouping: Bool) -> String {
        let snapped = snapNearIntegerOrZero(value)
        if snapped == 0 { return "0" }

        let absVal = abs(snapped)
        if absVal >= 1e15 || (absVal > 0 && absVal < 1e-10) {
            let nf = NumberFormatter()
            nf.locale = Locale(identifier: "en_US_POSIX")
            nf.numberStyle = .scientific
            nf.maximumSignificantDigits = 10
            return nf.string(from: NSNumber(value: snapped)) ?? String(snapped)
        }

        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = grouping
        nf.minimumFractionDigits = 0
        nf.maximumFractionDigits = 10
        nf.roundingMode = .halfUp
        return nf.string(from: NSNumber(value: snapped)) ?? String(snapped)
    }

    private static func snapNearIntegerOrZero(_ value: Double) -> Double {
        if abs(value) < 1e-13 {
            return 0
        }
        let rounded = value.rounded()
        if abs(value - rounded) < 1e-12 && abs(rounded) < 1e13 {
            return rounded
        }
        return value
    }

    // MARK: - Lexer

    private static func tokenize(_ input: String) throws -> ([Token], Bool) {
        let chars = Array(input)
        var index = 0
        var tokens: [Token] = []
        var usedRadix = false

        func canEndPrimary(_ tok: Token?) -> Bool {
            guard let tok else { return false }
            switch tok {
            case .number, .rparen, .percent:
                return true
            case .identifier(let name):
                let lower = name.lowercased()
                return lower == "pi" || lower == "e"
            default:
                return false
            }
        }

        while index < chars.count {
            let ch = chars[index]
            if ch.isWhitespace {
                index += 1
                continue
            }

            // Radix literals: 0x..., 0b..., 0o...
            if ch == "0", index + 1 < chars.count {
                let next = chars[index + 1]
                if next == "x" || next == "X" {
                    index += 2
                    let start = index
                    while index < chars.count, (chars[index].isHexDigit || chars[index] == "_") {
                        index += 1
                    }
                    let hexDigits = String(chars[start..<index]).replacingOccurrences(of: "_", with: "")
                    guard !hexDigits.isEmpty, let intVal = UInt64(hexDigits, radix: 16) else {
                        throw CalculatorError.invalidExpression("Invalid hex literal")
                    }
                    usedRadix = true
                    tokens.append(.number(Double(intVal), isRadixLiteral: true))
                    continue
                } else if next == "b" || next == "B" {
                    index += 2
                    let start = index
                    while index < chars.count, (chars[index] == "0" || chars[index] == "1" || chars[index] == "_") {
                        index += 1
                    }
                    let binDigits = String(chars[start..<index]).replacingOccurrences(of: "_", with: "")
                    guard !binDigits.isEmpty, let intVal = UInt64(binDigits, radix: 2) else {
                        throw CalculatorError.invalidExpression("Invalid binary literal")
                    }
                    usedRadix = true
                    tokens.append(.number(Double(intVal), isRadixLiteral: true))
                    continue
                } else if next == "o" || next == "O" {
                    index += 2
                    let start = index
                    while index < chars.count, ((chars[index] >= "0" && chars[index] <= "7") || chars[index] == "_") {
                        index += 1
                    }
                    let octDigits = String(chars[start..<index]).replacingOccurrences(of: "_", with: "")
                    guard !octDigits.isEmpty, let intVal = UInt64(octDigits, radix: 8) else {
                        throw CalculatorError.invalidExpression("Invalid octal literal")
                    }
                    usedRadix = true
                    tokens.append(.number(Double(intVal), isRadixLiteral: true))
                    continue
                }
            }

            // Decimal number literal (supports comma thousands grouping like 1,000+2,000)
            if ch.isNumber || (ch == "." && index + 1 < chars.count && chars[index + 1].isNumber) {
                var numStr = ""
                var hasDot = false

                while index < chars.count {
                    let c = chars[index]
                    if c.isNumber {
                        numStr.append(c)
                        index += 1
                    } else if c == "." && !hasDot {
                        hasDot = true
                        numStr.append(c)
                        index += 1
                    } else if c == "," && !hasDot {
                        // Treat comma as thousands separator only if followed by exactly 3 digits
                        // and the character after those 3 digits is not a digit.
                        if index + 3 < chars.count,
                           chars[index + 1].isNumber,
                           chars[index + 2].isNumber,
                           chars[index + 3].isNumber,
                           (index + 4 == chars.count || !chars[index + 4].isNumber) {
                            index += 1
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }

                // Scientific notation (e.g. 1.5e-3 or 2E10)
                if index < chars.count, (chars[index] == "e" || chars[index] == "E") {
                    let afterE = index + 1
                    var expDigitIndex = afterE
                    if expDigitIndex < chars.count && (chars[expDigitIndex] == "+" || chars[expDigitIndex] == "-") {
                        expDigitIndex += 1
                    }
                    if expDigitIndex < chars.count && chars[expDigitIndex].isNumber {
                        numStr.append(chars[index])
                        index += 1
                        if chars[index] == "+" || chars[index] == "-" {
                            numStr.append(chars[index])
                            index += 1
                        }
                        while index < chars.count && chars[index].isNumber {
                            numStr.append(chars[index])
                            index += 1
                        }
                    }
                }

                guard let value = Double(numStr) else {
                    throw CalculatorError.invalidExpression("Invalid number '\(numStr)'")
                }
                tokens.append(.number(value, isRadixLiteral: false))
                continue
            }

            // Treat standalone 'x' or 'X' after a primary operand as multiplication (e.g., 2x3, 2 x 3)
            if (ch == "x" || ch == "X"),
               canEndPrimary(tokens.last),
               (index + 1 == chars.count || !chars[index + 1].isLetter) {
                tokens.append(.multiply)
                index += 1
                continue
            }

            // Identifiers (functions & constants)
            if ch.isLetter || ch == "_" {
                let start = index
                while index < chars.count, (chars[index].isLetter || chars[index].isNumber || chars[index] == "_") {
                    index += 1
                }
                let ident = String(chars[start..<index])
                tokens.append(.identifier(ident))
                continue
            }

            switch ch {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*": tokens.append(.multiply)
            case "/": tokens.append(.divide)
            case "%": tokens.append(.percent)
            case "^": tokens.append(.power)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            case ",": tokens.append(.comma)
            default:
                throw CalculatorError.invalidExpression("Unexpected character '\(ch)'")
            }
            index += 1
        }

        tokens.append(.eof)
        return (tokens, usedRadix)
    }

    // MARK: - Parser

    private struct Parser {
        let tokens: [Token]
        var cursor = 0

        var current: Token {
            cursor < tokens.count ? tokens[cursor] : .eof
        }

        var nextToken: Token {
            (cursor + 1) < tokens.count ? tokens[cursor + 1] : .eof
        }

        mutating func advance() {
            if cursor < tokens.count {
                cursor += 1
            }
        }

        mutating func parse() throws -> Double {
            let result = try parseExpression()
            if current != .eof {
                throw CalculatorError.invalidExpression("Unexpected token")
            }
            return result
        }

        mutating func parseExpression() throws -> Double {
            var left = try parseTerm()
            while true {
                switch current {
                case .plus:
                    advance()
                    left += try parseTerm()
                case .minus:
                    advance()
                    left -= try parseTerm()
                default:
                    return left
                }
            }
        }

        mutating func parseTerm() throws -> Double {
            var left = try parseSignedPower()
            while true {
                switch current {
                case .multiply:
                    advance()
                    left *= try parseSignedPower()
                case .divide:
                    advance()
                    let rhs = try parseSignedPower()
                    if rhs == 0 {
                        throw CalculatorError.divideByZero
                    }
                    left /= rhs
                case .percent where isBinaryModuloOperand(nextToken):
                    advance()
                    let rhs = try parseSignedPower()
                    if rhs == 0 {
                        throw CalculatorError.remainderByZero
                    }
                    left = left.truncatingRemainder(dividingBy: rhs)
                case .lparen, .identifier:
                    // Implicit multiplication: 2(3+4), 2pi, 2sqrt(9), (1+2)(3+4)
                    left *= try parseSignedPower()
                default:
                    return left
                }
            }
        }

        private func isBinaryModuloOperand(_ token: Token) -> Bool {
            switch token {
            case .number, .lparen, .identifier:
                return true
            default:
                return false
            }
        }

        /// Handles unary `+`/`-` at lower precedence than `^` so `-2^2 == -4` while `2^-2 == 0.25`.
        mutating func parseSignedPower() throws -> Double {
            switch current {
            case .plus:
                advance()
                return try parseSignedPower()
            case .minus:
                advance()
                return -(try parseSignedPower())
            default:
                return try parsePower()
            }
        }

        mutating func parsePower() throws -> Double {
            let base = try parsePostfix()
            if current == .power {
                advance()
                let exponent = try parseSignedPower()
                let result = pow(base, exponent)
                guard result.isFinite else {
                    throw CalculatorError.domainError("Invalid power operation")
                }
                return result
            }
            return base
        }

        mutating func parsePostfix() throws -> Double {
            var value = try parsePrimary()
            while current == .percent && !isBinaryModuloOperand(nextToken) {
                advance()
                value /= 100.0
            }
            return value
        }

        mutating func parsePrimary() throws -> Double {
            switch current {
            case .number(let val, _):
                advance()
                return val

            case .lparen:
                advance()
                if current == .rparen {
                    throw CalculatorError.invalidExpression("Empty parentheses")
                }
                let val = try parseExpression()
                guard current == .rparen else {
                    throw CalculatorError.incompleteExpression
                }
                advance()
                return val

            case .identifier(let rawName):
                let name = rawName.lowercased()
                advance()

                if current == .lparen {
                    advance()
                    var args: [Double] = []
                    if current != .rparen {
                        args.append(try parseExpression())
                        while current == .comma {
                            advance()
                            args.append(try parseExpression())
                        }
                    }
                    guard current == .rparen else {
                        throw CalculatorError.incompleteExpression
                    }
                    advance()
                    return try evaluateFunction(name, args: args)
                }

                switch name {
                case "pi": return Double.pi
                case "e": return M_E
                default:
                    throw CalculatorError.invalidExpression("Unknown symbol '\(rawName)'")
                }

            case .eof:
                throw CalculatorError.incompleteExpression

            default:
                throw CalculatorError.invalidExpression("Expected operand")
            }
        }

        private func evaluateFunction(_ name: String, args: [Double]) throws -> Double {
            func requireOneArg() throws -> Double {
                guard args.count == 1 else {
                    throw CalculatorError.invalidExpression("\(name) expects 1 argument")
                }
                return args[0]
            }

            switch name {
            case "sqrt":
                let x = try requireOneArg()
                guard x >= 0 else { throw CalculatorError.domainError("sqrt of negative number") }
                return sqrt(x)
            case "sin":
                return sin(try requireOneArg())
            case "cos":
                return cos(try requireOneArg())
            case "tan":
                return tan(try requireOneArg())
            case "asin":
                let x = try requireOneArg()
                guard x >= -1 && x <= 1 else { throw CalculatorError.domainError("asin domain [-1, 1]") }
                return asin(x)
            case "acos":
                let x = try requireOneArg()
                guard x >= -1 && x <= 1 else { throw CalculatorError.domainError("acos domain [-1, 1]") }
                return acos(x)
            case "atan":
                return atan(try requireOneArg())
            case "log", "log10":
                let x = try requireOneArg()
                guard x > 0 else { throw CalculatorError.domainError("log domain > 0") }
                return log10(x)
            case "ln":
                let x = try requireOneArg()
                guard x > 0 else { throw CalculatorError.domainError("ln domain > 0") }
                return log(x)
            case "log2":
                let x = try requireOneArg()
                guard x > 0 else { throw CalculatorError.domainError("log2 domain > 0") }
                return log2(x)
            case "abs":
                return abs(try requireOneArg())
            case "exp":
                return exp(try requireOneArg())
            case "floor":
                return floor(try requireOneArg())
            case "ceil":
                return ceil(try requireOneArg())
            case "round":
                return (try requireOneArg()).rounded()
            case "pow":
                guard args.count == 2 else { throw CalculatorError.invalidExpression("pow expects 2 arguments") }
                return pow(args[0], args[1])
            case "min":
                guard let m = args.min() else { throw CalculatorError.invalidExpression("min expects >= 1 argument") }
                return m
            case "max":
                guard let m = args.max() else { throw CalculatorError.invalidExpression("max expects >= 1 argument") }
                return m
            default:
                throw CalculatorError.invalidExpression("Unknown function '\(name)'")
            }
        }
    }
}

// MARK: - Unit Converter

public enum UnitCategory: String, Codable, Hashable, Sendable, CaseIterable {
    case length
    case mass
    case temperature
    case area
    case volume
    case speed
    case dataSize
    case time

    public var displayName: String {
        switch self {
        case .length: return "Length"
        case .mass: return "Mass"
        case .temperature: return "Temperature"
        case .area: return "Area"
        case .volume: return "Volume"
        case .speed: return "Speed"
        case .dataSize: return "Data Size"
        case .time: return "Time"
        }
    }
}

public struct UnitDefinition: Hashable, Sendable {
    public let id: String
    public let symbol: String
    public let displayName: String
    public let category: UnitCategory
    public let aliases: [String]
    /// Linear scale to category's canonical SI/base unit (`value * scale + offset`).
    public let toBaseScale: Double
    public let toBaseOffset: Double

    public init(
        id: String,
        symbol: String,
        displayName: String,
        category: UnitCategory,
        aliases: [String],
        toBaseScale: Double,
        toBaseOffset: Double = 0
    ) {
        self.id = id
        self.symbol = symbol
        self.displayName = displayName
        self.category = category
        self.aliases = aliases
        self.toBaseScale = toBaseScale
        self.toBaseOffset = toBaseOffset
    }

    public func toBase(_ value: Double) -> Double {
        value * toBaseScale + toBaseOffset
    }

    public func fromBase(_ baseValue: Double) -> Double {
        (baseValue - toBaseOffset) / toBaseScale
    }
}

public struct UnitConversionResult: Hashable, Sendable {
    public let inputAmount: Double
    public let fromUnit: UnitDefinition
    public let toUnit: UnitDefinition
    public let outputAmount: Double
    public let formattedOutput: String

    public init(inputAmount: Double, fromUnit: UnitDefinition, toUnit: UnitDefinition, outputAmount: Double) {
        self.inputAmount = inputAmount
        self.fromUnit = fromUnit
        self.toUnit = toUnit
        self.outputAmount = outputAmount
        self.formattedOutput = "\(MathExpressionParser.formatNumber(outputAmount, grouping: true)) \(toUnit.symbol)"
    }
}

public final class UnitConversionEngine: @unchecked Sendable {
    public static let shared = UnitConversionEngine()

    public let allUnits: [UnitDefinition]
    private let aliasLookup: [String: [UnitDefinition]]

    public init() {
        let units: [UnitDefinition] = [
            // Length (base: meter)
            UnitDefinition(id: "m", symbol: "m", displayName: "Meter", category: .length, aliases: ["m", "meter", "meters", "metre", "metres", "米"], toBaseScale: 1.0),
            UnitDefinition(id: "km", symbol: "km", displayName: "Kilometer", category: .length, aliases: ["km", "kilometer", "kilometers", "kilometre", "千米", "公里"], toBaseScale: 1000.0),
            UnitDefinition(id: "cm", symbol: "cm", displayName: "Centimeter", category: .length, aliases: ["cm", "centimeter", "centimeters", "厘米"], toBaseScale: 0.01),
            UnitDefinition(id: "mm", symbol: "mm", displayName: "Millimeter", category: .length, aliases: ["mm", "millimeter", "millimeters", "毫米"], toBaseScale: 0.001),
            UnitDefinition(id: "um", symbol: "μm", displayName: "Micrometer", category: .length, aliases: ["um", "μm", "micrometer", "微米"], toBaseScale: 1e-6),
            UnitDefinition(id: "nm", symbol: "nm", displayName: "Nanometer", category: .length, aliases: ["nm", "nanometer", "纳米"], toBaseScale: 1e-9),
            UnitDefinition(id: "mi", symbol: "mi", displayName: "Mile", category: .length, aliases: ["mi", "mile", "miles", "英里"], toBaseScale: 1609.344),
            UnitDefinition(id: "yd", symbol: "yd", displayName: "Yard", category: .length, aliases: ["yd", "yard", "yards", "码"], toBaseScale: 0.9144),
            UnitDefinition(id: "ft", symbol: "ft", displayName: "Foot", category: .length, aliases: ["ft", "foot", "feet", "英尺"], toBaseScale: 0.3048),
            UnitDefinition(id: "in", symbol: "in", displayName: "Inch", category: .length, aliases: ["in", "inch", "inches", "英寸"], toBaseScale: 0.0254),
            UnitDefinition(id: "nmi", symbol: "nmi", displayName: "Nautical Mile", category: .length, aliases: ["nmi", "海里"], toBaseScale: 1852.0),

            // Mass (base: kilogram)
            UnitDefinition(id: "kg", symbol: "kg", displayName: "Kilogram", category: .mass, aliases: ["kg", "kilogram", "kilograms", "千克", "公斤"], toBaseScale: 1.0),
            UnitDefinition(id: "g", symbol: "g", displayName: "Gram", category: .mass, aliases: ["g", "gram", "grams", "克"], toBaseScale: 0.001),
            UnitDefinition(id: "mg", symbol: "mg", displayName: "Milligram", category: .mass, aliases: ["mg", "milligram", "milligrams", "毫克"], toBaseScale: 1e-6),
            UnitDefinition(id: "ug", symbol: "μg", displayName: "Microgram", category: .mass, aliases: ["ug", "μg", "microgram", "微克"], toBaseScale: 1e-9),
            UnitDefinition(id: "t", symbol: "t", displayName: "Metric Ton", category: .mass, aliases: ["t", "ton", "tons", "tonne", "tonnes", "吨"], toBaseScale: 1000.0),
            UnitDefinition(id: "lb", symbol: "lb", displayName: "Pound", category: .mass, aliases: ["lb", "lbs", "pound", "pounds", "磅"], toBaseScale: 0.45359237),
            UnitDefinition(id: "oz", symbol: "oz", displayName: "Ounce", category: .mass, aliases: ["oz", "ounce", "ounces", "盎司"], toBaseScale: 0.028349523125),
            UnitDefinition(id: "jin", symbol: "斤", displayName: "Jin", category: .mass, aliases: ["jin", "斤"], toBaseScale: 0.5),
            UnitDefinition(id: "liang", symbol: "两", displayName: "Liang", category: .mass, aliases: ["liang", "两"], toBaseScale: 0.05),

            // Temperature (base: Kelvin -> C = K - 273.15, F = (K - 273.15)*9/5 + 32)
            // Using toBase(val) = val * scale + offset => C*1 + 273.15; F*(5/9) + (273.15 - 32*5/9)
            UnitDefinition(id: "c", symbol: "°C", displayName: "Celsius", category: .temperature, aliases: ["c", "°c", "℃", "celsius", "摄氏度", "度"], toBaseScale: 1.0, toBaseOffset: 273.15),
            UnitDefinition(id: "f", symbol: "°F", displayName: "Fahrenheit", category: .temperature, aliases: ["f", "°f", "℉", "fahrenheit", "华氏度"], toBaseScale: 5.0 / 9.0, toBaseOffset: 273.15 - (32.0 * 5.0 / 9.0)),
            UnitDefinition(id: "k", symbol: "K", displayName: "Kelvin", category: .temperature, aliases: ["k", "kelvin", "开尔文"], toBaseScale: 1.0, toBaseOffset: 0.0),

            // Area (base: m^2)
            UnitDefinition(id: "m2", symbol: "m²", displayName: "Square Meter", category: .area, aliases: ["m2", "m²", "sqm", "平方米", "平米"], toBaseScale: 1.0),
            UnitDefinition(id: "km2", symbol: "km²", displayName: "Square Kilometer", category: .area, aliases: ["km2", "km²", "sqkm", "平方公里", "平方千米"], toBaseScale: 1_000_000.0),
            UnitDefinition(id: "cm2", symbol: "cm²", displayName: "Square Centimeter", category: .area, aliases: ["cm2", "cm²", "平方厘米"], toBaseScale: 0.0001),
            UnitDefinition(id: "mm2", symbol: "mm²", displayName: "Square Millimeter", category: .area, aliases: ["mm2", "mm²", "平方毫米"], toBaseScale: 1e-6),
            UnitDefinition(id: "ha", symbol: "ha", displayName: "Hectare", category: .area, aliases: ["ha", "hectare", "hectares", "公顷"], toBaseScale: 10_000.0),
            UnitDefinition(id: "acre", symbol: "acre", displayName: "Acre", category: .area, aliases: ["acre", "acres", "英亩"], toBaseScale: 4046.8564224),
            UnitDefinition(id: "sqft", symbol: "ft²", displayName: "Square Foot", category: .area, aliases: ["sqft", "ft2", "ft²", "平方英尺"], toBaseScale: 0.09290304),
            UnitDefinition(id: "sqmi", symbol: "mi²", displayName: "Square Mile", category: .area, aliases: ["sqmi", "mi2", "mi²", "平方英里"], toBaseScale: 2_589_988.110336),
            UnitDefinition(id: "mu", symbol: "亩", displayName: "Mu", category: .area, aliases: ["mu", "亩"], toBaseScale: 2000.0 / 3.0),

            // Volume (base: liter)
            UnitDefinition(id: "l", symbol: "L", displayName: "Liter", category: .volume, aliases: ["l", "liter", "liters", "litre", "litres", "升"], toBaseScale: 1.0),
            UnitDefinition(id: "ml", symbol: "mL", displayName: "Milliliter", category: .volume, aliases: ["ml", "milliliter", "milliliters", "毫升"], toBaseScale: 0.001),
            UnitDefinition(id: "m3", symbol: "m³", displayName: "Cubic Meter", category: .volume, aliases: ["m3", "m³", "立方米"], toBaseScale: 1000.0),
            UnitDefinition(id: "cm3", symbol: "cm³", displayName: "Cubic Centimeter", category: .volume, aliases: ["cm3", "cm³", "cc", "立方厘米"], toBaseScale: 0.001),
            UnitDefinition(id: "gal", symbol: "gal", displayName: "US Gallon", category: .volume, aliases: ["gal", "gallon", "gallons", "加仑"], toBaseScale: 3.785411784),
            UnitDefinition(id: "qt", symbol: "qt", displayName: "US Quart", category: .volume, aliases: ["qt", "quart", "quarts", "夸脱"], toBaseScale: 0.946352946),
            UnitDefinition(id: "pt", symbol: "pt", displayName: "US Pint", category: .volume, aliases: ["pt", "pint", "pints", "品脱"], toBaseScale: 0.473176473),
            UnitDefinition(id: "cup", symbol: "cup", displayName: "US Cup", category: .volume, aliases: ["cup", "cups", "杯"], toBaseScale: 0.2365882365),
            UnitDefinition(id: "floz", symbol: "fl oz", displayName: "Fluid Ounce", category: .volume, aliases: ["floz", "fl oz", "液盎司"], toBaseScale: 0.0295735295625),

            // Speed (base: m/s)
            UnitDefinition(id: "mps", symbol: "m/s", displayName: "Meters per Second", category: .speed, aliases: ["m/s", "mps", "米每秒"], toBaseScale: 1.0),
            UnitDefinition(id: "kph", symbol: "km/h", displayName: "Kilometers per Hour", category: .speed, aliases: ["km/h", "kph", "kmh", "公里每小时", "千米每小时"], toBaseScale: 1.0 / 3.6),
            UnitDefinition(id: "mph", symbol: "mph", displayName: "Miles per Hour", category: .speed, aliases: ["mph", "mi/h", "英里每小时"], toBaseScale: 0.44704),
            UnitDefinition(id: "kn", symbol: "kn", displayName: "Knot", category: .speed, aliases: ["kn", "kt", "knot", "knots", "节"], toBaseScale: 1852.0 / 3600.0),
            UnitDefinition(id: "mach", symbol: "Mach", displayName: "Mach", category: .speed, aliases: ["mach", "马赫"], toBaseScale: 340.29),

            // Data Size (base: byte, using binary 1024 for KB/MB/GB/TB and explicit IEC KiB/MiB, plus bit)
            UnitDefinition(id: "bit", symbol: "bit", displayName: "Bit", category: .dataSize, aliases: ["bit", "bits", "b", "比特"], toBaseScale: 0.125),
            UnitDefinition(id: "byte", symbol: "B", displayName: "Byte", category: .dataSize, aliases: ["byte", "bytes", "字节"], toBaseScale: 1.0),
            UnitDefinition(id: "kb", symbol: "KB", displayName: "Kilobyte", category: .dataSize, aliases: ["kb", "kib", "kilobyte", "千字节"], toBaseScale: 1024.0),
            UnitDefinition(id: "mb", symbol: "MB", displayName: "Megabyte", category: .dataSize, aliases: ["mb", "mib", "megabyte", "兆字节"], toBaseScale: 1024.0 * 1024.0),
            UnitDefinition(id: "gb", symbol: "GB", displayName: "Gigabyte", category: .dataSize, aliases: ["gb", "gib", "gigabyte", "吉字节"], toBaseScale: 1024.0 * 1024.0 * 1024.0),
            UnitDefinition(id: "tb", symbol: "TB", displayName: "Terabyte", category: .dataSize, aliases: ["tb", "tib", "terabyte", "太字节"], toBaseScale: 1024.0 * 1024.0 * 1024.0 * 1024.0),
            UnitDefinition(id: "pb", symbol: "PB", displayName: "Petabyte", category: .dataSize, aliases: ["pb", "pib", "petabyte", "拍字节"], toBaseScale: 1024.0 * 1024.0 * 1024.0 * 1024.0 * 1024.0),

            // Time (base: second)
            UnitDefinition(id: "ns", symbol: "ns", displayName: "Nanosecond", category: .time, aliases: ["ns", "nanosecond", "nanoseconds", "纳秒"], toBaseScale: 1e-9),
            UnitDefinition(id: "us", symbol: "μs", displayName: "Microsecond", category: .time, aliases: ["us", "μs", "microsecond", "microseconds", "微秒"], toBaseScale: 1e-6),
            UnitDefinition(id: "ms", symbol: "ms", displayName: "Millisecond", category: .time, aliases: ["ms", "millisecond", "milliseconds", "毫秒"], toBaseScale: 0.001),
            UnitDefinition(id: "s", symbol: "s", displayName: "Second", category: .time, aliases: ["s", "sec", "secs", "second", "seconds", "秒"], toBaseScale: 1.0),
            UnitDefinition(id: "min", symbol: "min", displayName: "Minute", category: .time, aliases: ["min", "mins", "minute", "minutes", "分", "分钟"], toBaseScale: 60.0),
            UnitDefinition(id: "h", symbol: "h", displayName: "Hour", category: .time, aliases: ["h", "hr", "hrs", "hour", "hours", "小时", "时"], toBaseScale: 3600.0),
            UnitDefinition(id: "d", symbol: "d", displayName: "Day", category: .time, aliases: ["d", "day", "days", "天", "日"], toBaseScale: 86_400.0),
            UnitDefinition(id: "wk", symbol: "wk", displayName: "Week", category: .time, aliases: ["wk", "week", "weeks", "周", "星期"], toBaseScale: 604_800.0),
            UnitDefinition(id: "mo", symbol: "mo", displayName: "Month (30d)", category: .time, aliases: ["mo", "month", "months", "月"], toBaseScale: 2_592_000.0),
            UnitDefinition(id: "yr", symbol: "yr", displayName: "Year (365d)", category: .time, aliases: ["yr", "year", "years", "年"], toBaseScale: 31_536_000.0)
        ]

        self.allUnits = units
        var map: [String: [UnitDefinition]] = [:]
        for unit in units {
            for alias in unit.aliases {
                map[alias.lowercased(), default: []].append(unit)
            }
        }
        self.aliasLookup = map
    }

    public func convert(_ value: Double, from: UnitDefinition, to: UnitDefinition) -> UnitConversionResult? {
        guard from.category == to.category else { return nil }
        let base = from.toBase(value)
        let out = to.fromBase(base)
        guard out.isFinite else { return nil }
        return UnitConversionResult(inputAmount: value, fromUnit: from, toUnit: to, outputAmount: out)
    }

    /// Parses queries like `"10 km to mi"`, `"10km>mi"`, `"100 c in f"`, `"25 kg"`, `"1024mb>gb"`.
    public func parseAndConvert(_ rawQuery: String) -> [UnitConversionResult] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Check explicit target delimiter: ">", "》", " to ", " in ", "->"
        let separators = ["->", "》", ">", " to ", " in ", " TO ", " IN ", " 到 ", " 转 "]
        var sourcePart = trimmed
        var targetPart: String?

        for sep in separators {
            if let range = trimmed.range(of: sep) {
                sourcePart = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                targetPart = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        guard let (amount, sourceUnitText) = extractAmountAndUnit(sourcePart),
              !sourceUnitText.isEmpty else {
            return []
        }

        // Handle case-sensitive distinction for `B` (byte) vs `b` (bit) when single letter
        let fromCandidates = resolveUnitCandidates(sourceUnitText)
        guard !fromCandidates.isEmpty else { return [] }

        if let targetPart, !targetPart.isEmpty {
            let toCandidates = resolveUnitCandidates(targetPart)
            var results: [UnitConversionResult] = []
            for fromU in fromCandidates {
                for toU in toCandidates where fromU.category == toU.category && fromU.id != toU.id {
                    if let res = convert(amount, from: fromU, to: toU) {
                        results.append(res)
                    }
                }
            }
            if !results.isEmpty { return results }
            // Partial prefix target matching (e.g. `10km>m`)
            let partialTargets = allUnits.filter { unit in
                fromCandidates.contains(where: { $0.category == unit.category && $0.id != unit.id }) &&
                (unit.id.lowercased().hasPrefix(targetPart.lowercased()) ||
                 unit.displayName.lowercased().hasPrefix(targetPart.lowercased()))
            }
            return partialTargets.compactMap { toU in
                guard let fromU = fromCandidates.first(where: { $0.category == toU.category }) else { return nil }
                return convert(amount, from: fromU, to: toU)
            }
        }

        // Single-unit auto conversions (e.g., `100km` -> `mi, m`; `100°C` -> `°F, K`)
        let primarySource = fromCandidates[0]
        let defaultTargets = defaultCounterparts(for: primarySource)
        return defaultTargets.compactMap { convert(amount, from: primarySource, to: $0) }
    }

    private func resolveUnitCandidates(_ raw: String) -> [UnitDefinition] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "B" {
            return allUnits.filter { $0.id == "byte" }
        }
        if trimmed == "b" {
            return allUnits.filter { $0.id == "bit" }
        }
        return aliasLookup[trimmed.lowercased()] ?? []
    }

    private func extractAmountAndUnit(_ text: String) -> (Double, String)? {
        let pattern = #"^\s*([+-]?\d[\d,]*(?:\.\d+)?)\s*([^\d\s].*?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let numRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        let numString = String(text[numRange]).replacingOccurrences(of: ",", with: "")
        guard let value = Double(numString) else { return nil }
        let unitString = String(text[unitRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (value, unitString)
    }

    private func defaultCounterparts(for source: UnitDefinition) -> [UnitDefinition] {
        let preferredOrder: [String]
        switch source.id {
        case "m": preferredOrder = ["cm", "km", "ft", "in"]
        case "km": preferredOrder = ["m", "mi", "cm"]
        case "cm": preferredOrder = ["m", "mm", "in"]
        case "mm": preferredOrder = ["cm", "m", "in"]
        case "mi": preferredOrder = ["km", "m", "ft"]
        case "ft": preferredOrder = ["m", "cm", "in"]
        case "in": preferredOrder = ["cm", "mm", "ft"]
        case "kg": preferredOrder = ["g", "lb", "jin"]
        case "g": preferredOrder = ["kg", "mg", "oz"]
        case "lb": preferredOrder = ["kg", "g", "oz"]
        case "c": preferredOrder = ["f", "k"]
        case "f": preferredOrder = ["c", "k"]
        case "k": preferredOrder = ["c", "f"]
        case "kb": preferredOrder = ["mb", "byte", "gb"]
        case "mb": preferredOrder = ["gb", "kb", "byte"]
        case "gb": preferredOrder = ["mb", "tb", "kb"]
        case "tb": preferredOrder = ["gb", "mb", "pb"]
        case "s": preferredOrder = ["ms", "min", "h"]
        case "min": preferredOrder = ["s", "h"]
        case "h": preferredOrder = ["min", "s", "d"]
        case "d": preferredOrder = ["h", "wk", "min"]
        default:
            preferredOrder = allUnits
                .filter { $0.category == source.category && $0.id != source.id }
                .prefix(3)
                .map(\.id)
        }
        return preferredOrder.compactMap { id in allUnits.first { $0.id == id } }
    }
}

// MARK: - Currency Converter (155+ ISO-4217 Currencies)

public struct CurrencyInfo: Codable, Hashable, Sendable {
    public let code: String
    public let symbol: String
    public let englishName: String
    public let chineseName: String
    public let countryEN: String
    public let countryCN: String
    public let colloquialTerms: [String]
    /// Units of this currency per 1 USD (e.g. USD = 1.0, CNY = 7.25).
    public var ratePerUSD: Double

    public init(
        code: String,
        symbol: String,
        englishName: String,
        chineseName: String,
        countryEN: String,
        countryCN: String,
        colloquialTerms: [String] = [],
        ratePerUSD: Double
    ) {
        self.code = code
        self.symbol = symbol
        self.englishName = englishName
        self.chineseName = chineseName
        self.countryEN = countryEN
        self.countryCN = countryCN
        self.colloquialTerms = colloquialTerms
        self.ratePerUSD = ratePerUSD
    }
}

public struct CurrencyConversionResult: Hashable, Sendable {
    public let amount: Double
    public let source: CurrencyInfo
    public let target: CurrencyInfo
    public let convertedAmount: Double
    public let formattedOutput: String
    public let rateText: String
    public let isLiveRate: Bool

    public init(
        amount: Double,
        source: CurrencyInfo,
        target: CurrencyInfo,
        convertedAmount: Double,
        isLiveRate: Bool
    ) {
        self.amount = amount
        self.source = source
        self.target = target
        self.convertedAmount = convertedAmount
        self.isLiveRate = isLiveRate

        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = true
        nf.minimumFractionDigits = 2
        nf.maximumFractionDigits = convertedAmount < 1 ? 4 : 2
        let formattedNum = nf.string(from: NSNumber(value: convertedAmount)) ?? String(format: "%.2f", convertedAmount)
        self.formattedOutput = "\(formattedNum) \(target.code)"

        let unitRate = target.ratePerUSD / source.ratePerUSD
        self.rateText = String(format: "1 %@ = %.4f %@", source.code, unitRate, target.code)
    }
}

public final class CurrencyConverter: @unchecked Sendable {
    public static let shared = CurrencyConverter()

    private static let cacheKey = "oribar.currency.rates.v1"

    private let lock = NSLock()
    private var currenciesByCode: [String: CurrencyInfo]
    private var lastLiveRefreshDate: Date?
    private let store: SQLiteStore?
    private let urlSession: URLSession

    public init(store: SQLiteStore? = nil, urlSession: URLSession = .shared) {
        self.store = store
        self.urlSession = urlSession
        var dict: [String: CurrencyInfo] = [:]
        for info in Self.defaultCurrencies {
            dict[info.code] = info
        }
        self.currenciesByCode = dict

        if let store,
           let cached: [String: Double] = try? store.codable([String: Double].self, forKey: Self.cacheKey) {
            applyRates(cached, isLive: false)
        }
    }

    public var allCurrencies: [CurrencyInfo] {
        lock.lock()
        let list = Array(currenciesByCode.values)
        lock.unlock()
        return list.sorted { $0.code < $1.code }
    }

    public func currency(forCode code: String) -> CurrencyInfo? {
        lock.lock()
        defer { lock.unlock() }
        return currenciesByCode[code.uppercased()]
    }

    public func convert(_ amount: Double, from sourceCode: String, to targetCode: String) -> CurrencyConversionResult? {
        lock.lock()
        let src = currenciesByCode[sourceCode.uppercased()]
        let dst = currenciesByCode[targetCode.uppercased()]
        let live = lastLiveRefreshDate != nil
        lock.unlock()
        guard let src, let dst, src.ratePerUSD > 0 else { return nil }
        let usd = amount / src.ratePerUSD
        let converted = usd * dst.ratePerUSD
        return CurrencyConversionResult(
            amount: amount,
            source: src,
            target: dst,
            convertedAmount: converted,
            isLiveRate: live
        )
    }

    public func applyRates(_ rates: [String: Double], isLive: Bool = true) {
        lock.lock()
        for (code, rate) in rates where rate > 0 {
            let upper = code.uppercased()
            if var info = currenciesByCode[upper] {
                info.ratePerUSD = rate
                currenciesByCode[upper] = info
            }
        }
        if isLive {
            lastLiveRefreshDate = Date()
        }
        let persistedRates = currenciesByCode.mapValues(\.ratePerUSD)
        lock.unlock()

        if isLive, let store {
            try? store.setCodable(persistedRates, forKey: Self.cacheKey)
        }
    }

    /// Optional live rate refresh using ExchangeRate-API open endpoint (with fallback on offline/error).
    @discardableResult
    public func refreshLiveRates(endpoint: URL = URL(string: "https://open.er-api.com/v6/latest/USD")!) async -> Bool {
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 6.0
        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return false
            }
            struct RateResponse: Decodable {
                let rates: [String: Double]
            }
            let decoded = try JSONDecoder().decode(RateResponse.self, from: data)
            applyRates(decoded.rates, isLive: true)
            return true
        } catch {
            return false
        }
    }

    /// Parses all 6 Oribar currency formats (`$100`, `￥100`, `CNY100`, `100CNY`, `中国100`, `China100`, `人民币100`,
    /// `100元`, `100块`, `100RMB`, plus `>` / `》` target conversion like `1usd>cny`, `cny100>riben`, `1meiyuan>中国`).
    public func parseAndConvert(_ rawQuery: String) -> [CurrencyConversionResult] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let targetDelimiters = ["》", ">", " to ", " TO ", "->"]
        var sourceExpr = trimmed
        var targetQuery: String?

        for delim in targetDelimiters {
            if let range = trimmed.range(of: delim) {
                sourceExpr = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                targetQuery = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        guard let (amount, sourceCurrency) = parseSourceAmountAndCurrency(sourceExpr) else {
            return []
        }

        if let targetQuery {
            if targetQuery.isEmpty {
                // `cny100>` shows popular target conversions
                let defaults = ["USD", "CNY", "EUR", "JPY", "GBP", "HKD"].filter { $0 != sourceCurrency.code }
                return defaults.compactMap { convert(amount, from: sourceCurrency.code, to: $0) }
            }
            let targets = matchCurrencies(query: targetQuery).filter { $0.code != sourceCurrency.code }
            return targets.prefix(6).compactMap { convert(amount, from: sourceCurrency.code, to: $0.code) }
        }

        // Oribar default pair: CNY <-> USD; other currencies -> CNY and USD
        if sourceCurrency.code == "CNY" {
            return ["USD"].compactMap { convert(amount, from: "CNY", to: $0) }
        } else if sourceCurrency.code == "USD" {
            return ["CNY"].compactMap { convert(amount, from: "USD", to: $0) }
        } else {
            return ["CNY", "USD"].compactMap { convert(amount, from: sourceCurrency.code, to: $0) }
        }
    }

    private func parseSourceAmountAndCurrency(_ expr: String) -> (Double, CurrencyInfo)? {
        // Pattern A: token before number (`$100`, `￥100`, `CNY100`, `meiyuan100`, `中国100`, `China 100`)
        // Pattern B: number before token (`100$`, `100CNY`, `1usd`, `100元`, `100块`, `100人民币`, `100RMB`)
        let prefixPattern = #"^\s*([^\d\s.,+-][^0-9]*?)\s*([+-]?\d[\d,]*(?:\.\d+)?)\s*$"#
        let suffixPattern = #"^\s*([+-]?\d[\d,]*(?:\.\d+)?)\s*([^\d\s.,+-].*?)\s*$"#

        if let (token, numStr) = firstMatchGroups(expr, pattern: prefixPattern),
           let amount = Double(numStr.replacingOccurrences(of: ",", with: "")),
           let currency = resolveCurrency(token: token) {
            return (amount, currency)
        }

        if let (numStr, token) = firstMatchGroups(expr, pattern: suffixPattern),
           let amount = Double(numStr.replacingOccurrences(of: ",", with: "")),
           let currency = resolveCurrency(token: token) {
            return (amount, currency)
        }

        return nil
    }

    private func firstMatchGroups(_ text: String, pattern: String) -> (String, String)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text) else {
            return nil
        }
        return (
            String(text[r1]).trimmingCharacters(in: .whitespacesAndNewlines),
            String(text[r2]).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func resolveCurrency(token rawToken: String) -> CurrencyInfo? {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }
        let lower = token.lowercased()
        let upper = token.uppercased()

        lock.lock()
        let all = Array(currenciesByCode.values)
        let exactCode = currenciesByCode[upper]
        lock.unlock()

        if let exactCode { return exactCode }

        // Ambiguous symbol priority: `$` -> USD, `￥`/`¥` -> CNY
        if token == "$" || lower == "us$" { return currency(forCode: "USD") }
        if token == "￥" || token == "¥" { return currency(forCode: "CNY") }
        if token == "€" { return currency(forCode: "EUR") }
        if token == "£" { return currency(forCode: "GBP") }
        if token == "₩" { return currency(forCode: "KRW") }
        if token == "₹" { return currency(forCode: "INR") }
        if token == "₽" { return currency(forCode: "RUB") }
        if token == "฿" { return currency(forCode: "THB") }
        if token == "₫" { return currency(forCode: "VND") }
        if token == "₺" { return currency(forCode: "TRY") }
        if token == "₱" { return currency(forCode: "PHP") }
        if token == "₪" { return currency(forCode: "ILS") }
        if token == "₴" { return currency(forCode: "UAH") }
        if token == "₦" { return currency(forCode: "NGN") }

        let pinyin = PinyinEngine.shared
        for info in all {
            if info.symbol.lowercased() == lower ||
               info.englishName.lowercased() == lower ||
               info.chineseName == token ||
               info.countryEN.lowercased() == lower ||
               info.countryCN == token ||
               info.colloquialTerms.contains(where: { $0.lowercased() == lower }) {
                return info
            }
            if Self.literalMandarinPinyin(info.chineseName) == lower ||
               Self.literalMandarinPinyin(info.countryCN) == lower ||
               pinyin.fullPinyin(of: info.chineseName) == lower ||
               pinyin.fullPinyin(of: info.countryCN) == lower {
                return info
            }
        }
        return nil
    }

    public func matchCurrencies(query rawQuery: String) -> [CurrencyInfo] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let lower = q.lowercased()
        let pinyin = PinyinEngine.shared

        var scored: [(CurrencyInfo, Double)] = []
        for info in allCurrencies {
            if info.code.lowercased() == lower {
                scored.append((info, 1000))
                continue
            }
            if info.chineseName == q || info.countryCN == q || info.countryEN.lowercased() == lower {
                scored.append((info, 950))
                continue
            }
            if info.colloquialTerms.contains(where: { $0.lowercased() == lower }) {
                scored.append((info, 920))
                continue
            }
            if info.code.lowercased().hasPrefix(lower) {
                scored.append((info, 850))
                continue
            }
            let targets = [info.countryCN, info.chineseName, info.countryEN, info.englishName]
            var best: Double = 0
            for t in targets {
                if let m = pinyin.match(query: q, in: t) {
                    best = max(best, m.score)
                }
                let exactPy = Self.literalMandarinPinyin(t)
                if !exactPy.isEmpty {
                    if exactPy == lower {
                        best = max(best, 900)
                    } else if exactPy.hasPrefix(lower) {
                        best = max(best, 800)
                    }
                }
            }
            if best > 0 {
                scored.append((info, best))
            }
        }

        return scored
            .sorted { $0.1 == $1.1 ? $0.0.code < $1.0.code : $0.1 > $1.1 }
            .map(\.0)
    }

    /// Converts Chinese text to tone-stripped lowercase Pinyin using `.literal` replacement for umlauts
    /// so syllables like `suǒ` / `guó` / `yuán` remain `suo` / `guo` / `yuan`.
    static func literalMandarinPinyin(_ text: String) -> String {
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        var s = (mutable as String)
        for umlaut in ["ü", "ǖ", "ǘ", "ǚ", "ǜ", "Ü", "Ǖ", "Ǘ", "Ǚ", "Ǜ"] {
            s = s.replacingOccurrences(of: umlaut, with: "v", options: .literal)
        }
        let stripped = NSMutableString(string: s)
        CFStringTransform(stripped, nil, kCFStringTransformStripDiacritics, false)
        return (stripped as String)
            .lowercased()
            .replacingOccurrences(of: " ", with: "", options: .literal)
    }

    // MARK: - 155+ World Currencies Table (ISO-4217 + Cached Offline Rates per USD)

    public static let defaultCurrencies: [CurrencyInfo] = [
        CurrencyInfo(code: "USD", symbol: "$", englishName: "US Dollar", chineseName: "美元", countryEN: "United States", countryCN: "美国", colloquialTerms: ["美金", "刀", "us$", "usa", "dollar", "dollars"], ratePerUSD: 1.0),
        CurrencyInfo(code: "CNY", symbol: "￥", englishName: "Chinese Yuan", chineseName: "人民币", countryEN: "China", countryCN: "中国", colloquialTerms: ["rmb", "元", "块", "cnh"], ratePerUSD: 7.25),
        CurrencyInfo(code: "EUR", symbol: "€", englishName: "Euro", chineseName: "欧元", countryEN: "Eurozone", countryCN: "欧盟", colloquialTerms: ["euro", "europe", "欧洲"], ratePerUSD: 0.92),
        CurrencyInfo(code: "JPY", symbol: "J¥", englishName: "Japanese Yen", chineseName: "日元", countryEN: "Japan", countryCN: "日本", colloquialTerms: ["yen", "日圆"], ratePerUSD: 152.0),
        CurrencyInfo(code: "GBP", symbol: "£", englishName: "British Pound", chineseName: "英镑", countryEN: "United Kingdom", countryCN: "英国", colloquialTerms: ["uk", "pound", "sterling"], ratePerUSD: 0.79),
        CurrencyInfo(code: "HKD", symbol: "HK$", englishName: "Hong Kong Dollar", chineseName: "港元", countryEN: "Hong Kong", countryCN: "中国香港", colloquialTerms: ["港币", "香港"], ratePerUSD: 7.78),
        CurrencyInfo(code: "TWD", symbol: "NT$", englishName: "New Taiwan Dollar", chineseName: "新台币", countryEN: "Taiwan", countryCN: "中国台湾", colloquialTerms: ["台币", "台湾"], ratePerUSD: 32.1),
        CurrencyInfo(code: "MOP", symbol: "MOP$", englishName: "Macanese Pataca", chineseName: "澳门元", countryEN: "Macau", countryCN: "中国澳门", colloquialTerms: ["澳门币", "澳门"], ratePerUSD: 8.01),
        CurrencyInfo(code: "KRW", symbol: "₩", englishName: "South Korean Won", chineseName: "韩元", countryEN: "South Korea", countryCN: "韩国", colloquialTerms: ["won", "韩币"], ratePerUSD: 1380.0),
        CurrencyInfo(code: "SGD", symbol: "S$", englishName: "Singapore Dollar", chineseName: "新加坡元", countryEN: "Singapore", countryCN: "新加坡", colloquialTerms: ["坡币"], ratePerUSD: 1.34),
        CurrencyInfo(code: "AUD", symbol: "A$", englishName: "Australian Dollar", chineseName: "澳元", countryEN: "Australia", countryCN: "澳大利亚", colloquialTerms: ["澳币", "澳洲"], ratePerUSD: 1.53),
        CurrencyInfo(code: "CAD", symbol: "C$", englishName: "Canadian Dollar", chineseName: "加元", countryEN: "Canada", countryCN: "加拿大", colloquialTerms: ["加币"], ratePerUSD: 1.39),
        CurrencyInfo(code: "CHF", symbol: "CHF", englishName: "Swiss Franc", chineseName: "瑞士法郎", countryEN: "Switzerland", countryCN: "瑞士", colloquialTerms: ["瑞郎"], ratePerUSD: 0.88),
        CurrencyInfo(code: "NZD", symbol: "NZ$", englishName: "New Zealand Dollar", chineseName: "新西兰元", countryEN: "New Zealand", countryCN: "新西兰", colloquialTerms: ["纽币"], ratePerUSD: 1.68),
        CurrencyInfo(code: "INR", symbol: "₹", englishName: "Indian Rupee", chineseName: "印度卢比", countryEN: "India", countryCN: "印度", colloquialTerms: ["卢比"], ratePerUSD: 84.4),
        CurrencyInfo(code: "RUB", symbol: "₽", englishName: "Russian Ruble", chineseName: "俄罗斯卢布", countryEN: "Russia", countryCN: "俄罗斯", colloquialTerms: ["卢布"], ratePerUSD: 98.5),
        CurrencyInfo(code: "THB", symbol: "฿", englishName: "Thai Baht", chineseName: "泰铢", countryEN: "Thailand", countryCN: "泰国", colloquialTerms: ["铢"], ratePerUSD: 34.5),
        CurrencyInfo(code: "MYR", symbol: "RM", englishName: "Malaysian Ringgit", chineseName: "马来西亚林吉特", countryEN: "Malaysia", countryCN: "马来西亚", colloquialTerms: ["林吉特", "马币"], ratePerUSD: 4.46),
        CurrencyInfo(code: "IDR", symbol: "Rp", englishName: "Indonesian Rupiah", chineseName: "印尼盾", countryEN: "Indonesia", countryCN: "印度尼西亚", colloquialTerms: ["印尼"], ratePerUSD: 15850.0),
        CurrencyInfo(code: "VND", symbol: "₫", englishName: "Vietnamese Dong", chineseName: "越南盾", countryEN: "Vietnam", countryCN: "越南", ratePerUSD: 25350.0),
        CurrencyInfo(code: "PHP", symbol: "₱", englishName: "Philippine Peso", chineseName: "菲律宾比索", countryEN: "Philippines", countryCN: "菲律宾", ratePerUSD: 58.6),
        CurrencyInfo(code: "AED", symbol: "AED", englishName: "UAE Dirham", chineseName: "阿联酋迪拉姆", countryEN: "UAE", countryCN: "阿联酋", colloquialTerms: ["迪拉姆"], ratePerUSD: 3.6725),
        CurrencyInfo(code: "SAR", symbol: "SAR", englishName: "Saudi Riyal", chineseName: "沙特里亚尔", countryEN: "Saudi Arabia", countryCN: "沙特阿拉伯", ratePerUSD: 3.75),
        CurrencyInfo(code: "TRY", symbol: "₺", englishName: "Turkish Lira", chineseName: "土耳其里拉", countryEN: "Turkey", countryCN: "土耳其", ratePerUSD: 34.4),
        CurrencyInfo(code: "BRL", symbol: "R$", englishName: "Brazilian Real", chineseName: "巴西雷亚尔", countryEN: "Brazil", countryCN: "巴西", ratePerUSD: 5.78),
        CurrencyInfo(code: "MXN", symbol: "MX$", englishName: "Mexican Peso", chineseName: "墨西哥比索", countryEN: "Mexico", countryCN: "墨西哥", ratePerUSD: 20.4),
        CurrencyInfo(code: "ZAR", symbol: "R", englishName: "South African Rand", chineseName: "南非兰特", countryEN: "South Africa", countryCN: "南非", ratePerUSD: 18.1),
        CurrencyInfo(code: "SEK", symbol: "kr", englishName: "Swedish Krona", chineseName: "瑞典克朗", countryEN: "Sweden", countryCN: "瑞典", ratePerUSD: 10.9),
        CurrencyInfo(code: "NOK", symbol: "NOK", englishName: "Norwegian Krone", chineseName: "挪威克朗", countryEN: "Norway", countryCN: "挪威", ratePerUSD: 11.0),
        CurrencyInfo(code: "DKK", symbol: "DKK", englishName: "Danish Krone", chineseName: "丹麦克朗", countryEN: "Denmark", countryCN: "丹麦", ratePerUSD: 6.89),
        CurrencyInfo(code: "PLN", symbol: "zł", englishName: "Polish Zloty", chineseName: "波兰兹罗提", countryEN: "Poland", countryCN: "波兰", ratePerUSD: 4.07),
        CurrencyInfo(code: "CZK", symbol: "Kč", englishName: "Czech Koruna", chineseName: "捷克克朗", countryEN: "Czechia", countryCN: "捷克", ratePerUSD: 23.9),
        CurrencyInfo(code: "HUF", symbol: "Ft", englishName: "Hungarian Forint", chineseName: "匈牙利福林", countryEN: "Hungary", countryCN: "匈牙利", ratePerUSD: 382.0),
        CurrencyInfo(code: "ILS", symbol: "₪", englishName: "Israeli New Shekel", chineseName: "以色列新谢克尔", countryEN: "Israel", countryCN: "以色列", ratePerUSD: 3.74),
        CurrencyInfo(code: "EGP", symbol: "E£", englishName: "Egyptian Pound", chineseName: "埃及镑", countryEN: "Egypt", countryCN: "埃及", ratePerUSD: 49.3),
        CurrencyInfo(code: "PKR", symbol: "₨", englishName: "Pakistani Rupee", chineseName: "巴基斯坦卢比", countryEN: "Pakistan", countryCN: "巴基斯坦", ratePerUSD: 277.8),
        CurrencyInfo(code: "BDT", symbol: "৳", englishName: "Bangladeshi Taka", chineseName: "孟加拉塔卡", countryEN: "Bangladesh", countryCN: "孟加拉国", ratePerUSD: 119.5),
        CurrencyInfo(code: "NGN", symbol: "₦", englishName: "Nigerian Naira", chineseName: "尼日利亚奈拉", countryEN: "Nigeria", countryCN: "尼日利亚", ratePerUSD: 1650.0),
        CurrencyInfo(code: "ARS", symbol: "ARS", englishName: "Argentine Peso", chineseName: "阿根廷比索", countryEN: "Argentina", countryCN: "阿根廷", ratePerUSD: 998.0),
        CurrencyInfo(code: "CLP", symbol: "CLP", englishName: "Chilean Peso", chineseName: "智利比索", countryEN: "Chile", countryCN: "智利", ratePerUSD: 975.0),
        CurrencyInfo(code: "COP", symbol: "COP", englishName: "Colombian Peso", chineseName: "哥伦比亚比索", countryEN: "Colombia", countryCN: "哥伦比亚", ratePerUSD: 4410.0),
        CurrencyInfo(code: "PEN", symbol: "S/", englishName: "Peruvian Sol", chineseName: "秘鲁索尔", countryEN: "Peru", countryCN: "秘鲁", ratePerUSD: 3.79),
        CurrencyInfo(code: "UAH", symbol: "₴", englishName: "Ukrainian Hryvnia", chineseName: "乌克兰格里夫纳", countryEN: "Ukraine", countryCN: "乌克兰", ratePerUSD: 41.3),
        CurrencyInfo(code: "RON", symbol: "lei", englishName: "Romanian Leu", chineseName: "罗马尼亚列伊", countryEN: "Romania", countryCN: "罗马尼亚", ratePerUSD: 4.61),
        CurrencyInfo(code: "BGN", symbol: "лв", englishName: "Bulgarian Lev", chineseName: "保加利亚列弗", countryEN: "Bulgaria", countryCN: "保加利亚", ratePerUSD: 1.81),
        CurrencyInfo(code: "ISK", symbol: "ISK", englishName: "Icelandic Krona", chineseName: "冰岛克朗", countryEN: "Iceland", countryCN: "冰岛", ratePerUSD: 138.0),
        CurrencyInfo(code: "KZT", symbol: "₸", englishName: "Kazakhstani Tenge", chineseName: "哈萨克斯坦坚戈", countryEN: "Kazakhstan", countryCN: "哈萨克斯坦", ratePerUSD: 492.0),
        CurrencyInfo(code: "QAR", symbol: "QAR", englishName: "Qatari Riyal", chineseName: "卡塔尔里亚尔", countryEN: "Qatar", countryCN: "卡塔尔", ratePerUSD: 3.64),
        CurrencyInfo(code: "KWD", symbol: "KWD", englishName: "Kuwaiti Dinar", chineseName: "科威特第纳尔", countryEN: "Kuwait", countryCN: "科威特", ratePerUSD: 0.307),
        CurrencyInfo(code: "BHD", symbol: "BHD", englishName: "Bahraini Dinar", chineseName: "巴林第纳尔", countryEN: "Bahrain", countryCN: "巴林", ratePerUSD: 0.376),
        CurrencyInfo(code: "OMR", symbol: "OMR", englishName: "Omani Rial", chineseName: "阿曼里亚尔", countryEN: "Oman", countryCN: "阿曼", ratePerUSD: 0.385),
        CurrencyInfo(code: "JOD", symbol: "JOD", englishName: "Jordanian Dinar", chineseName: "约旦第纳尔", countryEN: "Jordan", countryCN: "约旦", ratePerUSD: 0.709),
        CurrencyInfo(code: "LKR", symbol: "LKR", englishName: "Sri Lankan Rupee", chineseName: "斯里兰卡卢比", countryEN: "Sri Lanka", countryCN: "斯里兰卡", ratePerUSD: 292.0),
        CurrencyInfo(code: "NPR", symbol: "NPR", englishName: "Nepalese Rupee", chineseName: "尼泊尔卢比", countryEN: "Nepal", countryCN: "尼泊尔", ratePerUSD: 135.0),
        CurrencyInfo(code: "MMK", symbol: "MMK", englishName: "Myanmar Kyat", chineseName: "缅甸元", countryEN: "Myanmar", countryCN: "缅甸", ratePerUSD: 2100.0),
        CurrencyInfo(code: "KHR", symbol: "KHR", englishName: "Cambodian Riel", chineseName: "柬埔寨瑞尔", countryEN: "Cambodia", countryCN: "柬埔寨", ratePerUSD: 4060.0),
        CurrencyInfo(code: "LAK", symbol: "LAK", englishName: "Lao Kip", chineseName: "老挝基普", countryEN: "Laos", countryCN: "老挝", ratePerUSD: 21900.0),
        CurrencyInfo(code: "MNT", symbol: "₮", englishName: "Mongolian Tugrik", chineseName: "蒙古图格里克", countryEN: "Mongolia", countryCN: "蒙古", ratePerUSD: 3410.0),
        CurrencyInfo(code: "KPW", symbol: "KPW", englishName: "North Korean Won", chineseName: "朝鲜元", countryEN: "North Korea", countryCN: "朝鲜", ratePerUSD: 900.0),
        CurrencyInfo(code: "BND", symbol: "BND", englishName: "Brunei Dollar", chineseName: "文莱元", countryEN: "Brunei", countryCN: "文莱", ratePerUSD: 1.34),
        CurrencyInfo(code: "MAD", symbol: "MAD", englishName: "Moroccan Dirham", chineseName: "摩洛哥迪拉姆", countryEN: "Morocco", countryCN: "摩洛哥", ratePerUSD: 9.93),
        CurrencyInfo(code: "KES", symbol: "KES", englishName: "Kenyan Shilling", chineseName: "肯尼亚先令", countryEN: "Kenya", countryCN: "肯尼亚", ratePerUSD: 129.0),
        CurrencyInfo(code: "GHS", symbol: "GHS", englishName: "Ghanaian Cedi", chineseName: "加纳塞地", countryEN: "Ghana", countryCN: "加纳", ratePerUSD: 16.0),
        CurrencyInfo(code: "TZS", symbol: "TZS", englishName: "Tanzanian Shilling", chineseName: "坦桑尼亚先令", countryEN: "Tanzania", countryCN: "坦桑尼亚", ratePerUSD: 2660.0),
        CurrencyInfo(code: "ETB", symbol: "ETB", englishName: "Ethiopian Birr", chineseName: "埃塞俄比亚比尔", countryEN: "Ethiopia", countryCN: "埃塞俄比亚", ratePerUSD: 122.0),
        CurrencyInfo(code: "DZD", symbol: "DZD", englishName: "Algerian Dinar", chineseName: "阿尔及利亚第纳尔", countryEN: "Algeria", countryCN: "阿尔及利亚", ratePerUSD: 133.5),
        CurrencyInfo(code: "TND", symbol: "TND", englishName: "Tunisian Dinar", chineseName: "突尼斯第纳尔", countryEN: "Tunisia", countryCN: "突尼斯", ratePerUSD: 3.12),
        CurrencyInfo(code: "UGX", symbol: "UGX", englishName: "Ugandan Shilling", chineseName: "乌干达先令", countryEN: "Uganda", countryCN: "乌干达", ratePerUSD: 3670.0),
        CurrencyInfo(code: "XOF", symbol: "XOF", englishName: "West African CFA Franc", chineseName: "西非法郎", countryEN: "West Africa", countryCN: "西非", ratePerUSD: 605.0),
        CurrencyInfo(code: "XAF", symbol: "XAF", englishName: "Central African CFA Franc", chineseName: "中非法郎", countryEN: "Central Africa", countryCN: "中非", ratePerUSD: 605.0),
        CurrencyInfo(code: "AFN", symbol: "AFN", englishName: "Afghan Afghani", chineseName: "阿富汗尼", countryEN: "Afghanistan", countryCN: "阿富汗", ratePerUSD: 68.5),
        CurrencyInfo(code: "ALL", symbol: "ALL", englishName: "Albanian Lek", chineseName: "阿尔巴尼亚列克", countryEN: "Albania", countryCN: "阿尔巴尼亚", ratePerUSD: 91.5),
        CurrencyInfo(code: "AMD", symbol: "AMD", englishName: "Armenian Dram", chineseName: "亚美尼亚德拉姆", countryEN: "Armenia", countryCN: "亚美尼亚", ratePerUSD: 387.0),
        CurrencyInfo(code: "ANG", symbol: "ANG", englishName: "Netherlands Antillean Guilder", chineseName: "荷属安的列斯盾", countryEN: "Curacao", countryCN: "库拉索", ratePerUSD: 1.79),
        CurrencyInfo(code: "AOA", symbol: "AOA", englishName: "Angolan Kwanza", chineseName: "安哥拉宽扎", countryEN: "Angola", countryCN: "安哥拉", ratePerUSD: 912.0),
        CurrencyInfo(code: "AWG", symbol: "AWG", englishName: "Aruban Florin", chineseName: "阿鲁巴弗罗林", countryEN: "Aruba", countryCN: "阿鲁巴", ratePerUSD: 1.79),
        CurrencyInfo(code: "AZN", symbol: "AZN", englishName: "Azerbaijani Manat", chineseName: "阿塞拜疆马纳特", countryEN: "Azerbaijan", countryCN: "阿塞拜疆", ratePerUSD: 1.7),
        CurrencyInfo(code: "BAM", symbol: "BAM", englishName: "Bosnia-Herzegovina Convertible Mark", chineseName: "波黑可兑换马克", countryEN: "Bosnia", countryCN: "波黑", ratePerUSD: 1.81),
        CurrencyInfo(code: "BBD", symbol: "BBD", englishName: "Barbadian Dollar", chineseName: "巴巴多斯元", countryEN: "Barbados", countryCN: "巴巴多斯", ratePerUSD: 2.0),
        CurrencyInfo(code: "BIF", symbol: "BIF", englishName: "Burundian Franc", chineseName: "布隆迪法郎", countryEN: "Burundi", countryCN: "布隆迪", ratePerUSD: 2900.0),
        CurrencyInfo(code: "BMD", symbol: "BMD", englishName: "Bermudan Dollar", chineseName: "百慕大元", countryEN: "Bermuda", countryCN: "百慕大", ratePerUSD: 1.0),
        CurrencyInfo(code: "BOB", symbol: "BOB", englishName: "Bolivian Boliviano", chineseName: "玻利维亚诺", countryEN: "Bolivia", countryCN: "玻利维亚", ratePerUSD: 6.91),
        CurrencyInfo(code: "BSD", symbol: "BSD", englishName: "Bahamian Dollar", chineseName: "巴哈马元", countryEN: "Bahamas", countryCN: "巴哈马", ratePerUSD: 1.0),
        CurrencyInfo(code: "BTN", symbol: "BTN", englishName: "Bhutanese Ngultrum", chineseName: "不丹努尔特鲁姆", countryEN: "Bhutan", countryCN: "不丹", ratePerUSD: 84.4),
        CurrencyInfo(code: "BWP", symbol: "BWP", englishName: "Botswanan Pula", chineseName: "博茨瓦纳普拉", countryEN: "Botswana", countryCN: "博茨瓦纳", ratePerUSD: 13.5),
        CurrencyInfo(code: "BYN", symbol: "BYN", englishName: "Belarusian Ruble", chineseName: "白俄罗斯卢布", countryEN: "Belarus", countryCN: "白俄罗斯", ratePerUSD: 3.27),
        CurrencyInfo(code: "BZD", symbol: "BZD", englishName: "Belize Dollar", chineseName: "伯利兹元", countryEN: "Belize", countryCN: "伯利兹", ratePerUSD: 2.0),
        CurrencyInfo(code: "CDF", symbol: "CDF", englishName: "Congolese Franc", chineseName: "刚果法郎", countryEN: "DR Congo", countryCN: "刚果金", ratePerUSD: 2850.0),
        CurrencyInfo(code: "CRC", symbol: "CRC", englishName: "Costa Rican Colon", chineseName: "哥斯达黎加科朗", countryEN: "Costa Rica", countryCN: "哥斯达黎加", ratePerUSD: 512.0),
        CurrencyInfo(code: "CUP", symbol: "CUP", englishName: "Cuban Peso", chineseName: "古巴比索", countryEN: "Cuba", countryCN: "古巴", ratePerUSD: 24.0),
        CurrencyInfo(code: "CVE", symbol: "CVE", englishName: "Cape Verdean Escudo", chineseName: "佛得角埃斯库多", countryEN: "Cape Verde", countryCN: "佛得角", ratePerUSD: 102.0),
        CurrencyInfo(code: "DJF", symbol: "DJF", englishName: "Djiboutian Franc", chineseName: "吉布提法郎", countryEN: "Djibouti", countryCN: "吉布提", ratePerUSD: 177.7),
        CurrencyInfo(code: "DOP", symbol: "DOP", englishName: "Dominican Peso", chineseName: "多米尼加比索", countryEN: "Dominican Republic", countryCN: "多米尼加", ratePerUSD: 60.2),
        CurrencyInfo(code: "ERN", symbol: "ERN", englishName: "Eritrean Nakfa", chineseName: "厄立特里亚纳克法", countryEN: "Eritrea", countryCN: "厄立特里亚", ratePerUSD: 15.0),
        CurrencyInfo(code: "FJD", symbol: "FJD", englishName: "Fijian Dollar", chineseName: "斐济元", countryEN: "Fiji", countryCN: "斐济", ratePerUSD: 2.26),
        CurrencyInfo(code: "FKP", symbol: "FKP", englishName: "Falkland Islands Pound", chineseName: "福克兰群岛镑", countryEN: "Falkland Islands", countryCN: "福克兰群岛", ratePerUSD: 0.79),
        CurrencyInfo(code: "GEL", symbol: "₾", englishName: "Georgian Lari", chineseName: "格鲁吉亚拉里", countryEN: "Georgia", countryCN: "格鲁吉亚", ratePerUSD: 2.73),
        CurrencyInfo(code: "GIP", symbol: "GIP", englishName: "Gibraltar Pound", chineseName: "直布罗陀镑", countryEN: "Gibraltar", countryCN: "直布罗陀", ratePerUSD: 0.79),
        CurrencyInfo(code: "GMD", symbol: "GMD", englishName: "Gambian Dalasi", chineseName: "冈比亚达拉西", countryEN: "Gambia", countryCN: "冈比亚", ratePerUSD: 71.0),
        CurrencyInfo(code: "GNF", symbol: "GNF", englishName: "Guinean Franc", chineseName: "几内亚法郎", countryEN: "Guinea", countryCN: "几内亚", ratePerUSD: 8620.0),
        CurrencyInfo(code: "GTQ", symbol: "GTQ", englishName: "Guatemalan Quetzal", chineseName: "危地马拉格查尔", countryEN: "Guatemala", countryCN: "危地马拉", ratePerUSD: 7.72),
        CurrencyInfo(code: "GYD", symbol: "GYD", englishName: "Guyanaese Dollar", chineseName: "圭亚那元", countryEN: "Guyana", countryCN: "圭亚那", ratePerUSD: 209.0),
        CurrencyInfo(code: "HNL", symbol: "HNL", englishName: "Honduran Lempira", chineseName: "洪都拉斯伦皮拉", countryEN: "Honduras", countryCN: "洪都拉斯", ratePerUSD: 25.2),
        CurrencyInfo(code: "HTG", symbol: "HTG", englishName: "Haitian Gourde", chineseName: "海地古德", countryEN: "Haiti", countryCN: "海地", ratePerUSD: 131.5),
        CurrencyInfo(code: "IQD", symbol: "IQD", englishName: "Iraqi Dinar", chineseName: "伊拉克第纳尔", countryEN: "Iraq", countryCN: "伊拉克", ratePerUSD: 1310.0),
        CurrencyInfo(code: "IRR", symbol: "IRR", englishName: "Iranian Rial", chineseName: "伊朗里亚尔", countryEN: "Iran", countryCN: "伊朗", ratePerUSD: 42100.0),
        CurrencyInfo(code: "JMD", symbol: "JMD", englishName: "Jamaican Dollar", chineseName: "牙买加元", countryEN: "Jamaica", countryCN: "牙买加", ratePerUSD: 158.0),
        CurrencyInfo(code: "KGS", symbol: "KGS", englishName: "Kyrgystani Som", chineseName: "吉尔吉斯斯坦索姆", countryEN: "Kyrgyzstan", countryCN: "吉尔吉斯斯坦", ratePerUSD: 86.2),
        CurrencyInfo(code: "KMF", symbol: "KMF", englishName: "Comorian Franc", chineseName: "科摩罗法郎", countryEN: "Comoros", countryCN: "科摩罗", ratePerUSD: 453.0),
        CurrencyInfo(code: "KYD", symbol: "KYD", englishName: "Cayman Islands Dollar", chineseName: "开曼群岛元", countryEN: "Cayman Islands", countryCN: "开曼群岛", ratePerUSD: 0.83),
        CurrencyInfo(code: "LBP", symbol: "LBP", englishName: "Lebanese Pound", chineseName: "黎巴嫩镑", countryEN: "Lebanon", countryCN: "黎巴嫩", ratePerUSD: 89500.0),
        CurrencyInfo(code: "LRD", symbol: "LRD", englishName: "Liberian Dollar", chineseName: "利比里亚元", countryEN: "Liberia", countryCN: "利比里亚", ratePerUSD: 192.0),
        CurrencyInfo(code: "LSL", symbol: "LSL", englishName: "Lesotho Loti", chineseName: "莱索托洛蒂", countryEN: "Lesotho", countryCN: "莱索托", ratePerUSD: 18.1),
        CurrencyInfo(code: "LYD", symbol: "LYD", englishName: "Libyan Dinar", chineseName: "利比亚第纳尔", countryEN: "Libya", countryCN: "利比亚", ratePerUSD: 4.86),
        CurrencyInfo(code: "MDL", symbol: "MDL", englishName: "Moldovan Leu", chineseName: "摩尔多瓦列伊", countryEN: "Moldova", countryCN: "摩尔多瓦", ratePerUSD: 18.0),
        CurrencyInfo(code: "MGA", symbol: "MGA", englishName: "Malagasy Ariary", chineseName: "马达加斯加阿里亚里", countryEN: "Madagascar", countryCN: "马达加斯加", ratePerUSD: 4620.0),
        CurrencyInfo(code: "MKD", symbol: "MKD", englishName: "Macedonian Denar", chineseName: "北马其顿第纳尔", countryEN: "North Macedonia", countryCN: "北马其顿", ratePerUSD: 57.1),
        CurrencyInfo(code: "MRU", symbol: "MRU", englishName: "Mauritanian Ouguiya", chineseName: "毛里塔尼亚乌吉亚", countryEN: "Mauritania", countryCN: "毛里塔尼亚", ratePerUSD: 39.8),
        CurrencyInfo(code: "MUR", symbol: "MUR", englishName: "Mauritian Rupee", chineseName: "毛里求斯卢比", countryEN: "Mauritius", countryCN: "毛里求斯", ratePerUSD: 46.5),
        CurrencyInfo(code: "MVR", symbol: "MVR", englishName: "Maldivian Rufiyaa", chineseName: "马尔代夫拉菲亚", countryEN: "Maldives", countryCN: "马尔代夫", ratePerUSD: 15.4),
        CurrencyInfo(code: "MWK", symbol: "MWK", englishName: "Malawian Kwacha", chineseName: "马拉维克瓦查", countryEN: "Malawi", countryCN: "马拉维", ratePerUSD: 1735.0),
        CurrencyInfo(code: "MZN", symbol: "MZN", englishName: "Mozambican Metical", chineseName: "莫桑比克梅蒂卡尔", countryEN: "Mozambique", countryCN: "莫桑比克", ratePerUSD: 63.9),
        CurrencyInfo(code: "NAD", symbol: "NAD", englishName: "Namibian Dollar", chineseName: "纳米比亚元", countryEN: "Namibia", countryCN: "纳米比亚", ratePerUSD: 18.1),
        CurrencyInfo(code: "NIO", symbol: "NIO", englishName: "Nicaraguan Cordoba", chineseName: "尼加拉瓜科多巴", countryEN: "Nicaragua", countryCN: "尼加拉瓜", ratePerUSD: 36.8),
        CurrencyInfo(code: "PAB", symbol: "PAB", englishName: "Panamanian Balboa", chineseName: "巴拿马巴波亚", countryEN: "Panama", countryCN: "巴拿马", ratePerUSD: 1.0),
        CurrencyInfo(code: "PGK", symbol: "PGK", englishName: "Papua New Guinean Kina", chineseName: "巴布亚新几内亚基那", countryEN: "Papua New Guinea", countryCN: "巴布亚新几内亚", ratePerUSD: 3.98),
        CurrencyInfo(code: "PYG", symbol: "PYG", englishName: "Paraguayan Guarani", chineseName: "巴拉圭瓜拉尼", countryEN: "Paraguay", countryCN: "巴拉圭", ratePerUSD: 7780.0),
        CurrencyInfo(code: "RSD", symbol: "RSD", englishName: "Serbian Dinar", chineseName: "塞尔维亚第纳尔", countryEN: "Serbia", countryCN: "塞尔维亚", ratePerUSD: 108.5),
        CurrencyInfo(code: "RWF", symbol: "RWF", englishName: "Rwandan Franc", chineseName: "卢旺达法郎", countryEN: "Rwanda", countryCN: "卢旺达", ratePerUSD: 1365.0),
        CurrencyInfo(code: "SBD", symbol: "SBD", englishName: "Solomon Islands Dollar", chineseName: "所罗门群岛元", countryEN: "Solomon Islands", countryCN: "所罗门群岛", ratePerUSD: 8.45),
        CurrencyInfo(code: "SCR", symbol: "SCR", englishName: "Seychellois Rupee", chineseName: "塞舌尔卢比", countryEN: "Seychelles", countryCN: "塞舌尔", ratePerUSD: 14.3),
        CurrencyInfo(code: "SDG", symbol: "SDG", englishName: "Sudanese Pound", chineseName: "苏丹镑", countryEN: "Sudan", countryCN: "苏丹", ratePerUSD: 601.0),
        CurrencyInfo(code: "SHP", symbol: "SHP", englishName: "Saint Helena Pound", chineseName: "圣赫勒拿镑", countryEN: "Saint Helena", countryCN: "圣赫勒拿", ratePerUSD: 0.79),
        CurrencyInfo(code: "SLE", symbol: "SLE", englishName: "Sierra Leonean Leone", chineseName: "塞拉利昂利昂", countryEN: "Sierra Leone", countryCN: "塞拉利昂", ratePerUSD: 22.7),
        CurrencyInfo(code: "SOS", symbol: "SOS", englishName: "Somali Shilling", chineseName: "索马里先令", countryEN: "Somalia", countryCN: "索马里", ratePerUSD: 571.0),
        CurrencyInfo(code: "SRD", symbol: "SRD", englishName: "Surinamese Dollar", chineseName: "苏里南元", countryEN: "Suriname", countryCN: "苏里南", ratePerUSD: 35.4),
        CurrencyInfo(code: "SSP", symbol: "SSP", englishName: "South Sudanese Pound", chineseName: "南苏丹镑", countryEN: "South Sudan", countryCN: "南苏丹", ratePerUSD: 3200.0),
        CurrencyInfo(code: "STN", symbol: "STN", englishName: "Sao Tome Dobra", chineseName: "圣多美多布拉", countryEN: "Sao Tome", countryCN: "圣多美", ratePerUSD: 22.6),
        CurrencyInfo(code: "SYP", symbol: "SYP", englishName: "Syrian Pound", chineseName: "叙利亚镑", countryEN: "Syria", countryCN: "叙利亚", ratePerUSD: 13000.0),
        CurrencyInfo(code: "SZL", symbol: "SZL", englishName: "Swazi Lilangeni", chineseName: "斯威士兰里兰吉尼", countryEN: "Eswatini", countryCN: "斯威士兰", ratePerUSD: 18.1),
        CurrencyInfo(code: "TJS", symbol: "TJS", englishName: "Tajikistani Somoni", chineseName: "塔吉克斯坦索莫尼", countryEN: "Tajikistan", countryCN: "塔吉克斯坦", ratePerUSD: 10.7),
        CurrencyInfo(code: "TMT", symbol: "TMT", englishName: "Turkmenistani Manat", chineseName: "土库曼斯坦马纳特", countryEN: "Turkmenistan", countryCN: "土库曼斯坦", ratePerUSD: 3.5),
        CurrencyInfo(code: "TOP", symbol: "TOP", englishName: "Tongan Paanga", chineseName: "汤加潘加", countryEN: "Tonga", countryCN: "汤加", ratePerUSD: 2.36),
        CurrencyInfo(code: "TTD", symbol: "TTD", englishName: "Trinidad and Tobago Dollar", chineseName: "特立尼达和多巴哥元", countryEN: "Trinidad and Tobago", countryCN: "特立尼达和多巴哥", ratePerUSD: 6.78),
        CurrencyInfo(code: "UYU", symbol: "UYU", englishName: "Uruguayan Peso", chineseName: "乌拉圭比索", countryEN: "Uruguay", countryCN: "乌拉圭", ratePerUSD: 42.3),
        CurrencyInfo(code: "UZS", symbol: "UZS", englishName: "Uzbekistan Som", chineseName: "乌兹别克斯坦苏姆", countryEN: "Uzbekistan", countryCN: "乌兹别克斯坦", ratePerUSD: 12800.0),
        CurrencyInfo(code: "VES", symbol: "VES", englishName: "Venezuelan Bolivar", chineseName: "委内瑞拉玻利瓦尔", countryEN: "Venezuela", countryCN: "委内瑞拉", ratePerUSD: 44.5),
        CurrencyInfo(code: "VUV", symbol: "VUV", englishName: "Vanuatu Vatu", chineseName: "瓦努阿图瓦图", countryEN: "Vanuatu", countryCN: "瓦努阿图", ratePerUSD: 120.0),
        CurrencyInfo(code: "WST", symbol: "WST", englishName: "Samoan Tala", chineseName: "萨摩亚塔拉", countryEN: "Samoa", countryCN: "萨摩亚", ratePerUSD: 2.76),
        CurrencyInfo(code: "XCD", symbol: "XCD", englishName: "East Caribbean Dollar", chineseName: "东加勒比元", countryEN: "East Caribbean", countryCN: "东加勒比", ratePerUSD: 2.7),
        CurrencyInfo(code: "XPF", symbol: "XPF", englishName: "CFP Franc", chineseName: "太平洋法郎", countryEN: "French Polynesia", countryCN: "法属波利尼西亚", ratePerUSD: 110.0),
        CurrencyInfo(code: "YER", symbol: "YER", englishName: "Yemeni Rial", chineseName: "也门里亚尔", countryEN: "Yemen", countryCN: "也门", ratePerUSD: 250.0),
        CurrencyInfo(code: "ZMW", symbol: "ZMW", englishName: "Zambian Kwacha", chineseName: "赞比亚克瓦查", countryEN: "Zambia", countryCN: "赞比亚", ratePerUSD: 27.1),
        CurrencyInfo(code: "ZWL", symbol: "ZWL", englishName: "Zimbabwean Dollar", chineseName: "津巴布韦元", countryEN: "Zimbabwe", countryCN: "津巴布韦", ratePerUSD: 322.0),
        CurrencyInfo(code: "BTC", symbol: "₿", englishName: "Bitcoin", chineseName: "比特币", countryEN: "Crypto", countryCN: "加密", ratePerUSD: 0.000011),
        CurrencyInfo(code: "ETH", symbol: "Ξ", englishName: "Ethereum", chineseName: "以太坊", countryEN: "Crypto", countryCN: "加密", ratePerUSD: 0.00031),
        CurrencyInfo(code: "XAU", symbol: "XAU", englishName: "Gold Ounce", chineseName: "黄金盎司", countryEN: "Commodity", countryCN: "黄金", ratePerUSD: 0.00038),
        CurrencyInfo(code: "XAG", symbol: "XAG", englishName: "Silver Ounce", chineseName: "白银盎司", countryEN: "Commodity", countryCN: "白银", ratePerUSD: 0.032),
        CurrencyInfo(code: "XDR", symbol: "XDR", englishName: "IMF Special Drawing Rights", chineseName: "特别提款权", countryEN: "IMF", countryCN: "国际货币基金组织", ratePerUSD: 0.76),
        CurrencyInfo(code: "CUC", symbol: "CUC", englishName: "Cuban Convertible Peso", chineseName: "古巴可兑换比索", countryEN: "Cuba", countryCN: "古巴", ratePerUSD: 1.0),
        CurrencyInfo(code: "SVC", symbol: "SVC", englishName: "Salvadoran Colon", chineseName: "萨尔瓦多科朗", countryEN: "El Salvador", countryCN: "萨尔瓦多", ratePerUSD: 8.75),
        CurrencyInfo(code: "GGP", symbol: "GGP", englishName: "Guernsey Pound", chineseName: "根西岛镑", countryEN: "Guernsey", countryCN: "根西岛", ratePerUSD: 0.79),
        CurrencyInfo(code: "JEP", symbol: "JEP", englishName: "Jersey Pound", chineseName: "泽西岛镑", countryEN: "Jersey", countryCN: "泽西岛", ratePerUSD: 0.79),
        CurrencyInfo(code: "IMP", symbol: "IMP", englishName: "Manx Pound", chineseName: "马恩岛镑", countryEN: "Isle of Man", countryCN: "马恩岛", ratePerUSD: 0.79)
    ]
}

// MARK: - Unified CalculatorEngine

public enum CalculatorEvaluation: Hashable, Sendable {
    case math(MathParseResult)
    case unit([UnitConversionResult])
    case currency([CurrencyConversionResult])
}

public final class CalculatorEngine: @unchecked Sendable {
    public let unitConverter: UnitConversionEngine
    public let currencyConverter: CurrencyConverter

    public init(
        unitConverter: UnitConversionEngine = .shared,
        currencyConverter: CurrencyConverter = .shared
    ) {
        self.unitConverter = unitConverter
        self.currencyConverter = currencyConverter
    }

    /// Evaluates a query across currency conversion, unit conversion, and math expressions.
    public func evaluate(_ rawQuery: String) -> CalculatorEvaluation? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle explicit `大写` / `rmb` prefix or suffix (e.g. `大写 123.45` or `123.45大写`)
        if let stripped = stripUppercaseKeyword(trimmed),
           let math = try? MathExpressionParser.evaluate(stripped) {
            return .math(math)
        }

        // 1. Currency conversion
        let currencyResults = currencyConverter.parseAndConvert(trimmed)
        if !currencyResults.isEmpty {
            return .currency(currencyResults)
        }

        // 2. Unit conversion
        let unitResults = unitConverter.parseAndConvert(trimmed)
        if !unitResults.isEmpty {
            return .unit(unitResults)
        }

        // 3. Math expression
        if let math = try? MathExpressionParser.evaluate(trimmed) {
            return .math(math)
        }

        return nil
    }

    /// Produces launcher `SearchItem` results for real-time search integration.
    public func searchItems(for rawQuery: String) -> [SearchItem] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        guard let eval = evaluate(trimmed) else { return [] }

        switch eval {
        case .currency(let conversions):
            return conversions.enumerated().map { idx, conv in
                SearchItem(
                    id: "ext.currency.\(conv.source.code).\(conv.target.code).\(idx)",
                    title: conv.formattedOutput,
                    subtitle: "\(conv.source.code) → \(conv.target.code) (\(conv.target.chineseName)) · \(conv.rateText)",
                    category: .currency,
                    iconName: "dollarsign.circle.fill",
                    keywords: [conv.source.code, conv.target.code, conv.target.chineseName],
                    score: 960.0 - Double(idx * 10),
                    actions: [
                        ActionItem(id: "copyResult", kind: .copyResult, title: "Copy Result", iconName: "doc.on.doc", isPrimary: true),
                        ActionItem(id: "copyExpression", kind: .copyExpression, title: "Copy Formula", iconName: "equal.square")
                    ],
                    preview: .calculator(
                        expression: "\(MathExpressionParser.formatNumber(conv.amount, grouping: true)) \(conv.source.code) → \(conv.target.code)",
                        result: conv.formattedOutput,
                        uppercaseChinese: ChineseCurrencyFormatter.format(conv.convertedAmount)
                    ),
                    metadata: [
                        "result": conv.formattedOutput,
                        "expression": trimmed,
                        "uppercase": ChineseCurrencyFormatter.format(conv.convertedAmount),
                        "sourceCode": conv.source.code,
                        "targetCode": conv.target.code
                    ]
                )
            }

        case .unit(let conversions):
            return conversions.enumerated().map { idx, conv in
                SearchItem(
                    id: "ext.unit.\(conv.fromUnit.id).\(conv.toUnit.id).\(idx)",
                    title: conv.formattedOutput,
                    subtitle: "\(conv.fromUnit.displayName) → \(conv.toUnit.displayName) (\(conv.fromUnit.category.displayName))",
                    category: .calculator,
                    iconName: "ruler",
                    keywords: [conv.fromUnit.symbol, conv.toUnit.symbol],
                    score: 950.0 - Double(idx * 10),
                    actions: [
                        ActionItem(id: "copyResult", kind: .copyResult, title: "Copy Result", iconName: "doc.on.doc", isPrimary: true),
                        ActionItem(id: "copyExpression", kind: .copyExpression, title: "Copy Formula", iconName: "equal.square")
                    ],
                    preview: .calculator(
                        expression: "\(MathExpressionParser.formatNumber(conv.inputAmount, grouping: true)) \(conv.fromUnit.symbol)",
                        result: conv.formattedOutput,
                        uppercaseChinese: nil
                    ),
                    metadata: [
                        "result": conv.formattedOutput,
                        "expression": trimmed
                    ]
                )
            }

        case .math(let math):
            // Avoid cluttering app/timestamp search when user only types a bare integer (unless hex/bin/uppercase keyword/trailing `=`)
            let hasExpressionTrigger = Self.looksLikeLauncherMathTrigger(trimmed)
            guard hasExpressionTrigger else { return [] }

            return [
                SearchItem(
                    id: "ext.calculator.result",
                    title: math.groupedFormattedValue,
                    subtitle: "= \(math.expression) · \(math.chineseUppercase)",
                    category: .calculator,
                    iconName: "equal.circle.fill",
                    keywords: ["calc", "math", "rmb", "大写"],
                    score: 970.0,
                    actions: [
                        ActionItem(id: "copyResult", kind: .copyResult, title: "Copy Result", iconName: "doc.on.doc", isPrimary: true),
                        ActionItem(id: "copyChineseUppercase", kind: .custom("copyChineseUppercase"), title: "Copy 人民币大写", iconName: "yensign.circle"),
                        ActionItem(id: "copyExpression", kind: .copyExpression, title: "Copy Formula", iconName: "equal.square")
                    ],
                    preview: .calculator(
                        expression: math.expression,
                        result: math.groupedFormattedValue,
                        uppercaseChinese: math.chineseUppercase
                    ),
                    metadata: [
                        "result": math.formattedValue,
                        "groupedResult": math.groupedFormattedValue,
                        "expression": math.expression,
                        "uppercase": math.chineseUppercase
                    ]
                )
            ]
        }
    }

    private func stripUppercaseKeyword(_ text: String) -> String? {
        let lower = text.lowercased()
        let markers = ["大写", "人民币大写", "daxie", "rmb"]
        for marker in markers {
            if lower.hasPrefix(marker) {
                let rest = String(text.dropFirst(marker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { return rest }
            }
            if lower.hasSuffix(marker) {
                let rest = String(text.dropLast(marker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { return rest }
            }
        }
        return nil
    }

    private static func looksLikeLauncherMathTrigger(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("0x") || lower.contains("0b") || lower.contains("0o") { return true }
        if text.hasSuffix("=") { return true }
        if lower.contains("大写") || lower.contains("daxie") { return true }
        let triggers = CharacterSet(charactersIn: "+-*/×÷^%()（）")
        if text.rangeOfCharacter(from: triggers) != nil { return true }
        for fn in ["sqrt(", "sin(", "cos(", "tan(", "log(", "ln(", "abs(", "pow(", "min(", "max(", "pi", "π"] {
            if lower.contains(fn) { return true }
        }
        // Decimal number like 123.45 (useful for 人民币大写) but not bare integers like `1700000000` or `1`
        if text.contains("."), Double(text.replacingOccurrences(of: ",", with: "")) != nil {
            return true
        }
        return false
    }
}
