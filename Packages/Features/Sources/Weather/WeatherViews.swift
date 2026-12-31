// Foundation provides Date formatting.
import Foundation
// NotchKit provides HomeCardSpan and SettingsStore.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// What the card reads from a report.
extension WeatherReport {
    /// Today's forecast, if the report has days.
    var today: WeatherDay? {
        // The first day is today in the place's zone.
        days.first
    }

    /// Up to five days after today.
    var upcoming: [WeatherDay] {
        // Skip today, keep five.
        Array(days.dropFirst().prefix(5))
    }

    /// The current condition.
    var condition: WeatherCondition {
        // From the WMO code.
        WeatherCondition(code: code)
    }
}

/// The Weather card: what fits its size, over a still sky gradient.
struct WeatherCardView: View {
    /// What to show.
    let model: WeatherModel
    /// Typed preferences (the place and the unit).
    let settings: SettingsStore
    /// The card's size on the Home grid.
    let span: HomeCardSpan
    /// Told when the card comes on screen (true) and goes away (false), which is when it may fetch.
    let onVisibility: @MainActor (Bool) -> Void

    /// The content, the sky, and the visibility reports.
    var body: some View {
        // What to show for the current state.
        content
            // Fill the card.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The sky, out to the card's rounded edge (the card pads its content by 8 points).
            .background {
                // Only once there's weather to match.
                if let report = model.report {
                    // The gradient.
                    WeatherSkyView(sky: report.condition.sky, isDay: report.isDay)
                        // Past the card's padding.
                        .padding(-8)
                }
            }
            // On screen: the feature may fetch.
            .onAppear { onVisibility(true) }
            // Off screen: it mustn't.
            .onDisappear { onVisibility(false) }
    }

    /// The report, a hint, or a spinner.
    @ViewBuilder private var content: some View {
        // The saved place.
        let place = WeatherPlace.decode(settings[WeatherSettings.place])
        // The unit to show.
        let unit = settings[WeatherSettings.unit].resolved()
        // Pick by state.
        if let place {
            // Weather to show.
            if let report = model.report {
                // The report at the card's size.
                WeatherReportView(
                    report: report, place: place, unit: unit, detail: WeatherFormat.detail(for: span))
            } else if model.failed {
                // The request failed and there's nothing older.
                WeatherHintView(
                    systemImage: "exclamationmark.icloud",
                    text: String(localized: "Couldn't load the weather.", bundle: .texts))
            } else {
                // Waiting for the first answer.
                ProgressView()
                    // Small.
                    .controlSize(.small)
                    // Centered.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            // No place yet.
            WeatherHintView(
                systemImage: "location.magnifyingglass",
                text: String(localized: "Click to choose a city in Settings.", bundle: .texts)
            )
            // There.
            .opensSettings(at: WeatherFeature.settingsPlace("place"))
        }
    }
}

/// The card's background: a gradient by sky and time of day, faint enough to read white text on.
struct WeatherSkyView: View {
    /// The kind of sky.
    let sky: WeatherSky
    /// Whether the sun is up.
    let isDay: Bool

    /// A still top-to-bottom gradient.
    var body: some View {
        // The two colors.
        let colors = sky.colors(isDay: isDay)
        // Top to bottom.
        LinearGradient(
            colors: [WeatherSky.color(colors.top), WeatherSky.color(colors.bottom)], startPoint: .top,
            endPoint: .bottom
        )
        // Subtle over the black island.
        .opacity(0.55)
        // Decoration only.
        .accessibilityHidden(true)
    }
}

/// A report laid out for one of the three sizes.
struct WeatherReportView: View {
    /// The weather.
    let report: WeatherReport
    /// Where it is.
    let place: WeatherPlace
    /// The unit to show.
    let unit: UnitTemperature
    /// How much to show.
    let detail: WeatherCardDetail
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The layout for the detail level.
    var body: some View {
        // Pick by size.
        switch detail {
        case .compact:
            // Symbol and temperature, centered.
            compact
        case .standard:
            // The header alone.
            header
        case .full:
            // Header, days ahead, then sun and air.
            VStack(alignment: .leading, spacing: 6) {
                // Now.
                header
                // Five days.
                forecast
                // Push the footer down.
                Spacer(minLength: 0)
                // Sun and air.
                footer
            }
        }
    }

    /// A larger font for the temperature, following the island's text settings.
    /// - Parameter size: The size at 100%.
    private func largeFont(_ size: CGFloat) -> Font {
        // Scaled like the island's own roles.
        Font.system(
            size: (size * theme.textSize.scale * theme.layoutScale).rounded(), weight: .medium,
            design: theme.fontDesign.design)
    }

    /// The current condition's symbol.
    /// - Parameter size: The size at 100%.
    private func symbol(_ size: CGFloat) -> some View {
        // The condition's symbol, sun or moon.
        Image(systemName: report.condition.systemImage(isDay: report.isDay))
            // In color, unless the island is monochrome.
            .symbolRenderingMode(theme.monochrome ? .monochrome : .multicolor)
            // Sized like the temperature beside it.
            .font(largeFont(size))
            // White where the symbol has no color of its own.
            .foregroundStyle(theme.primary)
    }

    /// One cell: the symbol beside the temperature.
    private var compact: some View {
        // Side by side.
        HStack(spacing: 6) {
            // The symbol.
            symbol(20)
            // The temperature.
            Text(WeatherFormat.temperature(report.temperature, unit: unit))
                // Large.
                .font(largeFont(24))
                // White.
                .foregroundStyle(theme.primary)
                // Digits don't jump.
                .monospacedDigit()
        }
        // Centered in the cell.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One element for VoiceOver.
        .accessibilityElement(children: .ignore)
        // e.g. "Berlin, 4°, Rain".
        .accessibilityLabel(Text(spokenSummary))
    }

    /// The place, the temperature, the condition and today's high and low.
    private var header: some View {
        // Temperature on the left, condition on the right.
        HStack(alignment: .top, spacing: 8) {
            // The place and the temperature.
            VStack(alignment: .leading, spacing: 0) {
                // The place.
                Text(place.name)
                    // Small.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
                // The temperature.
                Text(WeatherFormat.temperature(report.temperature, unit: unit))
                    // Large.
                    .font(largeFont(26))
                    // White.
                    .foregroundStyle(theme.primary)
                    // Digits don't jump.
                    .monospacedDigit()
            }
            // Push the condition right.
            Spacer(minLength: 0)
            // The symbol, the word, the high and low.
            VStack(alignment: .trailing, spacing: 2) {
                // The symbol.
                symbol(16)
                // The word.
                Text(report.condition.word)
                    // Small.
                    .font(theme.font(.caption))
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                // Today's high and low.
                if let today = report.today {
                    // "H 5°  L 1°".
                    Text(WeatherFormat.highLow(high: today.high, low: today.low, unit: unit))
                        // Small.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                        // Digits don't jump.
                        .monospacedDigit()
                        // One line.
                        .lineLimit(1)
                }
            }
        }
        // One element for VoiceOver.
        .accessibilityElement(children: .ignore)
        // The whole header as a sentence.
        .accessibilityLabel(Text(spokenSummary))
    }

    /// Five days ahead, side by side.
    private var forecast: some View {
        // Equal columns.
        HStack(spacing: 4) {
            // Each day.
            ForEach(report.upcoming, id: \.date) { day in
                // Weekday, symbol, high over low.
                VStack(spacing: 2) {
                    // "Fri".
                    Text(day.date.formatted(Date.FormatStyle(timeZone: report.timeZone).weekday(.abbreviated)))
                        // Small.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                    // The day's symbol, always the daytime one.
                    Image(systemName: WeatherCondition(code: day.code).systemImage(isDay: true))
                        // In color, unless monochrome.
                        .symbolRenderingMode(theme.monochrome ? .monochrome : .multicolor)
                        // Body size.
                        .font(theme.font(.body))
                        // White where the symbol has no color.
                        .foregroundStyle(theme.primary)
                        // Room for the tallest symbol.
                        .frame(height: 18)
                    // The high.
                    Text(WeatherFormat.temperature(day.high, unit: unit))
                        // Small.
                        .font(theme.font(.caption))
                        // White.
                        .foregroundStyle(theme.primary)
                    // The low.
                    Text(WeatherFormat.temperature(day.low, unit: unit))
                        // Small.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                }
                // Share the width.
                .frame(maxWidth: .infinity)
                // One element per day for VoiceOver.
                .accessibilityElement(children: .ignore)
                // e.g. "Friday, Rain, high 5°, low 1°".
                .accessibilityLabel(Text(spokenDay(day)))
            }
        }
        // Digits don't jump.
        .monospacedDigit()
    }

    /// Sunrise, sunset and air quality on one line.
    private var footer: some View {
        // Left to right.
        HStack(spacing: 10) {
            // Today's sun times, in the place's zone.
            if let today = report.today {
                // Sunrise.
                if let sunrise = today.sunrise {
                    // The sunrise symbol and the time.
                    Label(time(sunrise), systemImage: "sunrise.fill")
                        // Named for VoiceOver.
                        .accessibilityLabel(Text("Sunrise \(time(sunrise))", bundle: .texts))
                }
                // Sunset.
                if let sunset = today.sunset {
                    // The sunset symbol and the time.
                    Label(time(sunset), systemImage: "sunset.fill")
                        // Named for VoiceOver.
                        .accessibilityLabel(Text("Sunset \(time(sunset))", bundle: .texts))
                }
            }
            // Push the air quality right.
            Spacer(minLength: 0)
            // Air quality, when Open-Meteo has it.
            if let index = report.airQuality {
                // The band.
                let level = AirQualityLevel(index: index)
                // A colored dot, the index and the word.
                HStack(spacing: 4) {
                    // The band's color.
                    Circle()
                        // Its color.
                        .fill(theme.monochrome ? theme.primary : level.color)
                        // Small.
                        .frame(width: 6, height: 6)
                    // "AQI 26 · Good".
                    Text("AQI \(index) · \(level.word)", bundle: .texts)
                }
                // One element for VoiceOver.
                .accessibilityElement(children: .combine)
            }
        }
        // Small.
        .font(theme.font(.caption))
        // Dimmed.
        .foregroundStyle(theme.secondary)
        // One line.
        .lineLimit(1)
        // Digits don't jump.
        .monospacedDigit()
    }

    /// A time of day in the place's own zone.
    /// - Parameter date: The moment.
    private func time(_ date: Date) -> String {
        // Hours and minutes there.
        date.formatted(Date.FormatStyle(timeZone: report.timeZone).hour().minute())
    }

    /// The header read as one sentence.
    private var spokenSummary: String {
        // The place, the temperature and the condition.
        var parts = [place.name, WeatherFormat.temperature(report.temperature, unit: unit), report.condition.word]
        // Today's range.
        if let today = report.today {
            // "H 5°  L 1°".
            parts.append(WeatherFormat.highLow(high: today.high, low: today.low, unit: unit))
        }
        // Comma-separated.
        return parts.joined(separator: ", ")
    }

    /// One forecast day read as a sentence.
    /// - Parameter day: The day.
    private func spokenDay(_ day: WeatherDay) -> String {
        // The full weekday name.
        let weekday = day.date.formatted(Date.FormatStyle(timeZone: report.timeZone).weekday(.wide))
        // The condition.
        let word = WeatherCondition(code: day.code).word
        // The range.
        let range = WeatherFormat.highLow(high: day.high, low: day.low, unit: unit)
        // Comma-separated.
        return [weekday, word, range].joined(separator: ", ")
    }
}

/// A symbol and a line of text, centered: the card's empty and error states.
struct WeatherHintView: View {
    /// The symbol.
    let systemImage: String
    /// The text.
    let text: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Centered column.
    var body: some View {
        // Symbol over text.
        VStack(spacing: 4) {
            // The symbol.
            Image(systemName: systemImage)
                // Body size.
                .font(theme.font(.body))
            // The text.
            Text(text)
                // Small.
                .font(theme.font(.caption))
                // Centered lines.
                .multilineTextAlignment(.center)
        }
        // Dimmed.
        .foregroundStyle(theme.secondary)
        // Fill the card, centered.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
