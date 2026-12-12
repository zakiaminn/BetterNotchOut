// NotchKit provides the settings.
import NotchKit

/// A worked-out sum for other features (the palette), with the calculator's own settings.
package struct CalculatorAnswer: Equatable, Sendable {
    /// The result for reading: grouped, in the user's locale.
    package let display: String
    /// The result for pasting: no grouping, "." for decimals.
    package let plain: String

    /// Works out a line of text, or gives nil when it isn't a sum.
    ///
    /// A lone number or name isn't a sum: "2026" and "pi" are more likely a search.
    /// - Parameters:
    ///   - text: What the user typed.
    ///   - settings: Where the angle unit and decimals live.
    @MainActor package init?(_ text: String, settings: SettingsStore) {
        // Something to work out.
        guard let node = try? CalculatorParser.parse(text), node.isSum else { return nil }
        // Its value.
        guard
            let value = try? CalculatorEvaluator.evaluate(
                text, angleUnit: settings[CalculatorSettings.angleUnit])
        else { return nil }
        // The user's decimals.
        let places = settings[CalculatorSettings.decimalPlaces]
        // For reading.
        display = CalculatorFormat.display(value, places: places)
        // For pasting.
        plain = CalculatorFormat.plain(value, places: places)
    }

    /// Formats any number the same way (conversions).
    /// - Parameters:
    ///   - value: The number.
    ///   - places: The most decimals.
    package init(_ value: Double, places: Int) {
        // For reading.
        display = CalculatorFormat.display(value, places: places)
        // For pasting.
        plain = CalculatorFormat.plain(value, places: places)
    }
}

extension CalculatorNode {
    /// Whether there's something to work out, rather than a lone number.
    var isSum: Bool {
        // By kind.
        switch self {
        // Just a value.
        case .number, .previousResult: false
        // As much of a sum as what's inside.
        case .negate(let inner), .percent(let inner): inner.isSum
        // Something to work out.
        case .binary, .function: true
        }
    }
}
