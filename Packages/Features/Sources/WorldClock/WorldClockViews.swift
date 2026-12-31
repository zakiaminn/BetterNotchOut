// Foundation provides Date and TimeZone.
import Foundation
// NotchKit provides HomeCardSpan, SettingsStore and the appearance settings.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The World Clock card: one cell per city, up to four, laid out on the card's own grid.
struct WorldClockCardView: View {
    /// Bumped when the time zone or clock changes.
    let model: WorldClockModel
    /// Typed preferences (the cities and the hour cycle).
    let settings: SettingsStore
    /// The card's size on the Home grid.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The cities, or a hint when there are none.
    var body: some View {
        // The cities that fit this size.
        let cities = Array(
            WorldCityList.decode(settings[WorldClockSettings.cities]).prefix(WorldClockFormat.visibleCount(for: span)))
        // Nothing to show yet.
        if cities.isEmpty {
            // Where to add them.
            WorldClockEmptyView()
        } else {
            // Redraw on each new minute, only while the card is on screen.
            TimelineView(.everyMinute) { timeline in
                // The cells.
                grid(cities, now: timeline.date)
            }
            // A time zone or clock change rebuilds the timeline at once.
            .id(model.revision)
        }
    }

    /// The cities in rows as wide as the card.
    /// - Parameters:
    ///   - cities: The cities shown.
    ///   - now: The moment shown.
    private func grid(_ cities: [WorldCity], now: Date) -> some View {
        // As many columns as the card covers, but no more than there are cities.
        let columns = max(1, min(span.columns, cities.count))
        // The cities split into rows.
        let rows = stride(from: 0, to: cities.count, by: columns).map { start in
            // One row's cities.
            Array(cities[start..<min(start + columns, cities.count)])
        }
        // The hour cycle chosen in Settings → Look.
        let hourCycle = settings[AppearanceSettings.clockHourCycle]
        // Rows top to bottom.
        return VStack(alignment: .leading, spacing: 6) {
            // Each row.
            ForEach(rows.indices, id: \.self) { index in
                // Cells side by side.
                HStack(alignment: .top, spacing: 8) {
                    // Each city in the row.
                    ForEach(rows[index]) { city in
                        // One city's time.
                        WorldClockCell(city: city, now: now, hourCycle: hourCycle)
                            // Share the row evenly.
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                // Share the height evenly.
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

/// One city: its name, its time, and how its day and clock differ from the Mac's.
struct WorldClockCell: View {
    /// The city.
    let city: WorldCity
    /// The moment shown.
    let now: Date
    /// 12- or 24-hour time.
    let hourCycle: ClockHourCycle
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Three short lines.
    var body: some View {
        // The city's zone; an identifier macOS dropped shows as the Mac's own zone.
        let zone = city.timeZone ?? .autoupdatingCurrent
        // The Mac's zone, read now so a change shows at once.
        let home = TimeZone.current
        // The time there.
        let time = WorldClockFormat.time(now, in: zone, hourCycle: hourCycle)
        // "Tomorrow", "Yesterday" or nothing.
        let day = WorldClockFormat.dayLabel(WorldClockFormat.dayDifference(now, in: zone, from: home))
        // "+9 h", "−5 h" or "Same time".
        let offset = WorldClockFormat.offsetLabel(seconds: WorldClockFormat.offset(now, in: zone, from: home))
        // Name, time, difference.
        VStack(alignment: .leading, spacing: 1) {
            // The city's name.
            Text(city.name)
                // Small.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // One line.
                .lineLimit(1)
            // The time, the line that matters.
            Text(time)
                // Larger than body text.
                .font(theme.font(.body).weight(.semibold))
                // Digits don't jump between minutes.
                .monospacedDigit()
                // White.
                .foregroundStyle(theme.primary)
                // One line; shrink a little before cutting off.
                .lineLimit(1)
                // Allow a small shrink.
                .minimumScaleFactor(0.7)
            // The day and the offset on one line.
            Text([day, offset].compactMap { $0 }.joined(separator: " · "))
                // Small.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // One line.
                .lineLimit(1)
                // Shrink before cutting off.
                .minimumScaleFactor(0.8)
        }
        // VoiceOver reads the cell as one sentence.
        .accessibilityElement(children: .ignore)
        // e.g. "Tokyo, 21:05, Tomorrow, +17 h".
        .accessibilityLabel(Text([city.name, time, day, offset].compactMap { $0 }.joined(separator: ", ")))
    }
}

/// What the card shows before any city is added.
struct WorldClockEmptyView: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// An icon and a hint.
    var body: some View {
        // Centered column.
        VStack(spacing: 4) {
            // A globe.
            Image(systemName: "globe")
                // Body size.
                .font(theme.font(.body))
                // Dimmed.
                .foregroundStyle(theme.secondary)
            // Where to add cities.
            Text("Click to add cities in Settings.", bundle: .texts)
                // Small.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Centered lines.
                .multilineTextAlignment(.center)
        }
        // Fill the card, centered.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // There.
        .opensSettings(at: WorldClockFeature.settingsPlace("cities"))
    }
}
