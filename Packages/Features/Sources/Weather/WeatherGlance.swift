// Foundation provides units.
import Foundation
// NotchKit provides what widgets can show.
import NotchKit

extension WeatherModel {
    /// The weather, for the lock screen and the desktop widgets; nil until there's a report.
    /// - Parameters:
    ///   - place: Where.
    ///   - unit: The unit for temperatures.
    func glance(place: WeatherPlace?, unit: UnitTemperature) -> WeatherGlance? {
        // A report for a place.
        guard let report, let place else { return nil }
        // The sky now.
        let condition = WeatherCondition(code: report.code)
        // Each temperature as text.
        func text(_ celsius: Double) -> String { WeatherFormat.temperature(celsius, unit: unit) }
        // Its parts.
        return WeatherGlance(
            place: place.name, temperature: text(report.temperature), condition: condition.word,
            systemImage: condition.systemImage(isDay: report.isDay), high: report.days.first.map { text($0.high) },
            low: report.days.first.map { text($0.low) },
            days: report.days.map { day in
                // As by day.
                WeatherGlance.Day(
                    date: day.date, systemImage: WeatherCondition(code: day.code).systemImage(isDay: true),
                    high: text(day.high), low: text(day.low))
            }, sunrises: report.days.compactMap(\.sunrise), sunsets: report.days.compactMap(\.sunset),
            timeZone: report.timeZone)
    }
}
