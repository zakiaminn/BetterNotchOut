// Foundation provides Date and TimeZone.
import Foundation
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The World Clock page in Settings.
extension WorldClockFeature {
    /// The page: the switch, the cities, then the pill clock.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The cities heading.
        let cities = String(localized: "Cities", bundle: .module)
        // The pill heading.
        let pill = String(localized: "Beside the notch", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "globe",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The city list and search.
                SettingsRow(
                    id: "cities", title: String(localized: "Cities", bundle: .module), section: cities,
                    keywords: ["city", "cities", "time zone", "timezone", "world", "add"]
                ) {
                    // Editable list plus search.
                    WorldCityEditor(settings: settings)
                },
                // The pill clock switch.
                SettingsRow(
                    id: "pillClock", title: String(localized: "Show a city's time beside the notch", bundle: .module),
                    section: pill, keywords: ["pill", "clock", "notch", "status", "time"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: WorldClockSettings.pillClock,
                        title: String(localized: "Show a city's time beside the notch", bundle: .module),
                        detail: String(
                            localized: "The time sits on the left of the notch and changes once a minute.",
                            bundle: .module))
                },
                // Which city the pill shows.
                SettingsRow(
                    id: "pillCity", title: String(localized: "City beside the notch", bundle: .module), section: pill,
                    keywords: ["pill", "city", "notch"]
                ) {
                    // A menu of the saved cities.
                    PillCityPickerRow(settings: settings)
                },
            ])
    }
}

/// Picks the pill clock's city from the saved cities.
struct PillCityPickerRow: View {
    /// Typed preferences.
    let settings: SettingsStore

    /// A menu that follows the city list as it changes.
    var body: some View {
        // The saved cities, read here so the menu redraws when they change.
        let cities = WorldCityList.decode(settings[WorldClockSettings.cities])
        // "First city" stands for the empty default.
        let first = SettingChoice("", String(localized: "First city in the list", bundle: .module))
        // The menu.
        ChoicePickerRow(
            settings: settings, key: WorldClockSettings.pillCity,
            title: String(localized: "City beside the notch", bundle: .module),
            choices: [first] + cities.map { SettingChoice($0.timeZoneID, $0.name) }
        )
        // Greyed out while the pill clock is off.
        .disabled(!settings[WorldClockSettings.pillClock])
    }
}

/// The saved cities, which can be reordered and removed, and a search that adds more.
struct WorldCityEditor: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// What the user typed in the search field.
    @State private var query = ""
    /// Every time zone, folded for search; built on the first search.
    @State private var entries: [CitySearch.Entry] = []

    /// The list, then the search and its results.
    var body: some View {
        // The saved cities.
        let cities = WorldCityList.decode(settings[WorldClockSettings.cities])
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // Nothing saved yet.
            if cities.isEmpty {
                // Say so.
                Text("No cities yet. Search below to add one.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            } else {
                // Each saved city with its buttons.
                ForEach(Array(cities.enumerated()), id: \.element.id) { index, city in
                    // One row.
                    savedRow(city, index: index, count: cities.count)
                }
                // Only four fit on the card.
                if cities.count > WorldClockFormat.cardLimit {
                    // Explain.
                    Text("The Home card shows the first four.", bundle: .module)
                        // Small.
                        .font(.caption)
                        // Dimmed.
                        .foregroundStyle(.secondary)
                }
            }
            // The search field.
            TextField(text: $query, prompt: Text("Search for a city or time zone", bundle: .module)) {
                // The label.
                Text("Add a city", bundle: .module)
            }
            // Results, when something is typed.
            ForEach(CitySearch.matches(for: query, in: entries)) { match in
                // One result.
                resultRow(match, isAdded: cities.contains { $0.timeZoneID == match.timeZoneID })
            }
        }
        // Build the search index the first time the user types.
        .onChange(of: query) {
            // Only once.
            if entries.isEmpty { entries = CitySearch.entries() }
        }
    }

    /// A saved city: name, zone, offset, and move and remove buttons.
    /// - Parameters:
    ///   - city: The city.
    ///   - index: Its place in the list.
    ///   - count: How many cities there are.
    private func savedRow(_ city: WorldCity, index: Int, count: Int) -> some View {
        // Name on the left, buttons on the right.
        HStack {
            // Name and details.
            VStack(alignment: .leading, spacing: 2) {
                // The name.
                Text(city.name)
                // Its region and how far ahead or behind it is.
                Text(details(for: city))
                    // Small.
                    .font(.caption)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // Push the buttons right.
            Spacer()
            // Move up.
            Button {
                // One place earlier.
                move(from: index, by: -1)
            } label: {
                // An up chevron.
                Image(systemName: "chevron.up")
            }
            // Borderless, like a list control.
            .buttonStyle(.borderless)
            // Not for the first city.
            .disabled(index == 0)
            // Named for VoiceOver and the tooltip.
            .help(Text("Move up", bundle: .module))
            // Move down.
            Button {
                // One place later.
                move(from: index, by: 1)
            } label: {
                // A down chevron.
                Image(systemName: "chevron.down")
            }
            // Borderless, like a list control.
            .buttonStyle(.borderless)
            // Not for the last city.
            .disabled(index == count - 1)
            // Named for VoiceOver and the tooltip.
            .help(Text("Move down", bundle: .module))
            // Remove.
            Button {
                // Take it off the list.
                remove(city)
            } label: {
                // A minus in a circle.
                Image(systemName: "minus.circle")
            }
            // Borderless, like a list control.
            .buttonStyle(.borderless)
            // Named for VoiceOver and the tooltip.
            .help(Text("Remove \(city.name)", bundle: .module))
        }
    }

    /// A search result with an Add button.
    /// - Parameters:
    ///   - match: The time zone found.
    ///   - isAdded: Whether it's already on the list.
    private func resultRow(_ match: CityMatch, isAdded: Bool) -> some View {
        // Name on the left, button on the right.
        HStack {
            // Name and details.
            VStack(alignment: .leading, spacing: 2) {
                // The city.
                Text(match.city)
                // Region and zone name, e.g. "America · Eastern Time".
                Text([match.region, match.zoneName].filter { !$0.isEmpty }.joined(separator: " · "))
                    // Small.
                    .font(.caption)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // Push the button right.
            Spacer()
            // Add it.
            Button {
                // Append it and clear the search.
                add(match)
            } label: {
                // "Added" once it's on the list.
                if isAdded {
                    // Already there.
                    Text("Added", bundle: .module)
                } else {
                    // Not yet.
                    Text("Add", bundle: .module)
                }
            }
            // Once is enough.
            .disabled(isAdded)
        }
    }

    /// "Asia · +17 h" for a saved city.
    /// - Parameter city: The city.
    private func details(for city: WorldCity) -> String {
        // Its region, from the identifier.
        let region = CitySearch.region(for: city.timeZoneID)
        // A zone macOS no longer knows.
        guard let zone = city.timeZone else { return String(localized: "Unknown time zone", bundle: .module) }
        // How far ahead or behind it is now.
        let offset = WorldClockFormat.offsetLabel(
            seconds: WorldClockFormat.offset(Date(), in: zone, from: .current))
        // Region first when there is one.
        return [region, offset].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Saves a new city list.
    /// - Parameter cities: The cities in order.
    private func save(_ cities: [WorldCity]) {
        // As JSON in one setting.
        settings[WorldClockSettings.cities] = WorldCityList.encode(cities)
    }

    /// Adds a search result to the end of the list.
    /// - Parameter match: The time zone found.
    private func add(_ match: CityMatch) {
        // The current list.
        var cities = WorldCityList.decode(settings[WorldClockSettings.cities])
        // Never twice.
        guard !cities.contains(where: { $0.timeZoneID == match.timeZoneID }) else { return }
        // Named after the city part.
        cities.append(WorldCity(timeZoneID: match.timeZoneID, name: match.city))
        // Save.
        save(cities)
        // Clear the search for the next one.
        query = ""
    }

    /// Removes a city.
    /// - Parameter city: The city.
    private func remove(_ city: WorldCity) {
        // The current list without it.
        let cities = WorldCityList.decode(settings[WorldClockSettings.cities]).filter { $0.id != city.id }
        // Save.
        save(cities)
        // The pill falls back to the first city if it showed this one.
        if settings[WorldClockSettings.pillCity] == city.timeZoneID { settings.reset(WorldClockSettings.pillCity) }
    }

    /// Moves a city one place up or down.
    /// - Parameters:
    ///   - index: Its place.
    ///   - offset: -1 for up, 1 for down.
    private func move(from index: Int, by offset: Int) {
        // The current list.
        var cities = WorldCityList.decode(settings[WorldClockSettings.cities])
        // Where it goes.
        let target = index + offset
        // Both places must exist.
        guard cities.indices.contains(index), cities.indices.contains(target) else { return }
        // Swap the two.
        cities.swapAt(index, target)
        // Save.
        save(cities)
    }
}
