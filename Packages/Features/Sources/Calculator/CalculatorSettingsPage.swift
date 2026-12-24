// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Calculator page in Settings.
extension CalculatorFeature {
    /// The page: the switch, angles, decimals and the history.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The results heading.
        let results = String(localized: "Results", bundle: .texts)
        // The history heading.
        let history = String(localized: "History", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "plus.forwardslash.minus",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Degrees or radians.
                SettingsRow(
                    id: "angleUnit", title: String(localized: "Angles", bundle: .texts), section: results,
                    keywords: ["degrees", "radians", "sin", "cos", "tan", "trigonometry"]
                ) {
                    // Two segments.
                    ChoicePickerRow(
                        settings: settings, key: CalculatorSettings.angleUnit,
                        title: String(localized: "Angles", bundle: .texts),
                        detail: String(localized: "The unit sin, cos, tan and their inverses use.", bundle: .texts),
                        choices: [
                            // Degrees.
                            SettingChoice(.degrees, String(localized: "Degrees", bundle: .texts)),
                            // Radians.
                            SettingChoice(.radians, String(localized: "Radians", bundle: .texts)),
                        ], segmented: true)
                },
                // Decimal places.
                SettingsRow(
                    id: "decimalPlaces", title: String(localized: "Decimal places", bundle: .texts),
                    section: results, keywords: ["decimals", "digits", "precision", "rounding"]
                ) {
                    // A menu of counts.
                    ChoicePickerRow(
                        settings: settings, key: CalculatorSettings.decimalPlaces,
                        title: String(localized: "Decimal places", bundle: .texts),
                        detail: String(
                            localized: "Results are rounded to this many digits after the point.", bundle: .texts),
                        choices: CalculatorSettings.decimalPlaceChoices.map { places in
                            // The count as a number.
                            SettingChoice(places, places.formatted())
                        })
                },
                // Clear history.
                SettingsRow(
                    id: "clearHistory", title: String(localized: "Clear history", bundle: .texts), section: history,
                    keywords: ["history", "clear", "delete", "ans", "results"]
                ) {
                    // The button with the count.
                    CalculatorClearHistoryRow(settings: settings)
                },
            ])
    }
}

/// How many results are saved, and a button that forgets them.
struct CalculatorClearHistoryRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Count and button.
    var body: some View {
        // How many entries are saved.
        let count = CalculatorHistory.decode(settings[CalculatorSettings.history]).count
        // Label on the left, button on the right.
        LabeledContent {
            // Forgets every result.
            Button {
                // An empty history.
                settings[CalculatorSettings.history] = ""
            } label: {
                // Label.
                Text("Clear History", bundle: .texts)
            }
            // Nothing to clear.
            .disabled(count == 0)
        } label: {
            // The heading.
            Text("Saved results", bundle: .texts)
            // The count, or that it's empty.
            Text(
                count == 0
                    ? String(localized: "None yet.", bundle: .texts)
                    : String(localized: "\(count) of the last \(CalculatorSettings.historyLimit).", bundle: .texts))
        }
    }
}
