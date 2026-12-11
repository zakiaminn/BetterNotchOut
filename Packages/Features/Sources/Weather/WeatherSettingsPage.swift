// Foundation provides Locale.
import Foundation
// NotchKit provides the settings page and row types and the network fetcher.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Weather page in Settings.
extension WeatherFeature {
    /// The page: the switch, the place, then the unit.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The place heading.
        let placeSection = String(localized: "Place", bundle: .module)
        // The display heading.
        let display = String(localized: "Display", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "cloud.sun",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The city.
                SettingsRow(
                    id: "place", title: String(localized: "City", bundle: .module), section: placeSection,
                    keywords: ["city", "place", "location", "town", "search", "open-meteo"]
                ) {
                    // The saved city and a search for another.
                    WeatherPlacePicker(context: context)
                },
                // °C or °F.
                SettingsRow(
                    id: "unit", title: String(localized: "Temperature unit", bundle: .module), section: display,
                    keywords: ["celsius", "fahrenheit", "unit", "degrees", "temperature"]
                ) {
                    // Three segments.
                    ChoicePickerRow(
                        settings: settings, key: WeatherSettings.unit,
                        title: String(localized: "Temperature unit", bundle: .module),
                        choices: [
                            // The Mac's own choice.
                            SettingChoice(.system, String(localized: "System", bundle: .module)),
                            // Celsius.
                            SettingChoice(.celsius, String(localized: "°C", bundle: .module)),
                            // Fahrenheit.
                            SettingChoice(.fahrenheit, String(localized: "°F", bundle: .module)),
                        ], segmented: true)
                },
            ])
    }
}

/// The saved city and a search that replaces it. Searching sends the typed name to Open-Meteo, so
/// it's only offered while the feature is on (PRD §11).
struct WeatherPlacePicker: View {
    /// The settings page's context, for the settings and the feature's switch.
    let context: FeatureSettingsContext
    /// What the user typed.
    @State private var query = ""
    /// The places found by the last search.
    @State private var results: [WeatherPlace] = []
    /// Whether a search is under way.
    @State private var isSearching = false
    /// What went wrong with the last search, if anything.
    @State private var message: String?

    /// The saved city, the search field and the results.
    var body: some View {
        // The saved place.
        let place = WeatherPlace.decode(context.settings[WeatherSettings.place])
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // The saved place, or a note that there's none.
            if let place {
                // Name and region, with a button to forget it.
                HStack {
                    // Name and region.
                    VStack(alignment: .leading, spacing: 2) {
                        // The name.
                        Text(place.name)
                        // The region and country.
                        if !place.detail.isEmpty {
                            // Small and dimmed.
                            Text(place.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    // Push the button right.
                    Spacer()
                    // Forget it.
                    Button {
                        // Back to no place.
                        context.settings.reset(WeatherSettings.place)
                    } label: {
                        // Label.
                        Text("Remove", bundle: .module)
                    }
                }
            } else {
                // None yet.
                Text("No city chosen yet.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // The search field and button.
            HStack {
                // What to look for.
                TextField(text: $query, prompt: Text("City name", bundle: .module)) {
                    // The label.
                    Text("Find a city", bundle: .module)
                }
                // Return searches.
                .onSubmit { search() }
                // Searching.
                if isSearching {
                    // A small spinner.
                    ProgressView().controlSize(.small)
                }
                // Search.
                Button {
                    // Look it up.
                    search()
                } label: {
                    // Label.
                    Text("Search", bundle: .module)
                }
                // Needs two letters and the feature on.
                .disabled(!canSearch)
            }
            // Why searching is off.
            if !context.isEnabled {
                // Explain.
                Text("Turn Weather on to search.", bundle: .module)
                    // Small.
                    .font(.caption)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // A failed or empty search.
            if let message {
                // Explain.
                Text(message)
                    // Small.
                    .font(.caption)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // The places found.
            ForEach(results) { result in
                // One result with a button.
                HStack {
                    // Name and region.
                    VStack(alignment: .leading, spacing: 2) {
                        // The name.
                        Text(result.name)
                        // The region and country.
                        Text(result.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    // Push the button right.
                    Spacer()
                    // Pick it.
                    Button {
                        // Save it and clear the search.
                        choose(result)
                    } label: {
                        // Label.
                        Text("Use", bundle: .module)
                    }
                }
            }
            // What's sent.
            Text(
                "Weather comes from Open-Meteo, which is sent the city's coordinates (and, when you search, the name you type). It updates at most every 30 minutes, and only while the card is on screen.",
                bundle: .module
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
            // Wrap freely.
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Whether the search button works: the feature is on and two letters are typed.
    private var canSearch: Bool {
        // Both conditions, and not already searching.
        context.isEnabled && !isSearching && query.trimmingCharacters(in: .whitespaces).count >= 2
    }

    /// Looks the typed name up on Open-Meteo.
    private func search() {
        // Only when allowed.
        guard canSearch else { return }
        // What to look for.
        let name = query
        // The user's language for place names.
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        // Show the spinner.
        isSearching = true
        // No old message.
        message = nil
        // A task on the main actor for the view's state; the request itself runs off it.
        Task { @MainActor in
            // The real network.
            let client = OpenMeteoClient(fetcher: URLSessionFetcher())
            // Ask.
            do {
                // The places.
                results = try await client.search(name, language: language)
                // Say when nothing matched.
                message = results.isEmpty ? String(localized: "No places found.", bundle: .module) : nil
            } catch {
                // Nothing to pick.
                results = []
                // Say why.
                message = String(localized: "The search didn't work: \(error.localizedDescription)", bundle: .module)
            }
            // Hide the spinner.
            isSearching = false
        }
    }

    /// Saves a place and clears the search.
    /// - Parameter place: The place picked.
    private func choose(_ place: WeatherPlace) {
        // Save it; the running feature hears the change and fetches when the card shows.
        context.settings[WeatherSettings.place] = place.encoded
        // Clear the field.
        query = ""
        // And the results.
        results = []
        // And any message.
        message = nil
    }
}
