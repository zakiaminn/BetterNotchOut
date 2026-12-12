// Foundation provides JSON coding and number formatting.
import Foundation
// NotchKit provides SettingKey and SettingValue.
import NotchKit

/// Angle units are stored by their raw value.
extension CalculatorAngleUnit: SettingValue {}

/// The calculator's settings (HOME-08).
enum CalculatorSettings {
    /// Degrees or radians for sin, cos, tan and their inverses.
    static let angleUnit = SettingKey<CalculatorAngleUnit>("calculator.angleUnit", default: .degrees)
    /// The most digits shown after the decimal point; results are rounded to this.
    static let decimalPlaces = SettingKey<Int>("calculator.decimalPlaces", default: 8)
    /// The choices offered for `decimalPlaces`.
    static let decimalPlaceChoices = Array(0...12)
    /// The saved history as JSON (`[CalculatorHistoryEntry]`), newest first.
    static let history = SettingKey<String>("calculator.history", default: "")
    /// How many results the history keeps.
    static let historyLimit = 50
}

/// One worked-out sum in the history.
struct CalculatorHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    /// Stable identity for lists.
    var id = UUID()
    /// What was typed.
    var expression: String
    /// What it came to.
    var result: Double
}

/// Reads and writes the saved history.
enum CalculatorHistory {
    /// The entries saved in a setting's JSON; unreadable or empty JSON is an empty history.
    /// - Parameter json: The stored text.
    static func decode(_ json: String) -> [CalculatorHistoryEntry] {
        // Nothing stored yet.
        guard !json.isEmpty else { return [] }
        // Decode, treating damaged JSON as empty rather than failing.
        return (try? JSONDecoder().decode([CalculatorHistoryEntry].self, from: Data(json.utf8))) ?? []
    }

    /// The JSON to store for a history.
    /// - Parameter entries: The entries, newest first.
    static func encode(_ entries: [CalculatorHistoryEntry]) -> String {
        // An empty history stores nothing.
        guard !entries.isEmpty else { return "" }
        // Encode; a failure (which plain values can't cause) stores nothing.
        guard let data = try? JSONEncoder().encode(entries) else { return "" }
        // As text.
        return String(decoding: data, as: UTF8.self)
    }

    /// A history with a new result added at the top, without repeating the newest entry and
    /// keeping at most `CalculatorSettings.historyLimit` entries.
    /// - Parameters:
    ///   - entry: The new result.
    ///   - entries: The history so far, newest first.
    static func adding(_ entry: CalculatorHistoryEntry, to entries: [CalculatorHistoryEntry])
        -> [CalculatorHistoryEntry]
    {
        // The same sum again doesn't need a second line.
        if let newest = entries.first, newest.expression == entry.expression, newest.result == entry.result {
            // Unchanged.
            return entries
        }
        // The new one on top, the oldest dropped past the limit.
        return Array(([entry] + entries).prefix(CalculatorSettings.historyLimit))
    }
}

/// Turns results into text.
enum CalculatorFormat {
    /// Results at least this large are shown in scientific notation.
    static let scientificThreshold = 1e15

    /// A result for reading: grouped digits in the user's locale, rounded to `places` decimals.
    /// - Parameters:
    ///   - value: The result.
    ///   - places: The most decimals to show.
    ///   - locale: The locale for separators.
    static func display(_ value: Double, places: Int, locale: Locale = .current) -> String {
        // −0 reads as 0.
        let value = value == 0 ? 0 : value
        // Huge numbers are easier to read as a power of ten.
        if Swift.abs(value) >= scientificThreshold {
            // For example "1.5E20".
            return value.formatted(
                .number.notation(.scientific).precision(.significantDigits(1...max(places, 1) + 1)).locale(locale))
        }
        // Up to `places` decimals, trailing zeros dropped, halves rounded away from zero.
        return value.formatted(
            .number.precision(.fractionLength(0...max(places, 0))).rounded(rule: .toNearestOrAwayFromZero)
                .locale(locale))
    }

    /// A result as the calculator reads it back: no grouping, "." for decimals. Used for the
    /// clipboard and for putting a result back in the field.
    /// - Parameters:
    ///   - value: The result.
    ///   - places: The most decimals to keep.
    static func plain(_ value: Double, places: Int) -> String {
        // −0 reads as 0.
        let value = value == 0 ? 0 : value
        // Huge numbers keep Swift's exact form, such as "1.5e+20", which the parser reads.
        if Swift.abs(value) >= scientificThreshold { return "\(value)" }
        // Up to `places` decimals in a fixed, locale-free form.
        return value.formatted(
            .number.precision(.fractionLength(0...max(places, 0))).rounded(rule: .toNearestOrAwayFromZero)
                .grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
