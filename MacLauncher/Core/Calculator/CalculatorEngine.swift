import Foundation

struct CalculatorResult: Equatable, Sendable {
    let expression: String
    let value: Double
    let formattedValue: String
    let copyValue: String
}

struct CalculatorEngine: Sendable {
    private static let maxInputLength = 500
    private static let maxNestingDepth = 64
    private static let maxExactInteger = 9_007_199_254_740_992.0 // 2^53

    let locale: Locale

    init(locale: Locale = .current) {
        self.locale = locale
    }

    func evaluate(_ query: String) -> CalculatorResult? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxInputLength else { return nil }

        let hasLeadingEquals = trimmed.hasPrefix("=")
        var expr = trimmed
        if hasLeadingEquals {
            expr = String(expr.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if expr.hasSuffix("=") {
            expr = String(expr.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !expr.isEmpty else { return nil }

        var lexer = Lexer(input: expr)
        guard let tokens = lexer.tokenize(), !tokens.isEmpty else {
            return nil
        }

        var parser = Parser(tokens: tokens, maxDepth: Self.maxNestingDepth)
        guard let evaluated = parser.parse() else { return nil }

        guard hasLeadingEquals || parser.hasOperation else { return nil }
        guard evaluated.value.isFinite else { return nil }

        let cleanValue = evaluated.value == 0 ? 0.0 : evaluated.value
        let (formatted, raw) = formatNumber(cleanValue)

        return CalculatorResult(
            expression: expr,
            value: cleanValue,
            formattedValue: formatted,
            copyValue: raw
        )
    }

    private func formatNumber(_ value: Double) -> (formatted: String, copy: String) {
        let absValue = abs(value)

        if absValue >= 1e15 || (absValue > 0 && absValue < 1e-9) {
            let sci = formatScientific(value)
            return (sci, sci)
        }

        if absValue < Self.maxExactInteger && value.rounded() == value {
            let intValue = Int64(value)
            let copy = String(intValue)
            let formatted = formatWithGrouping(NSNumber(value: intValue), maxFractionDigits: 0) ?? copy
            return (formatted, copy)
        }

        let posix = Locale(identifier: "en_US_POSIX")
        // 12 significant digits removes IEEE 754 noise (e.g. 0.1 + 0.2 -> 0.3) while preserving fractional parts for large numbers.
        let formatSpec = absValue >= 1e12 ? "%.15g" : "%.12g"
        let roundedString = String(format: formatSpec, locale: posix, value)

        if let decimal = Decimal(string: roundedString, locale: posix) {
            let copy = decimal.description
            let formatted = formatWithGrouping(NSDecimalNumber(decimal: decimal), maxFractionDigits: 12) ?? copy
            return (formatted, copy)
        }

        return (roundedString, roundedString)
    }

    private func formatScientific(_ value: Double) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        let raw = String(format: "%.10e", locale: posix, value).lowercased()
        let parts = raw.split(separator: "e", maxSplits: 1)
        guard parts.count == 2 else { return raw }

        var mantissa = String(parts[0])
        if mantissa.contains(".") {
            while mantissa.last == "0" {
                mantissa.removeLast()
            }
            if mantissa.last == "." {
                mantissa.removeLast()
            }
        }

        let expInt = Int(parts[1]) ?? 0
        return "\(mantissa)e\(expInt)"
    }

    private func formatWithGrouping(_ number: NSNumber, maxFractionDigits: Int) -> String? {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = maxFractionDigits
        return formatter.string(from: number)
    }
}

// MARK: - Lexer

private enum Token: Equatable {
    case number(Double)
    case identifier(String)
    case plus
    case minus
    case multiply
    case divide
    case power
    case percent
    case factorial
    case leftParen
    case rightParen
    case comma
}

private struct Lexer {
    private let chars: [Character]
    private var index: Int = 0
    private var parenIsFunctionCall: [Bool] = []
    private var lastToken: Token?

    init(input: String) {
        self.chars = Array(input)
    }

    private var isInsideFunctionCall: Bool {
        parenIsFunctionCall.last == true
    }

    mutating func tokenize() -> [Token]? {
        var tokens: [Token] = []
        tokens.reserveCapacity(chars.count)

        while index < chars.count {
            let ch = chars[index]

            if ch.isWhitespace {
                index += 1
                continue
            }

            if ch.isASCIIDigit || (ch == "." && peekNext()?.isASCIIDigit == true) {
                guard let number = readNumber() else { return nil }
                let token = Token.number(number)
                tokens.append(token)
                lastToken = token
                continue
            }

            if ch.isIdentifierStart {
                let ident = readIdentifier()
                let token = Token.identifier(ident)
                tokens.append(token)
                lastToken = token
                continue
            }

            let token: Token
            switch ch {
            case "+":
                token = .plus
                index += 1
            case "-", "\u{2212}": // ASCII hyphen-minus or Unicode minus
                token = .minus
                index += 1
            case "*":
                if peekNext() == "*" {
                    token = .power
                    index += 2
                } else {
                    token = .multiply
                    index += 1
                }
            case "\u{00D7}", "\u{00B7}": // × or ·
                token = .multiply
                index += 1
            case "/", "\u{00F7}": // / or ÷
                token = .divide
                index += 1
            case "^":
                token = .power
                index += 1
            case "%":
                token = .percent
                index += 1
            case "!":
                token = .factorial
                index += 1
            case "(":
                let isFunc: Bool
                if case .identifier(let name) = lastToken, Parser.isFunctionName(name) {
                    isFunc = true
                } else {
                    isFunc = false
                }
                parenIsFunctionCall.append(isFunc)
                token = .leftParen
                index += 1
            case ")":
                _ = parenIsFunctionCall.popLast()
                token = .rightParen
                index += 1
            case ",":
                token = .comma
                index += 1
            default:
                return nil
            }

            tokens.append(token)
            lastToken = token
        }

        return tokens
    }

    private mutating func readNumber() -> Double? {
        var buffer = ""
        var hasDecimalPoint = false
        var hasThousandsComma = false

        // Read integer part with optional `_` or `,` separators
        var leadingDigits = 0
        while index < chars.count {
            let ch = chars[index]
            if ch.isASCIIDigit {
                buffer.append(ch)
                leadingDigits += 1
                index += 1
            } else if ch == "_" && leadingDigits > 0 && peekNext()?.isASCIIDigit == true {
                index += 1
            } else if ch == "," && !isInsideFunctionCall && leadingDigits > 0 {
                if !hasDecimalPoint && isThousandsCommaGroup(at: index, precedingDigits: leadingDigits, alreadyHasThousands: hasThousandsComma) {
                    hasThousandsComma = true
                    index += 1
                    // Consume the 3 digits of the group
                    for _ in 0..<3 {
                        buffer.append(chars[index])
                        index += 1
                    }
                    leadingDigits = 3
                } else if !hasDecimalPoint && !hasThousandsComma && peekNext()?.isASCIIDigit == true {
                    // Treat single comma outside function calls as decimal separator (e.g. 1,5 + 2,5)
                    hasDecimalPoint = true
                    buffer.append(".")
                    index += 1
                    break
                } else {
                    break
                }
            } else {
                break
            }
        }

        // Read fractional part
        if !hasDecimalPoint && index < chars.count && chars[index] == "." {
            hasDecimalPoint = true
            buffer.append(".")
            index += 1
        }

        if hasDecimalPoint {
            var fracDigits = 0
            while index < chars.count {
                let ch = chars[index]
                if ch.isASCIIDigit {
                    buffer.append(ch)
                    fracDigits += 1
                    index += 1
                } else if ch == "_" && fracDigits > 0 && peekNext()?.isASCIIDigit == true {
                    index += 1
                } else {
                    break
                }
            }
            if buffer == "." {
                return nil
            }
        }

        // Optional scientific notation exponent (only when followed by digits, so `2e` stays `2 * e`)
        if index < chars.count && (chars[index] == "e" || chars[index] == "E") {
            let savedIndex = index
            var expIndex = index + 1
            if expIndex < chars.count && (chars[expIndex] == "+" || chars[expIndex] == "-") {
                expIndex += 1
            }
            if expIndex < chars.count && chars[expIndex].isASCIIDigit {
                buffer.append("e")
                index += 1
                if index < chars.count && (chars[index] == "+" || chars[index] == "-") {
                    buffer.append(chars[index])
                    index += 1
                }
                while index < chars.count && chars[index].isASCIIDigit {
                    buffer.append(chars[index])
                    index += 1
                }
            } else {
                index = savedIndex
            }
        }

        // Reject malformed adjacent decimal points like `1.2.3`
        if index < chars.count && chars[index] == "." {
            return nil
        }

        return Double(buffer)
    }

    private func isThousandsCommaGroup(at commaIndex: Int, precedingDigits: Int, alreadyHasThousands: Bool) -> Bool {
        if !alreadyHasThousands && precedingDigits > 3 {
            return false
        }
        guard commaIndex + 3 < chars.count else { return false }
        guard chars[commaIndex + 1].isASCIIDigit,
              chars[commaIndex + 2].isASCIIDigit,
              chars[commaIndex + 3].isASCIIDigit
        else {
            return false
        }
        let afterGroupIndex = commaIndex + 4
        if afterGroupIndex < chars.count && chars[afterGroupIndex].isASCIIDigit {
            return false
        }
        return true
    }

    private mutating func readIdentifier() -> String {
        var ident = ""
        while index < chars.count {
            let ch = chars[index]
            if ch.isIdentifierContinue {
                ident.append(ch)
                index += 1
            } else {
                break
            }
        }
        return ident.lowercased()
    }

    private func peekNext() -> Character? {
        let nextIndex = index + 1
        return nextIndex < chars.count ? chars[nextIndex] : nil
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        self >= "0" && self <= "9"
    }

    var isIdentifierStart: Bool {
        isLetter || self == "\u{03C0}" || self == "\u{03C4}" // π, τ
    }

    var isIdentifierContinue: Bool {
        isIdentifierStart || isASCIIDigit
    }
}

// MARK: - Parser

private struct EvalValue {
    let value: Double
    let isPercentage: Bool
}

private struct Parser {
    private let tokens: [Token]
    private let maxDepth: Int
    private var position: Int = 0
    private var depth: Int = 0
    private(set) var hasOperation: Bool = false

    private static let constants: [String: Double] = [
        "pi": Double.pi,
        "\u{03C0}": Double.pi,
        "tau": Double.pi * 2.0,
        "\u{03C4}": Double.pi * 2.0,
        "e": M_E
    ]

    private static let functionNames: Set<String> = [
        "sqrt", "cbrt", "abs",
        "sin", "cos", "tan", "asin", "acos", "atan",
        "log", "log10", "log2", "ln", "exp",
        "floor", "ceil", "round",
        "pow", "min", "max"
    ]

    static func isFunctionName(_ name: String) -> Bool {
        functionNames.contains(name)
    }

    init(tokens: [Token], maxDepth: Int) {
        self.tokens = tokens
        self.maxDepth = maxDepth
    }

    private var currentToken: Token? {
        position < tokens.count ? tokens[position] : nil
    }

    private func peekToken(offset: Int = 1) -> Token? {
        let target = position + offset
        return target < tokens.count ? tokens[target] : nil
    }

    mutating func parse() -> EvalValue? {
        guard let result = parseAdditive(), position == tokens.count else {
            return nil
        }
        return result
    }

    private mutating func parseAdditive() -> EvalValue? {
        guard var lhs = parseMultiplicative() else { return nil }

        while let token = currentToken {
            switch token {
            case .plus:
                position += 1
                guard let rhs = parseMultiplicative() else { return nil }
                hasOperation = true
                if !lhs.isPercentage && rhs.isPercentage {
                    lhs = EvalValue(value: lhs.value + lhs.value * rhs.value, isPercentage: false)
                } else {
                    lhs = EvalValue(
                        value: lhs.value + rhs.value,
                        isPercentage: lhs.isPercentage && rhs.isPercentage
                    )
                }
            case .minus:
                position += 1
                guard let rhs = parseMultiplicative() else { return nil }
                hasOperation = true
                if !lhs.isPercentage && rhs.isPercentage {
                    lhs = EvalValue(value: lhs.value - lhs.value * rhs.value, isPercentage: false)
                } else {
                    lhs = EvalValue(
                        value: lhs.value - rhs.value,
                        isPercentage: lhs.isPercentage && rhs.isPercentage
                    )
                }
            default:
                return lhs
            }
        }

        return lhs
    }

    private mutating func parseMultiplicative() -> EvalValue? {
        guard var lhs = parseUnary() else { return nil }

        while let token = currentToken {
            switch token {
            case .multiply:
                position += 1
                guard let rhs = parseUnary() else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value * rhs.value, isPercentage: false)
            case .divide:
                position += 1
                guard let rhs = parseUnary(), rhs.value != 0 else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value / rhs.value, isPercentage: false)
            case .percent:
                // Binary modulo (postfix `%` was already consumed in `parsePostfix` when appropriate)
                position += 1
                guard let rhs = parseUnary(), rhs.value != 0 else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value.truncatingRemainder(dividingBy: rhs.value), isPercentage: false)
            case .identifier("mod"):
                position += 1
                guard let rhs = parseUnary(), rhs.value != 0 else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value.truncatingRemainder(dividingBy: rhs.value), isPercentage: false)
            case .identifier("x"):
                position += 1
                guard let rhs = parseUnary() else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value * rhs.value, isPercentage: false)
            case .identifier("of") where lhs.isPercentage:
                position += 1
                guard let rhs = parseUnary() else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value * rhs.value, isPercentage: false)
            case .leftParen:
                // Implicit multiplication: `2(3+4)`, `(1+2)(3+4)`
                guard let rhs = parsePower() else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value * rhs.value, isPercentage: false)
            case .identifier(let name) where Self.isValueIdentifier(name):
                // Implicit multiplication: `2pi`, `3sqrt(9)`
                guard let rhs = parsePower() else { return nil }
                hasOperation = true
                lhs = EvalValue(value: lhs.value * rhs.value, isPercentage: false)
            default:
                return lhs
            }
        }

        return lhs
    }

    private mutating func parseUnary() -> EvalValue? {
        guard let token = currentToken else { return nil }
        switch token {
        case .plus:
            position += 1
            guard depth < maxDepth else { return nil }
            depth += 1
            defer { depth -= 1 }
            guard let operand = parseUnary() else { return nil }
            return EvalValue(value: operand.value, isPercentage: operand.isPercentage)
        case .minus:
            position += 1
            guard depth < maxDepth else { return nil }
            depth += 1
            defer { depth -= 1 }
            guard let operand = parseUnary() else { return nil }
            return EvalValue(value: -operand.value, isPercentage: operand.isPercentage)
        default:
            return parsePower()
        }
    }

    private mutating func parsePower() -> EvalValue? {
        guard let base = parsePostfix() else { return nil }

        if currentToken == .power {
            position += 1
            guard depth < maxDepth else { return nil }
            depth += 1
            defer { depth -= 1 }
            guard let exponent = parseUnary() else { return nil }
            hasOperation = true
            let result = Foundation.pow(base.value, exponent.value)
            guard result.isFinite else { return nil }
            return EvalValue(value: result, isPercentage: false)
        }

        return base
    }

    private mutating func parsePostfix() -> EvalValue? {
        guard var current = parsePrimary() else { return nil }

        while let token = currentToken {
            switch token {
            case .percent:
                if isBinaryModuloRHS(peekToken()) {
                    return current
                }
                position += 1
                hasOperation = true
                current = EvalValue(value: current.value / 100.0, isPercentage: true)
            case .factorial:
                position += 1
                guard let fact = factorial(of: current.value) else { return nil }
                hasOperation = true
                current = EvalValue(value: fact, isPercentage: false)
            default:
                return current
            }
        }

        return current
    }

    private mutating func parsePrimary() -> EvalValue? {
        guard let token = currentToken else { return nil }

        switch token {
        case .number(let num):
            position += 1
            return EvalValue(value: num, isPercentage: false)

        case .identifier(let name):
            if Self.functionNames.contains(name), peekToken() == .leftParen {
                return parseFunctionCall(name: name)
            }
            if let constant = Self.constants[name] {
                position += 1
                return EvalValue(value: constant, isPercentage: false)
            }
            return nil

        case .leftParen:
            guard depth < maxDepth else { return nil }
            depth += 1
            defer { depth -= 1 }
            position += 1
            guard let inner = parseAdditive(), currentToken == .rightParen else {
                return nil
            }
            position += 1
            return EvalValue(value: inner.value, isPercentage: false)

        default:
            return nil
        }
    }

    private mutating func parseFunctionCall(name: String) -> EvalValue? {
        guard depth < maxDepth else { return nil }
        depth += 1
        defer { depth -= 1 }

        position += 2 // consume function name and '('

        var args: [Double] = []
        guard let firstArg = parseAdditive() else { return nil }
        args.append(firstArg.value)

        while currentToken == .comma {
            position += 1
            guard let nextArg = parseAdditive() else { return nil }
            args.append(nextArg.value)
        }

        guard currentToken == .rightParen else { return nil }
        position += 1

        guard let value = evaluateFunction(name: name, args: args), value.isFinite else {
            return nil
        }

        hasOperation = true
        return EvalValue(value: value, isPercentage: false)
    }

    private func evaluateFunction(name: String, args: [Double]) -> Double? {
        switch name {
        case "sqrt":
            guard args.count == 1, args[0] >= 0 else { return nil }
            return Foundation.sqrt(args[0])
        case "cbrt":
            guard args.count == 1 else { return nil }
            return Foundation.cbrt(args[0])
        case "abs":
            guard args.count == 1 else { return nil }
            return Swift.abs(args[0])
        case "sin":
            guard args.count == 1 else { return nil }
            return Foundation.sin(args[0])
        case "cos":
            guard args.count == 1 else { return nil }
            return Foundation.cos(args[0])
        case "tan":
            guard args.count == 1 else { return nil }
            return Foundation.tan(args[0])
        case "asin":
            guard args.count == 1, args[0] >= -1, args[0] <= 1 else { return nil }
            return Foundation.asin(args[0])
        case "acos":
            guard args.count == 1, args[0] >= -1, args[0] <= 1 else { return nil }
            return Foundation.acos(args[0])
        case "atan":
            guard args.count == 1 else { return nil }
            return Foundation.atan(args[0])
        case "log", "log10":
            guard args.count == 1, args[0] > 0 else { return nil }
            return Foundation.log10(args[0])
        case "log2":
            guard args.count == 1, args[0] > 0 else { return nil }
            return Foundation.log2(args[0])
        case "ln":
            guard args.count == 1, args[0] > 0 else { return nil }
            return Foundation.log(args[0])
        case "exp":
            guard args.count == 1 else { return nil }
            return Foundation.exp(args[0])
        case "floor":
            guard args.count == 1 else { return nil }
            return Foundation.floor(args[0])
        case "ceil":
            guard args.count == 1 else { return nil }
            return Foundation.ceil(args[0])
        case "round":
            guard args.count == 1 else { return nil }
            return args[0].rounded()
        case "pow":
            guard args.count == 2 else { return nil }
            return Foundation.pow(args[0], args[1])
        case "min":
            guard !args.isEmpty else { return nil }
            return args.min()
        case "max":
            guard !args.isEmpty else { return nil }
            return args.max()
        default:
            return nil
        }
    }

    private func factorial(of value: Double) -> Double? {
        guard value >= 0, value <= 170, value.rounded() == value else { return nil }
        let n = Int(value)
        if n <= 1 { return 1 }
        var acc = 1.0
        for i in 2...n {
            acc *= Double(i)
        }
        return acc.isFinite ? acc : nil
    }

    private func isBinaryModuloRHS(_ next: Token?) -> Bool {
        guard let next else { return false }
        switch next {
        case .number, .leftParen:
            return true
        case .identifier(let name):
            return Self.isValueIdentifier(name)
        default:
            return false
        }
    }

    private static func isValueIdentifier(_ name: String) -> Bool {
        constants[name] != nil || functionNames.contains(name)
    }
}
