// Foundation provides pow and friends.
import Foundation

/// Evaluates simple arithmetic typed as text (CLIP-07): `+ - * / % ^`, parentheses, unary minus,
/// `×` and `÷`, decimal numbers and a few functions and constants.
///
/// A hand-written parser on purpose: `NSExpression` can call arbitrary methods and crash on input it
/// doesn't like, and copied text is untrusted.
struct MathEvaluator {
    /// Longest expression evaluated, in characters.
    static let maxLength = 200

    /// The characters of the expression.
    private let characters: [Character]
    /// The read position.
    private var position = 0

    /// Prepares an expression.
    /// - Parameter text: The expression.
    private init(_ text: String) {
        // Keep the characters.
        characters = Array(text)
    }

    /// The value of `text`, or nil when it isn't an arithmetic expression with at least one operator.
    /// - Parameter text: The text.
    static func evaluate(_ text: String) -> Double? {
        // Trim and drop a trailing "=".
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // "2+2=" is a common way to write it.
        if trimmed.hasSuffix("=") { trimmed.removeLast() }
        // Size and content limits.
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
        // A lone number isn't a calculation.
        guard trimmed.contains(where: { "+-*/%^×÷(".contains($0) }) || trimmed.contains("sqrt") else { return nil }
        // Something with a digit.
        guard trimmed.contains(where: \.isNumber) else { return nil }
        // Phone numbers and dates look like subtraction; skip them.
        guard !looksLikeNumberGroup(trimmed) else { return nil }
        // Parse.
        var parser = MathEvaluator(trimmed)
        // The whole input must be one expression.
        guard let value = parser.parseExpression(), parser.atEnd, value.isFinite else { return nil }
        // Done.
        return value
    }

    /// Formats a result without a trailing ".0" and with at most ten significant decimals.
    /// - Parameter value: The value.
    static func format(_ value: Double) -> String {
        // Whole numbers print without decimals.
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        // Otherwise a compact decimal.
        return String(format: "%.10g", value)
    }

    /// True for text like `555-1234`, `2024-05-01` or `12/05/2024`: digit groups joined by one kind
    /// of separator and nothing else.
    /// - Parameter text: The text.
    private static func looksLikeNumberGroup(_ text: String) -> Bool {
        // Only digits, dashes, slashes, dots and spaces.
        guard text.allSatisfy({ $0.isNumber || "-/. ".contains($0) }) else { return false }
        // Groups separated by dashes or slashes.
        let groups = text.split(whereSeparator: { $0 == "-" || $0 == "/" })
        // Three or more groups: dates and long phone numbers.
        if groups.count >= 3 { return true }
        // A leading zero: area codes, IDs.
        if groups.first?.hasPrefix("0") == true { return true }
        // Two long digit groups joined by a bare dash: 555-1234.
        let isBareDash = text.contains("-") && !text.contains(" ") && !text.contains("/")
        // Both groups at least three digits.
        return isBareDash && groups.count == 2 && groups.allSatisfy { $0.count >= 3 }
    }

    /// True when every character has been read (ignoring trailing spaces).
    private var atEnd: Bool {
        // Copy the position.
        var index = position
        // Skip spaces.
        while index < characters.count, characters[index] == " " { index += 1 }
        // At the end?
        return index == characters.count
    }

    /// Skips spaces and returns the next character without consuming it.
    private mutating func peek() -> Character? {
        // Skip spaces.
        while position < characters.count, characters[position] == " " { position += 1 }
        // The next character, if any.
        return position < characters.count ? characters[position] : nil
    }

    /// expression := term (('+' | '-') term)*
    private mutating func parseExpression() -> Double? {
        // First term.
        guard var value = parseTerm() else { return nil }
        // More terms.
        while let next = peek(), next == "+" || next == "-" {
            // Consume the operator.
            position += 1
            // The right-hand term.
            guard let rhs = parseTerm() else { return nil }
            // Apply.
            value = next == "+" ? value + rhs : value - rhs
        }
        // Done.
        return value
    }

    /// term := power (('*' | '/' | '%' | '×' | '÷') power)*
    private mutating func parseTerm() -> Double? {
        // First factor.
        guard var value = parsePower() else { return nil }
        // More factors.
        while let next = peek(), "*/%×÷".contains(next) {
            // Consume the operator.
            position += 1
            // The right-hand factor.
            guard let rhs = parsePower() else { return nil }
            // Apply.
            switch next {
            // Multiplication.
            case "*", "×": value *= rhs
            // Remainder.
            case "%": value = value.truncatingRemainder(dividingBy: rhs)
            // Division.
            default: value /= rhs
            }
        }
        // Done.
        return value
    }

    /// power := unary ('^' power)?   (right-associative)
    private mutating func parsePower() -> Double? {
        // The base.
        guard let base = parseUnary() else { return nil }
        // An exponent?
        guard peek() == "^" else { return base }
        // Consume it.
        position += 1
        // The exponent (right-associative).
        guard let exponent = parsePower() else { return nil }
        // Apply.
        return pow(base, exponent)
    }

    /// unary := '-' unary | '+' unary | primary
    private mutating func parseUnary() -> Double? {
        // Sign?
        if let next = peek(), next == "-" || next == "+" {
            // Consume it.
            position += 1
            // The operand.
            guard let value = parseUnary() else { return nil }
            // Apply.
            return next == "-" ? -value : value
        }
        // A primary.
        return parsePrimary()
    }

    /// primary := number | '(' expression ')' | function '(' expression ')' | constant
    private mutating func parsePrimary() -> Double? {
        // What's next.
        guard let next = peek() else { return nil }
        // Parenthesized.
        if next == "(" {
            // Consume "(".
            position += 1
            // Inner expression.
            guard let value = parseExpression(), peek() == ")" else { return nil }
            // Consume ")".
            position += 1
            // Done.
            return value
        }
        // A name: function or constant.
        if next.isLetter {
            // Read the name.
            var name = ""
            // Letters only.
            while position < characters.count, characters[position].isLetter {
                // Append and advance.
                name.append(characters[position])
                // Next.
                position += 1
            }
            // Constants.
            switch name.lowercased() {
            // Pi.
            case "pi", "π": return .pi
            // Euler's number.
            case "e": return M_E
            // Not a constant: maybe a function.
            default: break
            }
            // The function, if known.
            let functions: [String: (Double) -> Double] = [
                // Square root.
                "sqrt": { $0.squareRoot() },
                // Trig in radians.
                "sin": sin, "cos": cos, "tan": tan,
                // Logarithms.
                "ln": log, "log": log10,
                // Absolute value.
                "abs": { abs($0) },
                // Rounding.
                "round": { $0.rounded() }, "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) },
            ]
            // Unknown name.
            guard let function = functions[name.lowercased()], peek() == "(" else { return nil }
            // Consume "(".
            position += 1
            // Argument.
            guard let argument = parseExpression(), peek() == ")" else { return nil }
            // Consume ")".
            position += 1
            // Apply.
            return function(argument)
        }
        // A number.
        return parseNumber()
    }

    /// number := digits ('.' digits)?   (commas between digit groups are ignored: 1,000)
    private mutating func parseNumber() -> Double? {
        // Collected digits.
        var text = ""
        // Read digits, one dot and thousands commas.
        while position < characters.count {
            // The character.
            let character = characters[position]
            // Digits and the decimal point.
            if character.isNumber || character == "." {
                // Keep.
                text.append(character)
            } else if character == ",", !text.isEmpty, position + 1 < characters.count,
                characters[position + 1].isNumber
            {
                // A thousands separator: skip.
            } else {
                // End of number.
                break
            }
            // Advance.
            position += 1
        }
        // Must be a valid number.
        return text.isEmpty ? nil : Double(text)
    }
}
