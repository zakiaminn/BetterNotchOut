// Foundation provides the math functions and Double parsing.
import Foundation

/// Why an expression has no value, in words the tab can show (HOME-08).
enum CalculatorError: Error, Equatable, Sendable {
    /// Nothing was typed.
    case empty
    /// A character the calculator doesn't know, such as "$" or ",".
    case unexpectedCharacter(String)
    /// The expression stops where something more was needed, as in "2 +".
    case unexpectedEnd
    /// Something in the wrong place, as in "2 3" or "* 4".
    case unexpectedToken(String)
    /// A name that isn't a function or constant, as in "foo(2)".
    case unknownName(String)
    /// A function name without "(" after it, as in "sqrt 4".
    case missingArgument(String)
    /// An opening parenthesis that never closes.
    case missingClosingParenthesis
    /// "of" after something that isn't a percentage, as in "3 of 4".
    case ofNeedsPercent
    /// A division by zero.
    case divisionByZero
    /// `ans` was used before anything was worked out.
    case noPreviousResult
    /// A result that isn't a real number, such as the square root of −1.
    case undefined
    /// A result too large to hold.
    case tooLarge

    /// A short sentence for the tab.
    var message: String {
        // One sentence per case.
        switch self {
        // Nothing typed.
        case .empty: String(localized: "Type a sum.", bundle: .module)
        // A stray character.
        case .unexpectedCharacter(let text):
            String(localized: "“\(text)” isn't something the calculator understands.", bundle: .module)
        // Cut short.
        case .unexpectedEnd: String(localized: "The sum isn't finished.", bundle: .module)
        // Out of place.
        case .unexpectedToken(let text): String(localized: "“\(text)” is in the wrong place.", bundle: .module)
        // Unknown name.
        case .unknownName(let name): String(localized: "There's no function called “\(name)”.", bundle: .module)
        // A function without parentheses.
        case .missingArgument(let name):
            String(localized: "Put what “\(name)” applies to in parentheses.", bundle: .module)
        // Unclosed parenthesis.
        case .missingClosingParenthesis: String(localized: "A parenthesis is never closed.", bundle: .module)
        // "of" without a percentage.
        case .ofNeedsPercent:
            String(localized: "Use “of” after a percentage, as in \("10% of 200").", bundle: .module)
        // Division by zero.
        case .divisionByZero: String(localized: "You can't divide by zero.", bundle: .module)
        // `ans` with no history.
        case .noPreviousResult: String(localized: "There's no previous result for “ans” yet.", bundle: .module)
        // Not a real number.
        case .undefined: String(localized: "The result isn't a real number.", bundle: .module)
        // Overflow.
        case .tooLarge: String(localized: "The result is too large.", bundle: .module)
        }
    }
}

/// Whether trigonometry works in degrees or radians.
enum CalculatorAngleUnit: String, CaseIterable, Sendable {
    /// A full turn is 360.
    case degrees
    /// A full turn is 2π.
    case radians
}

/// One piece of a typed expression.
enum CalculatorToken: Equatable, Sendable {
    /// A number, already converted.
    case number(Double)
    /// A function or constant name, lowercased.
    case name(String)
    /// Addition.
    case plus
    /// Subtraction or negation.
    case minus
    /// Multiplication (`*`, `×`, `x`).
    case times
    /// Division (`/`, `÷`).
    case divide
    /// Exponentiation (`^`, `**`).
    case power
    /// A percentage sign.
    case percent
    /// The word "of", as in "10% of 200".
    case of
    /// An opening parenthesis.
    case openParenthesis
    /// A closing parenthesis.
    case closeParenthesis

    /// How the token reads in an error message.
    var text: String {
        // One spelling per token.
        switch self {
        // The number as Swift prints it.
        case .number(let value): "\(value)"
        // The name as typed (lowercased).
        case .name(let name): name
        // Plus.
        case .plus: "+"
        // Minus.
        case .minus: "−"
        // Times.
        case .times: "×"
        // Divide.
        case .divide: "÷"
        // Power.
        case .power: "^"
        // Percent.
        case .percent: "%"
        // Of.
        case .of: "of"
        // Opening parenthesis.
        case .openParenthesis: "("
        // Closing parenthesis.
        case .closeParenthesis: ")"
        }
    }
}

/// The functions the calculator knows; each takes one argument in parentheses.
enum CalculatorFunction: String, CaseIterable, Sendable {
    /// Square root.
    case sqrt
    /// Sine.
    case sin
    /// Cosine.
    case cos
    /// Tangent.
    case tan
    /// Inverse sine.
    case asin
    /// Inverse cosine.
    case acos
    /// Inverse tangent.
    case atan
    /// Base-10 logarithm.
    case log
    /// Natural logarithm.
    case ln
    /// Absolute value.
    case abs
    /// Nearest whole number, halves away from zero.
    case round
    /// Next whole number down.
    case floor
    /// Next whole number up.
    case ceil
}

/// A binary operator in the expression tree.
enum CalculatorOperator: Sendable {
    /// Addition.
    case add
    /// Subtraction.
    case subtract
    /// Multiplication.
    case multiply
    /// Division.
    case divide
    /// Exponentiation.
    case power
}

/// A parsed expression, before it's worked out.
indirect enum CalculatorNode: Equatable, Sendable {
    /// A literal number or constant.
    case number(Double)
    /// `ans`: the previous result.
    case previousResult
    /// Unary minus.
    case negate(CalculatorNode)
    /// A percentage: the value divided by 100.
    case percent(CalculatorNode)
    /// Two operands joined by an operator.
    case binary(CalculatorOperator, CalculatorNode, CalculatorNode)
    /// A function applied to one argument.
    case function(CalculatorFunction, CalculatorNode)
}

/// Turns text into tokens.
enum CalculatorTokenizer {
    /// Splits an expression into tokens, skipping spaces.
    /// - Parameter text: What the user typed.
    static func tokenize(_ text: String) throws(CalculatorError) -> [CalculatorToken] {
        // The characters, indexable.
        let characters = Array(text)
        // Tokens so far.
        var tokens: [CalculatorToken] = []
        // Where reading is.
        var index = 0
        // Until the end.
        while index < characters.count {
            // The character here.
            let character = characters[index]
            // Spaces separate tokens and are otherwise ignored.
            if character.isWhitespace {
                // Skip it.
                index += 1
                // Next character.
                continue
            }
            // A digit or a decimal point starts a number.
            if character.isASCIIDigit || character == "." {
                // Read the whole number.
                let (value, end) = try readNumber(characters, from: index)
                // Keep it.
                tokens.append(.number(value))
                // Continue after it.
                index = end
                // Next token.
                continue
            }
            // A letter starts a name.
            if character.isLetter {
                // Where the name ends.
                var end = index
                // Letters only, so "2pi" splits into a number and a name.
                while end < characters.count, characters[end].isLetter { end += 1 }
                // The name, lowercased so "PI" and "Sin" work.
                let name = String(characters[index..<end]).lowercased()
                // Continue after it.
                index = end
                // Words that are operators, and the Greek pi.
                switch name {
                // "2 x 3" multiplies.
                case "x": tokens.append(.times)
                // "10% of 200".
                case "of": tokens.append(.of)
                // π is pi.
                case "π": tokens.append(.name("pi"))
                // Anything else is a function or constant, checked by the parser.
                default: tokens.append(.name(name))
                }
                // Next token.
                continue
            }
            // Single-character tokens.
            switch character {
            // Plus.
            case "+": tokens.append(.plus)
            // Hyphen, minus sign and en dash all subtract.
            case "-", "−", "–": tokens.append(.minus)
            // "**" is a power, a single "*" multiplies.
            case "*":
                // Look at the next character.
                if index + 1 < characters.count, characters[index + 1] == "*" {
                    // A power; skip the second star too.
                    tokens.append(.power)
                    // Past the first star; the shared step below passes the second.
                    index += 1
                } else {
                    // A multiplication.
                    tokens.append(.times)
                }
            // The other multiplication signs.
            case "×", "·", "⋅": tokens.append(.times)
            // Division signs.
            case "/", "÷", "∕": tokens.append(.divide)
            // Power.
            case "^": tokens.append(.power)
            // Percent.
            case "%": tokens.append(.percent)
            // Opening parenthesis.
            case "(": tokens.append(.openParenthesis)
            // Closing parenthesis.
            case ")": tokens.append(.closeParenthesis)
            // The root sign is the square root.
            case "√": tokens.append(.name("sqrt"))
            // Anything else is unknown.
            default: throw .unexpectedCharacter(String(character))
            }
            // Past the character.
            index += 1
        }
        // Every token.
        return tokens
    }

    /// Reads a number such as "12", "0.5", ".5", "3." or "1.5e-3".
    /// - Parameters:
    ///   - characters: The expression.
    ///   - start: Where the number starts.
    /// - Returns: The value and the index just after it.
    private static func readNumber(
        _ characters: [Character], from start: Int
    ) throws(CalculatorError) -> (Double, Int) {
        // Where reading is.
        var end = start
        // Whether a decimal point was seen.
        var sawPoint = false
        // Digits and at most one point.
        while end < characters.count {
            // The character here.
            let character = characters[end]
            // Digits always continue the number.
            if character.isASCIIDigit {
                // Take it.
                end += 1
            } else if character == ".", !sawPoint {
                // The first point continues it.
                sawPoint = true
                // Take it.
                end += 1
            } else {
                // Anything else ends the mantissa.
                break
            }
        }
        // An exponent: "e" or "E", an optional sign, then at least one digit; "2e" stays 2 × e.
        if end < characters.count, characters[end] == "e" || characters[end] == "E" {
            // Just past the "e".
            var digitStart = end + 1
            // Skip an optional sign.
            if digitStart < characters.count, characters[digitStart] == "+" || characters[digitStart] == "-" {
                // Past the sign.
                digitStart += 1
            }
            // Only a digit makes it an exponent.
            if digitStart < characters.count, characters[digitStart].isASCIIDigit {
                // Where the exponent's digits end.
                var exponentEnd = digitStart
                // Take every digit.
                while exponentEnd < characters.count, characters[exponentEnd].isASCIIDigit { exponentEnd += 1 }
                // The number now includes its exponent.
                end = exponentEnd
            }
        }
        // The text of the number.
        let text = String(characters[start..<end])
        // A lone "." isn't a number.
        guard let value = Double(text) else { throw .unexpectedCharacter(text) }
        // The value and where to carry on.
        return (value, end)
    }
}

/// A recursive-descent parser for calculator expressions (HOME-08).
///
/// Grammar, loosest first:
///
///     expression := term (("+" | "−") term)*
///     term       := unary (("×" | "÷") unary | "of" unary | implicit unary)*
///     unary      := ("−" | "+") unary | power
///     power      := postfix ("^" unary)?          right-associative, so 2^3^2 = 2^9
///     postfix    := primary "%"*
///     primary    := number | constant | "ans" | function "(" expression ")" | "(" expression ")"
///
/// Unary minus binds looser than "^", so −2^2 = −4, as written in maths. A name or "(" right after
/// an operand multiplies ("2pi", "3(4 + 1)").
struct CalculatorParser {
    /// The tokens to read.
    private let tokens: [CalculatorToken]
    /// The index of the next token.
    private var position = 0

    /// Parses an expression.
    /// - Parameter text: What the user typed.
    static func parse(_ text: String) throws(CalculatorError) -> CalculatorNode {
        // Split into tokens first.
        let tokens = try CalculatorTokenizer.tokenize(text)
        // Nothing typed is its own error.
        guard !tokens.isEmpty else { throw .empty }
        // A parser over them.
        var parser = CalculatorParser(tokens: tokens)
        // The whole expression.
        let node = try parser.parseExpression()
        // Leftovers mean something was out of place, such as a stray ")".
        if let extra = parser.peek { throw .unexpectedToken(extra.text) }
        // The tree.
        return node
    }

    /// Creates a parser.
    /// - Parameter tokens: The tokens to read.
    private init(tokens: [CalculatorToken]) {
        // Keep them.
        self.tokens = tokens
    }

    /// The next token, or nil at the end.
    private var peek: CalculatorToken? {
        // Nil past the end.
        position < tokens.count ? tokens[position] : nil
    }

    /// Moves past the next token.
    private mutating func advance() {
        // One step.
        position += 1
    }

    /// expression := term (("+" | "−") term)*
    private mutating func parseExpression() throws(CalculatorError) -> CalculatorNode {
        // The first term.
        var left = try parseTerm()
        // Then any number of additions and subtractions, left to right.
        while let token = peek, token == .plus || token == .minus {
            // Past the operator.
            advance()
            // The next term.
            let right = try parseTerm()
            // Join them.
            left = .binary(token == .plus ? .add : .subtract, left, right)
        }
        // The sum.
        return left
    }

    /// term := unary (("×" | "÷") unary | "of" unary | implicit unary)*
    private mutating func parseTerm() throws(CalculatorError) -> CalculatorNode {
        // The first factor.
        var left = try parseUnary()
        // Then any number of products, left to right.
        while let token = peek {
            // Which kind of product, if any.
            switch token {
            // Multiplication.
            case .times:
                // Past the sign.
                advance()
                // Multiply by the next factor.
                left = .binary(.multiply, left, try parseUnary())
            // Division.
            case .divide:
                // Past the sign.
                advance()
                // Divide by the next factor.
                left = .binary(.divide, left, try parseUnary())
            // "10% of 200" takes that share of what follows.
            case .of:
                // Only after a percentage.
                guard Self.isPercent(left) else { throw .ofNeedsPercent }
                // Past the word.
                advance()
                // The percentage's value is already a fraction, so a product does it.
                left = .binary(.multiply, left, try parseUnary())
            // A name or parenthesis right after an operand multiplies: "2pi", "3(4 + 1)".
            case .name, .openParenthesis:
                // Multiply by the next factor.
                left = .binary(.multiply, left, try parseUnary())
            // Anything else ends the term.
            default:
                // The product.
                return left
            }
        }
        // The product, at the end of the input.
        return left
    }

    /// unary := ("−" | "+") unary | power
    private mutating func parseUnary() throws(CalculatorError) -> CalculatorNode {
        // A sign in front.
        switch peek {
        // Negation applies to everything that follows, including powers.
        case .minus:
            // Past the sign.
            advance()
            // Negate the rest.
            return .negate(try parseUnary())
        // A plus sign changes nothing.
        case .plus:
            // Past the sign.
            advance()
            // The rest as is.
            return try parseUnary()
        // No sign.
        default:
            // A power or anything tighter.
            return try parsePower()
        }
    }

    /// power := postfix ("^" unary)?
    private mutating func parsePower() throws(CalculatorError) -> CalculatorNode {
        // The base.
        let base = try parsePostfix()
        // No caret: just the base.
        guard peek == .power else { return base }
        // Past the caret.
        advance()
        // The exponent may carry its own sign and power, which makes "^" right-associative.
        return .binary(.power, base, try parseUnary())
    }

    /// postfix := primary "%"*
    private mutating func parsePostfix() throws(CalculatorError) -> CalculatorNode {
        // The operand.
        var node = try parsePrimary()
        // Each percent sign divides by 100.
        while peek == .percent {
            // Past the sign.
            advance()
            // Wrap it.
            node = .percent(node)
        }
        // The operand with its percent signs.
        return node
    }

    /// primary := number | constant | "ans" | function "(" expression ")" | "(" expression ")"
    private mutating func parsePrimary() throws(CalculatorError) -> CalculatorNode {
        // Something must follow.
        guard let token = peek else { throw .unexpectedEnd }
        // Past it, whatever it is.
        advance()
        // What it starts.
        switch token {
        // A literal.
        case .number(let value):
            // As is.
            return .number(value)
        // A constant, `ans` or a function.
        case .name(let name):
            // Constants and the previous result first.
            switch name {
            // π.
            case "pi": return .number(Double.pi)
            // Euler's number.
            case "e": return .number(M_E)
            // The previous result.
            case "ans": return .previousResult
            // Otherwise it must be a function.
            default: break
            }
            // A known function.
            guard let function = CalculatorFunction(rawValue: name) else { throw .unknownName(name) }
            // Its argument must be in parentheses.
            guard peek == .openParenthesis else { throw .missingArgument(name) }
            // Past the "(".
            advance()
            // The argument.
            let argument = try parseExpression()
            // The ")".
            try expectClosingParenthesis()
            // The call.
            return .function(function, argument)
        // A group.
        case .openParenthesis:
            // What's inside.
            let inner = try parseExpression()
            // The ")".
            try expectClosingParenthesis()
            // The group itself; a bracketed percentage stays a percentage, so 200 + (10%) is 220.
            return inner
        // Anything else can't start an operand.
        default:
            // Name it.
            throw .unexpectedToken(token.text)
        }
    }

    /// Moves past a ")" or reports a missing one.
    private mutating func expectClosingParenthesis() throws(CalculatorError) {
        // It must be there.
        guard peek == .closeParenthesis else { throw .missingClosingParenthesis }
        // Past it.
        advance()
    }

    /// Whether a node is a percentage (or a negated one), which changes what + and − mean.
    /// - Parameter node: The node.
    static func isPercent(_ node: CalculatorNode) -> Bool {
        // Look through one negation.
        switch node {
        // A percentage.
        case .percent: true
        // A negated percentage.
        case .negate(let inner): isPercent(inner)
        // Anything else.
        default: false
        }
    }
}

/// Works out parsed expressions.
struct CalculatorEvaluator {
    /// Degrees or radians for trigonometry.
    let angleUnit: CalculatorAngleUnit
    /// The value of `ans`, or nil before the first result.
    let previousResult: Double?

    /// Parses and works out an expression.
    /// - Parameters:
    ///   - text: What the user typed.
    ///   - angleUnit: Degrees or radians.
    ///   - previousResult: The value of `ans`.
    static func evaluate(
        _ text: String, angleUnit: CalculatorAngleUnit = .degrees, previousResult: Double? = nil
    ) throws(CalculatorError) -> Double {
        // Parse first.
        let node = try CalculatorParser.parse(text)
        // Then work it out.
        let value = try CalculatorEvaluator(angleUnit: angleUnit, previousResult: previousResult).evaluate(node)
        // −0 reads as 0.
        return value == 0 ? 0 : value
    }

    /// Works out a node.
    /// - Parameter node: The node.
    func evaluate(_ node: CalculatorNode) throws(CalculatorError) -> Double {
        // One rule per kind of node.
        switch node {
        // A literal.
        case .number(let value):
            // As is.
            return value
        // `ans`.
        case .previousResult:
            // Only once there is one.
            guard let previousResult else { throw .noPreviousResult }
            // The value.
            return previousResult
        // Unary minus.
        case .negate(let inner):
            // Flip the sign.
            return -(try evaluate(inner))
        // A percentage on its own is a fraction: 50% is 0.5.
        case .percent(let inner):
            // Divide by 100.
            return try evaluate(inner) / 100
        // Two operands.
        case .binary(let operation, let left, let right):
            // Work out both sides first.
            let lhs = try evaluate(left)
            // The right side.
            let rhs = try evaluate(right)
            // Combine them.
            return try checked(combine(operation, lhs, rhs, rightIsPercent: CalculatorParser.isPercent(right)))
        // A function.
        case .function(let function, let argument):
            // Work out the argument, then apply the function.
            return try checked(apply(function, to: try evaluate(argument)))
        }
    }

    /// Applies a binary operator.
    /// - Parameters:
    ///   - operation: The operator.
    ///   - lhs: The left value.
    ///   - rhs: The right value.
    ///   - rightIsPercent: Whether the right operand was written as a percentage.
    private func combine(
        _ operation: CalculatorOperator, _ lhs: Double, _ rhs: Double, rightIsPercent: Bool
    ) throws(CalculatorError) -> Double {
        // One rule per operator.
        switch operation {
        // Like a pocket calculator, "200 + 10%" adds 10% of 200.
        case .add:
            // A share of the left side, or the plain sum.
            return rightIsPercent ? lhs + lhs * rhs : lhs + rhs
        // And "200 − 10%" takes 10% of 200 away.
        case .subtract:
            // A share of the left side, or the plain difference.
            return rightIsPercent ? lhs - lhs * rhs : lhs - rhs
        // A product; "200 × 10%" is 20 without a special rule.
        case .multiply:
            // Multiply.
            return lhs * rhs
        // A quotient.
        case .divide:
            // Refuse to divide by zero rather than show infinity.
            guard rhs != 0 else { throw .divisionByZero }
            // Divide.
            return lhs / rhs
        // A power.
        case .power:
            // Zero to a negative power is a division by zero.
            if lhs == 0, rhs < 0 { throw .divisionByZero }
            // Raise.
            return pow(lhs, rhs)
        }
    }

    /// Applies a function.
    /// - Parameters:
    ///   - function: The function.
    ///   - value: Its argument.
    private func apply(_ function: CalculatorFunction, to value: Double) throws(CalculatorError) -> Double {
        // Whether angles are in degrees.
        let degrees = angleUnit == .degrees
        // Turns a result in radians into the chosen unit.
        let angle: (Double) -> Double = { radians in degrees ? radians * 180 / Double.pi : radians }
        // One rule per function.
        switch function {
        // Square root, real numbers only.
        case .sqrt:
            // No root of a negative number.
            guard value >= 0 else { throw .undefined }
            // The root.
            return value.squareRoot()
        // In degrees, sinpi and friends are exact at multiples of 90°, so sin(180) is 0, not 1e-16.
        case .sin:
            // Sine.
            return degrees ? __sinpi(value / 180) : Foundation.sin(value)
        // Cosine.
        case .cos:
            // Exact at multiples of 90° too.
            return degrees ? __cospi(value / 180) : Foundation.cos(value)
        // Tangent; tan(90°) comes out infinite and is reported as undefined.
        case .tan:
            // Tangent.
            let result = degrees ? __tanpi(value / 180) : Foundation.tan(value)
            // Infinite means undefined here, not too large.
            guard result.isFinite else { throw .undefined }
            // The tangent.
            return result
        // Inverse sine, defined on −1…1.
        case .asin:
            // Outside the domain.
            guard (-1...1).contains(value) else { throw .undefined }
            // In the chosen unit.
            return angle(Foundation.asin(value))
        // Inverse cosine, defined on −1…1.
        case .acos:
            // Outside the domain.
            guard (-1...1).contains(value) else { throw .undefined }
            // In the chosen unit.
            return angle(Foundation.acos(value))
        // Inverse tangent, defined everywhere.
        case .atan:
            // In the chosen unit.
            return angle(Foundation.atan(value))
        // Base-10 logarithm of a positive number.
        case .log:
            // Positive numbers only.
            guard value > 0 else { throw .undefined }
            // The logarithm.
            return log10(value)
        // Natural logarithm of a positive number.
        case .ln:
            // Positive numbers only.
            guard value > 0 else { throw .undefined }
            // The logarithm.
            return Foundation.log(value)
        // Absolute value.
        case .abs:
            // Drop the sign.
            return Swift.abs(value)
        // Halves round away from zero, as taught at school: round(2.5) is 3.
        case .round:
            // Round.
            return value.rounded(.toNearestOrAwayFromZero)
        // Down.
        case .floor:
            // Round down.
            return value.rounded(.down)
        // Up.
        case .ceil:
            // Round up.
            return value.rounded(.up)
        }
    }

    /// Passes finite values and reports the rest.
    /// - Parameter value: A result.
    private func checked(_ value: Double) throws(CalculatorError) -> Double {
        // Not a number at all.
        if value.isNaN { throw .undefined }
        // Overflowed.
        if value.isInfinite { throw .tooLarge }
        // Fine.
        return value
    }
}

/// A digit test the tokenizer can trust.
extension Character {
    /// Whether this is one of 0–9 (not other scripts' digits, which Double can't read).
    fileprivate var isASCIIDigit: Bool {
        // ASCII digits only.
        isASCII && isNumber
    }
}
