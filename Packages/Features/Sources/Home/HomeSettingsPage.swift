// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Home page in Settings (HOME-01, HOME-02).
extension HomeFeature {
    /// The page: the switch, the grid's columns and sizes, which cards show, and a reset.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The grid heading.
        let grid = String(localized: "Grid", bundle: .module)
        // The cards heading.
        let cards = String(localized: "Cards", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "rectangle.3.group",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Automatic or fixed columns.
                SettingsRow(
                    id: "columnMode", title: String(localized: "Columns", bundle: .module), section: grid,
                    keywords: ["columns", "grid", "automatic", "fixed", "layout"]
                ) {
                    // Two choices.
                    ChoicePickerRow(
                        settings: settings, key: HomeSettings.columnMode,
                        title: String(localized: "Columns", bundle: .module),
                        choices: [
                            // Fit as many as the width allows.
                            SettingChoice(.automatic, String(localized: "Automatic", bundle: .module)),
                            // The count below.
                            SettingChoice(.fixed, String(localized: "Fixed", bundle: .module)),
                        ])
                },
                // The fixed count.
                SettingsRow(
                    id: "columns", title: String(localized: "Number of columns", bundle: .module), section: grid,
                    keywords: ["columns", "count", "grid"]
                ) {
                    // A stepper, active in fixed mode.
                    HomeColumnCountRow(settings: settings)
                },
                // The narrowest column in automatic mode.
                SettingsRow(
                    id: "minimumCardWidth", title: String(localized: "Minimum card width", bundle: .module),
                    section: grid, keywords: ["card", "size", "width", "minimum", "columns"]
                ) {
                    // Points.
                    NumberSliderRow(
                        settings: settings, key: HomeSettings.minimumCardWidth,
                        title: String(localized: "Minimum card width", bundle: .module),
                        range: HomeSettings.minimumCardWidthRange, step: 10, format: NumberSliderRow.points)
                },
                // One row's height.
                SettingsRow(
                    id: "rowHeight", title: String(localized: "Row height", bundle: .module), section: grid,
                    keywords: ["card", "size", "height", "rows"]
                ) {
                    // Points.
                    NumberSliderRow(
                        settings: settings, key: HomeSettings.rowHeight,
                        title: String(localized: "Row height", bundle: .module), range: HomeSettings.rowHeightRange,
                        step: 4, format: NumberSliderRow.points)
                },
                // Which cards show.
                SettingsRow(
                    id: "cards", title: String(localized: "Cards on Home", bundle: .module), section: cards,
                    keywords: ["cards", "widgets", "show", "hide", "add", "remove"]
                ) {
                    // A switch per registered card.
                    HomeCardListRow(registry: context.island.homeCards, settings: settings)
                },
                // Start over.
                SettingsRow(
                    id: "reset", title: String(localized: "Reset layout", bundle: .module), section: cards,
                    keywords: ["reset", "default", "order", "size", "layout"]
                ) {
                    // A button.
                    HomeResetRow(settings: settings)
                },
            ])
    }
}

/// The fixed column count, with a stepper that's active only in fixed mode.
struct HomeColumnCountRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Label, stepper and value.
    var body: some View {
        // The current count.
        let count = settings[HomeSettings.columns]
        // Label on the left, control on the right.
        LabeledContent {
            // A stepper over the allowed range.
            Stepper(value: settings.binding(HomeSettings.columns), in: HomeSettings.columnRange) {
                // The count.
                Text("\(count)")
                    // Digits don't jiggle.
                    .monospacedDigit()
            }
            // Only meaningful in fixed mode.
            .disabled(settings[HomeSettings.columnMode] != .fixed)
        } label: {
            // The label.
            Text("Number of columns", bundle: .module)
        }
    }
}

/// A switch for every card running features offer, plus a note when there are none.
struct HomeCardListRow: View {
    /// The cards on offer.
    let registry: HomeCardRegistry
    /// The settings store (holds the layout).
    let settings: SettingsStore

    /// One switch per card.
    var body: some View {
        // The saved layout.
        let layout = HomeLayout.decode(settings[HomeSettings.layout])
        // A column of switches.
        VStack(alignment: .leading, spacing: 6) {
            // Nothing running offers a card yet.
            if registry.cards.isEmpty {
                // Explain where cards come from.
                Text("Turn on features such as Calendar, Weather or World Clock to get their cards.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One switch per card.
            ForEach(registry.cards) { card in
                // Shown or not.
                Toggle(
                    isOn: Binding(
                        get: { layout.isShown(card) },
                        set: { shown in
                            // Change a fresh copy of the layout.
                            var updated = HomeLayout.decode(settings[HomeSettings.layout])
                            // Record the choice.
                            updated.setShown(card, shown)
                            // Save it.
                            settings[HomeSettings.layout] = updated.encoded
                        })
                ) {
                    // The card's icon and name.
                    Label(card.title, systemImage: card.systemImage)
                }
            }
        }
    }
}

/// Puts every card back in its default place, size and visibility.
struct HomeResetRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Label and button.
    var body: some View {
        // Label on the left, button on the right.
        LabeledContent {
            // Clear the saved layout.
            Button(String(localized: "Reset", bundle: .module)) {
                // Defaults apply again.
                settings.reset(HomeSettings.layout)
            }
        } label: {
            // Two lines.
            VStack(alignment: .leading) {
                // The label.
                Text("Reset layout", bundle: .module)
                // What it does.
                Text("Puts every card back in its default place and size.", bundle: .module)
                    // Smaller.
                    .font(.caption)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
        }
    }
}
