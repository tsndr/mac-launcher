import Foundation
import XCTest
@testable import MacLauncher

final class CalculatorEngineTests: XCTestCase {
    private let engine = CalculatorEngine(locale: Locale(identifier: "en_US"))

    func testBasicArithmeticAndPrecedence() {
        XCTAssertEqual(engine.evaluate("2 + 2")?.copyValue, "4")
        XCTAssertEqual(engine.evaluate("2 + 3 * 4")?.copyValue, "14")
        XCTAssertEqual(engine.evaluate("(2 + 3) * 4")?.copyValue, "20")
        XCTAssertEqual(engine.evaluate("10 - 3 - 2")?.copyValue, "5")
        XCTAssertEqual(engine.evaluate("5 / 2")?.copyValue, "2.5")
        XCTAssertEqual(engine.evaluate("20 / 4 / 2")?.copyValue, "2.5")
    }

    func testUnaryOperatorsAndExponentiation() {
        XCTAssertEqual(engine.evaluate("-2 ^ 2")?.copyValue, "-4")
        XCTAssertEqual(engine.evaluate("(-2) ^ 2")?.copyValue, "4")
        XCTAssertEqual(engine.evaluate("2 ^ -3")?.copyValue, "0.125")
        XCTAssertEqual(engine.evaluate("2 ^ 3 ^ 2")?.copyValue, "512")
        XCTAssertEqual(engine.evaluate("2 ** 10")?.copyValue, "1024")
        XCTAssertEqual(engine.evaluate("2 * -3")?.copyValue, "-6")
        XCTAssertEqual(engine.evaluate("-(2 + 3)")?.copyValue, "-5")
    }

    func testImplicitMultiplication() {
        XCTAssertEqual(engine.evaluate("2(3 + 4)")?.copyValue, "14")
        XCTAssertEqual(engine.evaluate("(2 + 3)(4 + 5)")?.copyValue, "45")
        XCTAssertEqual(engine.evaluate("3sqrt(16)")?.copyValue, "12")
        XCTAssertEqual(engine.evaluate("6 / 2(1 + 2)")?.copyValue, "9")
        XCTAssertEqual(engine.evaluate("2pi")?.value ?? 0, Double.pi * 2, accuracy: 1e-12)
        XCTAssertEqual(engine.evaluate("2e")?.value ?? 0, M_E * 2, accuracy: 1e-12)
    }

    func testPercentagesAndModulo() {
        XCTAssertEqual(engine.evaluate("50%")?.copyValue, "0.5")
        XCTAssertEqual(engine.evaluate("200 + 15%")?.copyValue, "230")
        XCTAssertEqual(engine.evaluate("200 - 15%")?.copyValue, "170")
        XCTAssertEqual(engine.evaluate("100 + 10% + 10%")?.copyValue, "121")
        XCTAssertEqual(engine.evaluate("50% + 25%")?.copyValue, "0.75")
        XCTAssertEqual(engine.evaluate("200 * 15%")?.copyValue, "30")
        XCTAssertEqual(engine.evaluate("15% of 200")?.copyValue, "30")
        XCTAssertEqual(engine.evaluate("200 + 15% of 100")?.copyValue, "215")
        XCTAssertEqual(engine.evaluate("10 % 3")?.copyValue, "1")
        XCTAssertEqual(engine.evaluate("10 mod 3")?.copyValue, "1")
        XCTAssertEqual(engine.evaluate("10 % (2 + 1)")?.copyValue, "1")
    }

    func testFunctionsConstantsAndFactorial() {
        XCTAssertEqual(engine.evaluate("sqrt(144)")?.copyValue, "12")
        XCTAssertEqual(engine.evaluate("cbrt(27)")?.copyValue, "3")
        XCTAssertEqual(engine.evaluate("abs(-42)")?.copyValue, "42")
        XCTAssertEqual(engine.evaluate("log(1000)")?.copyValue, "3")
        XCTAssertEqual(engine.evaluate("log2(1024)")?.copyValue, "10")
        XCTAssertEqual(engine.evaluate("ln(e)")?.copyValue, "1")
        XCTAssertEqual(engine.evaluate("sin(0)")?.copyValue, "0")
        XCTAssertEqual(engine.evaluate("cos(0)")?.copyValue, "1")
        XCTAssertEqual(engine.evaluate("floor(3.9)")?.copyValue, "3")
        XCTAssertEqual(engine.evaluate("ceil(3.1)")?.copyValue, "4")
        XCTAssertEqual(engine.evaluate("round(3.5)")?.copyValue, "4")
        XCTAssertEqual(engine.evaluate("pow(2, 8)")?.copyValue, "256")
        XCTAssertEqual(engine.evaluate("min(10, 3, 7)")?.copyValue, "3")
        XCTAssertEqual(engine.evaluate("max(1,200)")?.copyValue, "200")
        XCTAssertEqual(engine.evaluate("5!")?.copyValue, "120")
        XCTAssertEqual(engine.evaluate("0!")?.copyValue, "1")
        XCTAssertEqual(engine.evaluate("SQRT(81)")?.copyValue, "9")
    }

    func testUnicodeOperatorsAndEqualsSign() {
        XCTAssertEqual(engine.evaluate("12 × 8")?.copyValue, "96")
        XCTAssertEqual(engine.evaluate("1920 x 1080")?.copyValue, "2073600")
        XCTAssertEqual(engine.evaluate("144 ÷ 12")?.copyValue, "12")
        XCTAssertEqual(engine.evaluate("10 − 4")?.copyValue, "6")
        XCTAssertEqual(engine.evaluate("2π")?.value ?? 0, Double.pi * 2, accuracy: 1e-12)
        XCTAssertEqual(engine.evaluate("2 + 2 =")?.copyValue, "4")
        XCTAssertEqual(engine.evaluate("= 2 + 2")?.copyValue, "4")
        XCTAssertEqual(engine.evaluate("= 42")?.copyValue, "42")
        XCTAssertEqual(engine.evaluate("= pi")?.value ?? 0, Double.pi, accuracy: 1e-12)
    }

    func testNumberSeparatorsAndFormatting() {
        let large = engine.evaluate("1,000 + 2,500")
        XCTAssertEqual(large?.copyValue, "3500")
        XCTAssertEqual(large?.formattedValue, "3,500")

        let decimalWithThousands = engine.evaluate("1,234.56 * 2")
        XCTAssertEqual(decimalWithThousands?.copyValue, "2469.12")
        XCTAssertEqual(decimalWithThousands?.formattedValue, "2,469.12")

        let underscores = engine.evaluate("1_000_000 / 2")
        XCTAssertEqual(underscores?.copyValue, "500000")
        XCTAssertEqual(underscores?.formattedValue, "500,000")

        let decimalComma = engine.evaluate("1,5 + 2,25")
        XCTAssertEqual(decimalComma?.copyValue, "3.75")

        // Floating-point noise cleanup
        XCTAssertEqual(engine.evaluate("0.1 + 0.2")?.copyValue, "0.3")
        XCTAssertEqual(engine.evaluate("1.1 * 3")?.copyValue, "3.3")
        XCTAssertEqual(engine.evaluate("100 - 99.9")?.copyValue, "0.1")

        // Negative zero normalization
        XCTAssertEqual(engine.evaluate("-0 * 5")?.copyValue, "0")

        // Scientific notation input and output
        XCTAssertEqual(engine.evaluate("1e6 + 500")?.copyValue, "1000500")
        XCTAssertEqual(engine.evaluate("10 ^ 20")?.copyValue, "1e20")
        XCTAssertEqual(engine.evaluate("1 / 1e12")?.copyValue, "1e-12")
        XCTAssertEqual(engine.evaluate("5 / 1_000_000")?.copyValue, "0.000005")
    }

    func testNonMathAndInvalidQueriesReturnNil() {
        // Plain numbers and constants without an operation should not hijack app search
        XCTAssertNil(engine.evaluate(""))
        XCTAssertNil(engine.evaluate("   "))
        XCTAssertNil(engine.evaluate("42"))
        XCTAssertNil(engine.evaluate("-5"))
        XCTAssertNil(engine.evaluate("pi"))
        XCTAssertNil(engine.evaluate("e"))
        XCTAssertNil(engine.evaluate("log"))

        // App names and malformed expressions
        XCTAssertNil(engine.evaluate("1Password"))
        XCTAssertNil(engine.evaluate("Safari"))
        XCTAssertNil(engine.evaluate("2 3"))
        XCTAssertNil(engine.evaluate("0x10"))
        XCTAssertNil(engine.evaluate("2 +"))
        XCTAssertNil(engine.evaluate("(2 + 3"))
        XCTAssertNil(engine.evaluate("2 + * 3"))
        XCTAssertNil(engine.evaluate("1.2.3 + 1"))
        XCTAssertNil(engine.evaluate("1,234,56 + 1"))
        XCTAssertNil(engine.evaluate("sqrt()"))

        // Undefined or non-finite results
        XCTAssertNil(engine.evaluate("1 / 0"))
        XCTAssertNil(engine.evaluate("10 % 0"))
        XCTAssertNil(engine.evaluate("sqrt(-1)"))
        XCTAssertNil(engine.evaluate("log(0)"))
        XCTAssertNil(engine.evaluate("10 ^ 1000"))
        XCTAssertNil(engine.evaluate("200!"))
        XCTAssertNil(engine.evaluate("(-3)!"))
        XCTAssertNil(engine.evaluate("1.5!"))
    }

    func testSafetyLimits() {
        let deepParens = String(repeating: "(", count: 80) + "1 + 1" + String(repeating: ")", count: 80)
        XCTAssertNil(engine.evaluate(deepParens))

        let tooLong = String(repeating: "1+", count: 300) + "1"
        XCTAssertNil(engine.evaluate(tooLong))
    }
}
