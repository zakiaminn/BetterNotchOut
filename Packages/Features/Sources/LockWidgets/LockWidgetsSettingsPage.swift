// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

extension LockWidgetsFeature {
    /// The feature's page in Settings.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // The way onto the lock screen.
        let screenLock = context.island.screenLock
        // The page's sections.
        let look = String(localized: "Layout", bundle: .module)
        // The cards.
        let cards = String(localized: "Cards", bundle: .module)
        // The line under the clock.
        let clock = String(localized: "Under the clock", bundle: .module)
        // The words.
        let lyrics = String(localized: "Lyrics", bundle: .module)
        // Checking it.
        let check = String(localized: "Preview and report", bundle: .module)
        // The rows' titles.
        let layout = String(localized: "Arrangement", bundle: .module)
        // Left to right.
        let side = String(localized: "Side", bundle: .module)
        // Up and down.
        let height = String(localized: "Distance from the clock", bundle: .module)
        // How much.
        let density = String(localized: "Card size", bundle: .module)
        // Behind the cards.
        let plate = String(localized: "Card background", bundle: .module)
        // Behind everything.
        let artwork = String(localized: "Cover behind the widgets", bundle: .module)
        // Privacy.
        let titles = String(localized: "Show what events and reminders are about", bundle: .module)
        // The three parts.
        let weather = String(localized: "Weather", bundle: .module)
        // The sun.
        let sun = String(localized: "Next sunrise or sunset", bundle: .module)
        // The event.
        let event = String(localized: "Time of the next event", bundle: .module)
        // Across the screen.
        let words = String(localized: "Full-screen lyrics", bundle: .module)
        // How large.
        let size = String(localized: "Text size", bundle: .module)
        // In another language.
        let translation = String(localized: "Show translations", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "rectangle.on.rectangle",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Whether this macOS lets us.
                SettingsRow(id: "space", title: displayName, section: nil, keywords: ["macOS"]) {
                    LockSpaceStatusRow(screenLock: screenLock)
                },
                // Trying it.
                SettingsRow(id: "preview", title: check, section: check, keywords: ["preview", "report", "debug"]) {
                    LockWidgetsCheckRow()
                },
                // Which cards, and their order.
                SettingsRow(
                    id: "cards", title: cards, section: cards, keywords: GlanceKind.allCases.map(\.title) + ["order"]
                ) { LockCardListRow(settings: settings) },
                // Privacy.
                SettingsRow(id: "titles", title: titles, section: cards, keywords: ["privacy", "titles"]) {
                    SettingToggleRow(
                        settings: settings, key: LockWidgetsSettings.showsTitles, title: titles,
                        detail: String(
                            localized: "Anybody in front of your locked Mac can read them. Off, only times are shown.",
                            bundle: .module))
                },
                // Cards or a strip.
                SettingsRow(id: "layout", title: layout, section: look, keywords: ["strip", "cards"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockWidgetsSettings.layout, title: layout,
                        choices: [
                            SettingChoice(.cards, String(localized: "Cards", bundle: .module)),
                            SettingChoice(.strip, String(localized: "Single strip", bundle: .module)),
                        ], segmented: true)
                },
                // Left to right.
                SettingsRow(id: "side", title: side, section: look, keywords: ["left", "center", "right"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockWidgetsSettings.side, title: side,
                        choices: [
                            SettingChoice(.left, String(localized: "Left", bundle: .module)),
                            SettingChoice(.center, String(localized: "Center", bundle: .module)),
                            SettingChoice(.right, String(localized: "Right", bundle: .module)),
                        ], segmented: true)
                },
                // Up and down.
                SettingsRow(id: "height", title: height, section: look, keywords: ["position", "up", "down"]) {
                    NumberSliderRow(
                        settings: settings, key: LockWidgetsSettings.height, title: height, range: 0...1, step: 0.05
                    ) { $0.formatted(.percent.precision(.fractionLength(0))) }
                },
                // How much a card says.
                SettingsRow(id: "density", title: density, section: look, keywords: ["compact", "small"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockWidgetsSettings.density, title: density,
                        choices: [
                            SettingChoice(.regular, String(localized: "Regular", bundle: .module)),
                            SettingChoice(.compact, String(localized: "One line", bundle: .module)),
                        ], segmented: true)
                },
                // Behind a card.
                SettingsRow(id: "plate", title: plate, section: look, keywords: ["glass", "dark"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockWidgetsSettings.plate, title: plate,
                        choices: [
                            SettingChoice(.glass, String(localized: "Glass", bundle: .module)),
                            SettingChoice(.dark, String(localized: "Dark", bundle: .module)),
                            SettingChoice(.none, String(localized: "None", bundle: .module)),
                        ], segmented: true)
                },
                // Behind everything.
                SettingsRow(id: "artwork", title: artwork, section: look, keywords: ["album", "art", "music"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockWidgetsSettings.artwork, title: artwork,
                        choices: [
                            SettingChoice(.off, String(localized: "Off", bundle: .module)),
                            SettingChoice(.colors, String(localized: "Its colors", bundle: .module)),
                            SettingChoice(.cover, String(localized: "The whole cover", bundle: .module)),
                        ])
                },
                // The weather.
                SettingsRow(id: "glanceWeather", title: weather, section: clock, keywords: ["temperature"]) {
                    SettingToggleRow(settings: settings, key: LockWidgetsSettings.glanceWeather, title: weather)
                },
                // The sun.
                SettingsRow(id: "glanceSun", title: sun, section: clock, keywords: ["sun"]) {
                    SettingToggleRow(settings: settings, key: LockWidgetsSettings.glanceSun, title: sun)
                },
                // The event.
                SettingsRow(id: "glanceEvent", title: event, section: clock, keywords: ["calendar"]) {
                    SettingToggleRow(settings: settings, key: LockWidgetsSettings.glanceEvent, title: event)
                },
                // The words.
                SettingsRow(id: "lyrics", title: words, section: lyrics, keywords: ["lyrics", "song", "words"]) {
                    SettingToggleRow(
                        settings: settings, key: LockWidgetsSettings.lyrics, title: words,
                        detail: String(
                            localized:
                                "While a song with timed lyrics plays. The cards move into one strip under them.",
                            bundle: .module))
                },
                // How large.
                SettingsRow(id: "lyricsSize", title: size, section: lyrics, keywords: ["lyrics", "large"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockWidgetsSettings.lyricsSize, title: size,
                        choices: [
                            SettingChoice(.small, String(localized: "Small", bundle: .module)),
                            SettingChoice(.medium, String(localized: "Medium", bundle: .module)),
                            SettingChoice(.large, String(localized: "Large", bundle: .module)),
                        ], segmented: true)
                },
                // In another language.
                SettingsRow(id: "lyricsTranslation", title: translation, section: lyrics, keywords: ["language"]) {
                    SettingToggleRow(
                        settings: settings, key: LockWidgetsSettings.lyricsTranslation, title: translation)
                },
            ])
    }
}

/// Every card with a switch and, for the ones that are on, arrows to change the order.
private struct LockCardListRow: View {
    /// The settings.
    let settings: SettingsStore

    /// The cards that are on first, in their order, then the others.
    var body: some View {
        // In order.
        let shown = LockWidgetsSettings.shownCards(in: settings)
        // The rest.
        let hidden = LockWidgetsSettings.allCards.filter { !shown.contains($0) }
        // One line each.
        VStack(alignment: .leading, spacing: 6) {
            // All of them.
            ForEach(shown + hidden, id: \.self) { kind in
                // A switch and two arrows.
                HStack {
                    // On or off.
                    Toggle(
                        isOn: Binding(
                            get: { shown.contains(kind) },
                            set: { LockWidgetsSettings.set(kind, isOn: $0, in: settings) })
                    ) { Label(kind.title, systemImage: kind.systemImage) }
                    // A box; there are many.
                    .toggleStyle(.checkbox)
                    // To the right.
                    Spacer()
                    // Only what's shown has a place.
                    if let place = shown.firstIndex(of: kind) {
                        // Up.
                        arrow("chevron.up", Text("Move up", bundle: .module), kind, by: -1).disabled(place == 0)
                        // Down.
                        arrow("chevron.down", Text("Move down", bundle: .module), kind, by: 1)
                            // Not past the end.
                            .disabled(place == shown.count - 1)
                    }
                }
            }
            // The way back.
            HStack {
                // Which cards can be there.
                Text("A card is on the lock screen while its feature is on and has something to show.", bundle: .module)
                    // Small.
                    .font(.caption).foregroundStyle(.secondary)
                // To the right.
                Spacer()
                // As it was.
                Button(String(localized: "Reset", bundle: .module)) { settings.reset(LockWidgetsSettings.cards) }
            }
        }
    }

    /// An arrow that moves a card.
    /// - Parameters:
    ///   - symbol: Which way it points.
    ///   - label: What it's called.
    ///   - kind: Which card.
    ///   - step: How far.
    private func arrow(_ symbol: String, _ label: Text, _ kind: GlanceKind, by step: Int) -> some View {
        // Small.
        Button {
            // One place.
            LockWidgetsSettings.move(kind, by: step, in: settings)
        } label: {
            // The arrow.
            Image(systemName: symbol)
        }
        // Without a frame.
        .buttonStyle(.borderless).accessibilityLabel(label)
    }
}

/// Buttons for looking at the widgets without locking, and for a report.
private struct LockWidgetsCheckRow: View {
    /// Two buttons.
    var body: some View {
        // What they do, and the buttons.
        LabeledContent {
            // Look.
            Button(String(localized: "Preview", bundle: .module)) { LockWidgetsFeature.running?.preview() }
            // Copy.
            Button(String(localized: "Copy report", bundle: .module)) {
                // Written and copied.
                Task { await LockWidgetsFeature.running?.copyReport() }
            }
        } label: {
            // What it's for.
            Text("Look without locking", bundle: .module)
            // What's in the report.
            Text(
                "The report says which cards are on and what macOS allows. It has no titles, places or names.",
                bundle: .module)
        }
        // Only while it runs.
        .disabled(LockWidgetsFeature.running == nil)
    }
}
