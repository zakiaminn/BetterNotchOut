// Foundation provides UserDefaults and Locale.
import Foundation
// NotchKit provides the settings store and the feature context.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Calculator

/// Tests for the calculator (HOME-08): the parser, percentages, functions, formatting and history.
@MainActor
@Suite("Calculator")
struct CalculatorTests {
    /// Works out an expression in degrees with no previous result.
    /// - Parameters:
    ///   - text: The expression.
    ///   - unit: Degrees or radians.
    ///   - ans: The previous result.
    func value(_ text: String, _ unit: CalculatorAngleUnit = .degrees, ans: Double? = nil) throws -> Double {
        // Through the same entry point the tab uses.
        try CalculatorEvaluator.evaluate(text, angleUnit: unit, previousResult: ans)
    }

    /// The error an expression gives, or nil when it works.
    /// - Parameters:
    ///   - text: The expression.
    ///   - ans: The previous result.
    func failure(_ text: String, ans: Double? = nil) -> CalculatorError? {
        // Work it out.
        do {
            // A value means no error.
            _ = try CalculatorEvaluator.evaluate(text, previousResult: ans)
            // No error.
            return nil
        } catch {
            // The typed error.
            return error
        }
    }

    /// Whether two doubles agree to within a tiny tolerance.
    /// - Parameters:
    ///   - lhs: One value.
    ///   - rhs: The other.
    func close(_ lhs: Double, _ rhs: Double) -> Bool {
        // Relative tolerance for floating-point noise.
        Swift.abs(lhs - rhs) <= 1e-9 * max(1, Swift.abs(rhs))
    }

    /// A throwaway defaults domain, so tests never touch real settings.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "CalculatorTests.\(name).\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // A store over it.
        return SettingsStore(defaults: defaults)
    }

    /// Numbers in every written form.
    @Test func numbers() throws {
        // A whole number.
        #expect(try value("42") == 42)
        // A decimal.
        #expect(try value("3.25") == 3.25)
        // A leading point.
        #expect(try value(".5") == 0.5)
        // A trailing point.
        #expect(try value("2.") == 2)
        // Scientific notation.
        #expect(try value("1.5e3") == 1500)
        // A negative exponent.
        #expect(try value("2E-2") == 0.02)
        // A signed positive exponent.
        #expect(try value("1e+2") == 100)
        // Spaces anywhere.
        #expect(try value("  1 +   2 ") == 3)
    }

    /// × and ÷ before + and −, left to right within a level.
    @Test func precedence() throws {
        // Multiplication first.
        #expect(try value("2 + 3 * 4") == 14)
        // Then left to right.
        #expect(try value("10 - 4 - 3") == 3)
        // Division left to right.
        #expect(try value("100 / 10 / 2") == 5)
        // Mixed.
        #expect(try value("2 * 3 + 4 * 5") == 26)
        // Parentheses override.
        #expect(try value("(2 + 3) * 4") == 20)
        // Nested parentheses.
        #expect(try value("((1 + 2) * (3 + 4))") == 21)
        // Power before multiplication.
        #expect(try value("2 * 3 ^ 2") == 18)
        // Power before unary minus: −(2²).
        #expect(try value("-2^2") == -4)
        // A bracketed negative squares.
        #expect(try value("(-2)^2") == 4)
    }

    /// "^" groups from the right, and its exponent may be negative.
    @Test func powerIsRightAssociative() throws {
        // 2^(3^2), not (2^3)^2.
        #expect(try value("2^3^2") == 512)
        // A negative exponent.
        #expect(try value("2^-2") == 0.25)
        // "**" is a power too.
        #expect(try value("3**2") == 9)
        // A fractional exponent.
        #expect(close(try value("8^(1/3)"), 2))
        // Negative base and exponent.
        #expect(try value("-2^-2") == -0.25)
    }

    /// Every way of writing the four operators.
    @Test func operatorSpellings() throws {
        // The multiplication sign.
        #expect(try value("6 × 7") == 42)
        // A letter x.
        #expect(try value("6 x 7") == 42)
        // Without spaces.
        #expect(try value("6x7") == 42)
        // The division sign.
        #expect(try value("84 ÷ 2") == 42)
        // The minus sign.
        #expect(try value("50 − 8") == 42)
        // Unary minus twice.
        #expect(try value("5 - -3") == 8)
        // Unary plus.
        #expect(try value("+5") == 5)
        // A negative factor.
        #expect(try value("2 * -3") == -6)
    }

    /// A name or "(" after an operand multiplies.
    @Test func implicitMultiplication() throws {
        // Number then constant.
        #expect(close(try value("2pi"), 2 * Double.pi))
        // Number then parentheses.
        #expect(try value("3(4 + 1)") == 15)
        // Parentheses then parentheses.
        #expect(try value("(1 + 1)(2 + 2)") == 8)
        // Number then function.
        #expect(try value("2sqrt(9)") == 6)
        // Two numbers in a row are a mistake, not a product.
        #expect(failure("2 3") == .unexpectedToken("3.0"))
    }

    /// Percentages the way a pocket calculator reads them.
    @Test func percentages() throws {
        // On its own, a fraction.
        #expect(try value("50%") == 0.5)
        // Adding a percentage adds that share of the left side.
        #expect(try value("200 + 10%") == 220)
        // Subtracting takes that share away.
        #expect(try value("200 − 10%") == 180)
        // "of" takes a share.
        #expect(try value("10% of 200") == 20)
        // Multiplying by a percentage needs no special rule.
        #expect(try value("200 * 10%") == 20)
        // Dividing by one either.
        #expect(try value("200 / 10%") == 2000)
        // A share of a share, one after the other.
        #expect(close(try value("200 + 10% + 10%"), 242))
        // A bracketed percentage is still a percentage.
        #expect(try value("200 + (10%)") == 220)
        // A negative percentage subtracts.
        #expect(try value("200 + -10%") == 180)
        // "of" binds tighter than +: (10% of 200) + 5.
        #expect(try value("10% of 200 + 5") == 25)
        // A share of something is an ordinary number to add.
        #expect(try value("200 + 10% of 50") == 205)
        // A percentage of a sum.
        #expect(try value("(100 + 100) + 50%") == 300)
        // "of" without a percentage is an error.
        #expect(failure("3 of 4") == .ofNeedsPercent)
    }

    /// Functions, constants and `ans`.
    @Test func functionsAndConstants() throws {
        // Square root.
        #expect(try value("sqrt(16)") == 4)
        // The root sign.
        #expect(try value("√(16)") == 4)
        // Base-10 log.
        #expect(try value("log(1000)") == 3)
        // Natural log.
        #expect(close(try value("ln(e)"), 1))
        // Absolute value.
        #expect(try value("abs(-3.5)") == 3.5)
        // Halves round away from zero.
        #expect(try value("round(2.5)") == 3)
        // Negative halves too.
        #expect(try value("round(-2.5)") == -3)
        // Floor.
        #expect(try value("floor(-1.5)") == -2)
        // Ceiling.
        #expect(try value("ceil(1.2)") == 2)
        // The function's result is the base of a power: floor(2.5)^2, not floor(6.25).
        #expect(try value("floor(2.5)^2") == 4)
        // Names are case-insensitive.
        #expect(close(try value("SQRT(4) + Pi - PI"), 2))
        // π.
        #expect(close(try value("π"), Double.pi))
        // `ans` is the previous result.
        #expect(try value("ans * 2", ans: 21) == 42)
        // Without one it's an error.
        #expect(failure("ans + 1") == .noPreviousResult)
    }

    /// Trigonometry in degrees and radians; degrees are exact at multiples of 90°.
    @Test func trigonometry() throws {
        // sin 30° is a half.
        #expect(close(try value("sin(30)"), 0.5))
        // sin 180° is exactly zero.
        #expect(try value("sin(180)") == 0)
        // cos 90° is exactly zero.
        #expect(try value("cos(90)") == 0)
        // tan 45° is one.
        #expect(close(try value("tan(45)"), 1))
        // tan 90° has no value.
        #expect(failure("tan(90)") == .undefined)
        // asin in degrees.
        #expect(close(try value("asin(1)"), 90))
        // acos in degrees.
        #expect(close(try value("acos(0)"), 90))
        // atan in degrees.
        #expect(close(try value("atan(1)"), 45))
        // sin in radians.
        #expect(close(try value("sin(pi / 2)", .radians), 1))
        // atan in radians.
        #expect(close(try value("atan(1)", .radians), Double.pi / 4))
    }

    /// Mistakes and impossible results are reported, not shown as nonsense.
    @Test func errors() {
        // Nothing typed.
        #expect(failure("") == .empty)
        // Only spaces.
        #expect(failure("   ") == .empty)
        // An unfinished sum.
        #expect(failure("2 +") == .unexpectedEnd)
        // An operator with nothing before it.
        #expect(failure("* 3") == .unexpectedToken("×"))
        // An unclosed parenthesis.
        #expect(failure("(1 + 2") == .missingClosingParenthesis)
        // A stray closing one.
        #expect(failure("1 + 2)") == .unexpectedToken(")"))
        // Empty parentheses.
        #expect(failure("()") == .unexpectedToken(")"))
        // An unknown character.
        #expect(failure("2 $ 3") == .unexpectedCharacter("$"))
        // A comma isn't a decimal point here.
        #expect(failure("1,5") == .unexpectedCharacter(","))
        // A lone point.
        #expect(failure(".") == .unexpectedCharacter("."))
        // An unknown function.
        #expect(failure("foo(2)") == .unknownName("foo"))
        // A function without parentheses.
        #expect(failure("sqrt 4") == .missingArgument("sqrt"))
        // Division by zero.
        #expect(failure("1 / 0") == .divisionByZero)
        // Zero to a negative power.
        #expect(failure("0^-1") == .divisionByZero)
        // The root of a negative number.
        #expect(failure("sqrt(-1)") == .undefined)
        // The log of zero.
        #expect(failure("log(0)") == .undefined)
        // asin outside −1…1.
        #expect(failure("asin(2)") == .undefined)
        // Overflow.
        #expect(failure("10^400") == .tooLarge)
        // A two-point number reads as two numbers.
        #expect(failure("1.2.3") == .unexpectedToken("0.3"))
    }

    /// The parser builds the expected tree.
    @Test func parseTree() throws {
        // 1 + 2 × 3 nests the product on the right.
        #expect(
            try CalculatorParser.parse("1 + 2 * 3")
                == .binary(.add, .number(1), .binary(.multiply, .number(2), .number(3))))
        // −2^2 negates the power.
        #expect(try CalculatorParser.parse("-2^2") == .negate(.binary(.power, .number(2), .number(2))))
        // 10% is a percentage node.
        #expect(try CalculatorParser.parse("10%") == .percent(.number(10)))
    }

    /// Results read well and copy as plain numbers.
    @Test func formatting() {
        // US English for readable output.
        let english = Locale(identifier: "en_US")
        // Floating-point noise is rounded away.
        #expect(CalculatorFormat.display(0.1 + 0.2, places: 8, locale: english) == "0.3")
        // Thousands are grouped for reading.
        #expect(CalculatorFormat.display(1_234_567.5, places: 2, locale: english) == "1,234,567.5")
        // Halves round up.
        #expect(CalculatorFormat.display(2.5, places: 0, locale: english) == "3")
        // −0 reads as 0.
        #expect(CalculatorFormat.display(-0.0, places: 2, locale: english) == "0")
        // German separators.
        #expect(CalculatorFormat.display(1234.5, places: 2, locale: Locale(identifier: "de_DE")) == "1.234,5")
        // Huge results use scientific notation.
        #expect(CalculatorFormat.display(1.5e20, places: 4, locale: english) == "1.5E20")
        // Plain text has no grouping and a point.
        #expect(CalculatorFormat.plain(1_234_567.5, places: 2) == "1234567.5")
        // Plain huge numbers keep a form the parser reads back.
        #expect(CalculatorFormat.plain(1.5e20, places: 2) == "1.5e+20")
        // Which it does.
        #expect((try? value(CalculatorFormat.plain(1.5e20, places: 2))) == 1.5e20)
    }

    /// The history keeps the newest 50, skips repeats and survives damaged JSON.
    @Test func historyStorage() {
        // One entry.
        let entry = CalculatorHistoryEntry(expression: "1 + 1", result: 2)
        // Added to nothing.
        let one = CalculatorHistory.adding(entry, to: [])
        // One line.
        #expect(one.count == 1)
        // The same sum again adds nothing.
        #expect(CalculatorHistory.adding(CalculatorHistoryEntry(expression: "1 + 1", result: 2), to: one).count == 1)
        // Sixty different sums.
        var many: [CalculatorHistoryEntry] = []
        // Add them one by one.
        for number in 0..<60 {
            // Each new one goes on top.
            many = CalculatorHistory.adding(
                CalculatorHistoryEntry(expression: "\(number)", result: Double(number)), to: many)
        }
        // Only fifty are kept.
        #expect(many.count == 50)
        // The newest is first.
        #expect(many.first?.expression == "59")
        // The oldest kept is the tenth.
        #expect(many.last?.expression == "10")
        // A round trip through JSON.
        #expect(CalculatorHistory.decode(CalculatorHistory.encode(many)) == many)
        // Damaged JSON is an empty history.
        #expect(CalculatorHistory.decode("{not json").isEmpty)
        // So is nothing.
        #expect(CalculatorHistory.decode("").isEmpty)
    }

    /// Return keeps the result, `ans` follows it, history entries can be reused and copied.
    @Test func modelFlow() {
        // A model over fresh settings.
        let model = CalculatorModel(settings: makeSettings("flow"))
        // What the copy button copied.
        var copied: [String] = []
        // Record instead of touching the real clipboard.
        model.copyText = { copied.append($0) }
        // A sum.
        model.input = "6 * 7"
        // The live result.
        #expect(model.previewText == "42")
        // Return.
        model.submit()
        // The field is empty again.
        #expect(model.input.isEmpty)
        // The history has it.
        #expect(model.history.first?.result == 42)
        // `ans` is it.
        model.input = "ans + 1"
        // The live result uses it.
        #expect(model.previewText == "43")
        // A half-typed sum shows nothing.
        model.input = "2 +"
        // No result yet.
        #expect(model.previewText == nil)
        // Return on it explains.
        model.submit()
        // The reason.
        #expect(model.submitError == .unexpectedEnd)
        // Editing clears the reason.
        model.input = "2 + 2"
        // Gone.
        #expect(model.submitError == nil)
        // Copy copies the live result.
        model.copyResult()
        // As plain text.
        #expect(copied == ["4"])
        // Reusing the entry puts its sum back.
        if let entry = model.history.first {
            // Reuse.
            model.reuse(entry)
            // The sum.
            #expect(model.input == "6 * 7")
            // Use the result instead.
            model.useResult(entry)
            // The number.
            #expect(model.input == "42")
        }
        // An empty field copies the newest result.
        model.input = ""
        // Copy.
        model.copyResult()
        // The newest result.
        #expect(copied.last == "42")
    }

    /// The history is saved in settings and read back by a new model.
    @Test func historyPersists() {
        // Shared settings.
        let settings = makeSettings("persist")
        // The first model.
        let first = CalculatorModel(settings: settings)
        // A sum.
        first.input = "2^10"
        // Kept.
        first.submit()
        // A second model over the same settings.
        let second = CalculatorModel(settings: settings)
        // Loads it.
        second.reloadHistory()
        // The same entry.
        #expect(second.history.map(\.result) == [1024])
        // Clearing empties settings too.
        second.clearHistory()
        // The stored value is gone.
        #expect(settings[CalculatorSettings.history].isEmpty)
    }

    /// The decimals setting rounds what's shown; the angle setting changes trigonometry.
    @Test func settingsApply() {
        // Fresh settings.
        let settings = makeSettings("apply")
        // A model.
        let model = CalculatorModel(settings: settings)
        // Two decimals.
        settings[CalculatorSettings.decimalPlaces] = 2
        // A third.
        model.input = "1/3"
        // Rounded to two (the decimal point follows the test machine's locale).
        #expect(model.previewText?.count == 4)
        // Radians.
        settings[CalculatorSettings.angleUnit] = .radians
        // sin of π.
        model.input = "round(sin(pi))"
        // Zero, not sin(π°).
        #expect(model.previewText == "0")
    }

    /// The feature loads the history and follows Settings clearing it.
    @Test func featureFollowsSettings() async throws {
        // Fresh settings with one saved result.
        let settings = makeSettings("feature")
        // Saved before the feature starts.
        settings[CalculatorSettings.history] = CalculatorHistory.encode([
            CalculatorHistoryEntry(expression: "1+1", result: 2)
        ])
        // A context over them.
        let context = FeatureContext(
            featureID: CalculatorFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = CalculatorFeature(context: context)
        // Start it.
        try await feature.start()
        // The history loaded.
        #expect(feature.model.history.count == 1)
        // Settings clears it.
        settings[CalculatorSettings.history] = ""
        // The tab follows.
        #expect(feature.model.history.isEmpty)
        // Stop it.
        await feature.stop()
        // Nothing left behind.
        #expect(context.resources.isEmpty)
    }
}
