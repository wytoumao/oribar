import Foundation
import OribarCore
import Testing
@testable import OribarExtensions

@Suite("Calculator, Chinese Numerals, Units & Currencies")
struct CalculatorEngineTests {
    @Test("Recursive-descent math parser arithmetic, precedence, functions, and radix literals")
    func mathParserOperations() throws {
        // Basic arithmetic & precedence
        #expect(try MathExpressionParser.evaluate("1 + 2 * 3 - 4 / 2").value == 5)
        #expect(try MathExpressionParser.evaluate("(1 + 2) * (3 + 4)").value == 21)
        #expect(try MathExpressionParser.evaluate("1,000 + 2,500.5").value == 3500.5)
        #expect(try MathExpressionParser.evaluate("2x3 + 4÷2").value == 8)

        // Power associativity and unary minus precedence
        #expect(try MathExpressionParser.evaluate("2^3^2").value == 512)
        #expect(try MathExpressionParser.evaluate("-2^2").value == -4)
        #expect(try MathExpressionParser.evaluate("(-2)^2").value == 4)
        #expect(try MathExpressionParser.evaluate("2^-2").value == 0.25)

        // Modulo vs percentage disambiguation
        #expect(try MathExpressionParser.evaluate("10 % 3").value == 1)
        #expect(try MathExpressionParser.evaluate("4%3").value == 1)
        #expect(try MathExpressionParser.evaluate("200 * 10%").value == 20)
        #expect(try MathExpressionParser.evaluate("50% + 25%").value == 0.75)

        // Functions & constants
        #expect(try MathExpressionParser.evaluate("sqrt(144)").value == 12)
        #expect(try MathExpressionParser.evaluate("abs(-42.5)").value == 42.5)
        #expect(try MathExpressionParser.evaluate("log(1000)").value == 3)
        #expect(abs((try MathExpressionParser.evaluate("ln(e^3)").value) - 3.0) < 1e-9)
        #expect(abs((try MathExpressionParser.evaluate("sin(pi / 2) + cos(0) + tan(0)").value) - 2.0) < 1e-9)

        // Hex, binary, octal literals & multi-arg functions
        #expect(try MathExpressionParser.evaluate("0xFF + 0b1010").value == 265)
        #expect(try MathExpressionParser.evaluate("0o77").value == 63)
        #expect(try MathExpressionParser.evaluate("2x0x10").value == 32)
        #expect(try MathExpressionParser.evaluate("pow(2, 5) + min(10, 3) + max(4, 9)").value == 44)
        #expect(try MathExpressionParser.evaluate("123.45=").formattedValue == "123.45")
    }

    @Test("Math parser error edge cases")
    func mathParserErrors() {
        #expect(throws: CalculatorError.divideByZero) {
            try MathExpressionParser.evaluate("10 / (5 - 5)")
        }
        #expect(throws: CalculatorError.remainderByZero) {
            try MathExpressionParser.evaluate("10 % 0")
        }
        #expect(throws: CalculatorError.incompleteExpression) {
            try MathExpressionParser.evaluate("(2 + 3")
        }
        #expect(throws: CalculatorError.emptyExpression) {
            try MathExpressionParser.evaluate("   ")
        }
        #expect(throws: CalculatorError.domainError("sqrt of negative number")) {
            try MathExpressionParser.evaluate("sqrt(-9)")
        }
    }

    @Test("Chinese uppercase financial numerals (人民币大写)")
    func chineseUppercaseNumerals() {
        #expect(ChineseCurrencyFormatter.format(123.45) == "壹佰贰拾叁元肆角伍分")
        #expect(ChineseCurrencyFormatter.format(0) == "零元整")
        #expect(ChineseCurrencyFormatter.format(100) == "壹佰元整")
        #expect(ChineseCurrencyFormatter.format(100.5) == "壹佰元伍角整")
        #expect(ChineseCurrencyFormatter.format(100.05) == "壹佰元零伍分")
        #expect(ChineseCurrencyFormatter.format(10004) == "壹万零肆元整")
        #expect(ChineseCurrencyFormatter.format(100_000_000) == "壹亿元整")
        #expect(ChineseCurrencyFormatter.format(-123.45) == "负壹佰贰拾叁元肆角伍分")
    }

    @Test("Unit conversions across all 8 categories")
    func unitConversions() throws {
        let converter = UnitConversionEngine()

        let kmToMi = converter.parseAndConvert("10 km to mi")
        let mi = try #require(kmToMi.first)
        #expect(abs(mi.outputAmount - 6.21371192) < 1e-4)

        let cToF = converter.parseAndConvert("100 c in f")
        let f = try #require(cToF.first)
        #expect(abs(f.outputAmount - 212.0) < 1e-6)

        let fToC = converter.parseAndConvert("32 °F > °C")
        let c = try #require(fToC.first)
        #expect(abs(c.outputAmount - 0.0) < 1e-6)

        let kgToLb = converter.parseAndConvert("10 kg > lb")
        let lb = try #require(kgToLb.first)
        #expect(abs(lb.outputAmount - 22.046226) < 1e-4)

        let dataConv = converter.parseAndConvert("2048 MB to GB")
        let gb = try #require(dataConv.first)
        #expect(abs(gb.outputAmount - 2.0) < 1e-6)

        let timeConv = converter.parseAndConvert("2 h to min")
        let mins = try #require(timeConv.first)
        #expect(abs(mins.outputAmount - 120.0) < 1e-6)

        let speedConv = converter.parseAndConvert("36 km/h to m/s")
        let mps = try #require(speedConv.first)
        #expect(abs(mps.outputAmount - 10.0) < 1e-6)

        let areaConv = converter.parseAndConvert("1 ha to m2")
        let m2 = try #require(areaConv.first)
        #expect(abs(m2.outputAmount - 10_000.0) < 1e-6)

        let volConv = converter.parseAndConvert("2 L to mL")
        let ml = try #require(volConv.first)
        #expect(abs(ml.outputAmount - 2000.0) < 1e-6)
    }

    @Test("150+ currencies table, 6 Oribar input formats, target conversion & offline SQLite caching")
    func currencyConversions() throws {
        let store = try SQLiteStore.inMemory()
        let currency = CurrencyConverter(store: store)
        #expect(currency.allCurrencies.count >= 150)

        // Default CNY <-> USD pair
        let usdToCny = currency.parseAndConvert("$100")
        #expect(usdToCny.first?.target.code == "CNY")
        #expect(abs((usdToCny.first?.convertedAmount ?? 0) - 725.0) < 1e-6)

        let cnyToUsd = currency.parseAndConvert("￥725")
        #expect(cnyToUsd.first?.target.code == "USD")
        #expect(abs((cnyToUsd.first?.convertedAmount ?? 0) - 100.0) < 1e-6)

        // Colloquial, country EN/CN, currency name, and Pinyin targets
        #expect(currency.parseAndConvert("100元").first?.source.code == "CNY")
        #expect(currency.parseAndConvert("100RMB").first?.source.code == "CNY")
        #expect(currency.parseAndConvert("China100").first?.source.code == "CNY")
        #expect(currency.parseAndConvert("中国100").first?.source.code == "CNY")
        #expect(currency.parseAndConvert("1usd>cny").first?.target.code == "CNY")
        #expect(currency.parseAndConvert("cny100>riben").first?.target.code == "JPY")
        #expect(currency.parseAndConvert("1meiyuan>中国").first?.target.code == "CNY")

        // Rate override persists to SQLite and reloads
        currency.applyRates(["CNY": 7.50], isLive: true)
        let reloaded = CurrencyConverter(store: store)
        let updated = try #require(reloaded.convert(100, from: "USD", to: "CNY"))
        #expect(abs(updated.convertedAmount - 750.0) < 1e-6)
    }

    @Test("CalculatorEngine generates SearchItems for math, units, and currency")
    func calculatorSearchItems() {
        let engine = CalculatorEngine()
        let mathItems = engine.searchItems(for: "123 + 0.45")
        #expect(mathItems.count == 1)
        #expect(mathItems[0].category == .calculator)
        #expect(mathItems[0].metadata["uppercase"] == "壹佰贰拾叁元肆角伍分")

        let currencyItems = engine.searchItems(for: "$100")
        #expect(currencyItems.first?.category == .currency)

        // Bare 10-digit epoch should NOT clutter calculator search
        #expect(engine.searchItems(for: "1700000000").isEmpty)
    }
}
