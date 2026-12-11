// Foundation provides date formatting and locales.
import Foundation
// NotchUI provides the theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The time and date on the closed pill of a display without a notch (LOOK-05).
///
/// It redraws once a minute through `TimelineView`, which wakes the app only on the minute.
struct PillClockView: View {
    /// 12- or 24-hour time, or the system's choice.
    let hourCycle: ClockHourCycle
    /// Which date, if any, comes before the time.
    let dateStyle: ClockDateStyle
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// The date and time, one line.
    var body: some View {
        // Redraw on each new minute.
        TimelineView(.everyMinute) { context in
            // The formatted text.
            Text(ClockFormat.string(for: context.date, hourCycle: hourCycle, dateStyle: dateStyle))
                // Pill text.
                .font(theme.font(.pill))
                // Digits don't jump around.
                .monospacedDigit()
                // One line; shrink a little before cutting off.
                .lineLimit(1)
                // Allow a small shrink.
                .minimumScaleFactor(0.8)
                // White on the island.
                .foregroundStyle(theme.primary)
        }
    }
}

/// Formats the pill clock's text. Pure, so it's unit-tested.
enum ClockFormat {
    /// The clock text for a moment.
    /// - Parameters:
    ///   - date: The moment.
    ///   - hourCycle: 12- or 24-hour time, or the locale's choice.
    ///   - dateStyle: Which date, if any, comes before the time.
    ///   - locale: The locale; the user's by default.
    static func string(
        for date: Date, hourCycle: ClockHourCycle, dateStyle: ClockDateStyle, locale: Locale = .autoupdatingCurrent
    ) -> String {
        // The locale with the hour cycle forced when the user chose one.
        let locale = Self.locale(locale, hourCycle: hourCycle)
        // The time part.
        let time = date.formatted(Date.FormatStyle(locale: locale).hour().minute())
        // The date part, if any.
        let datePart: String? =
            switch dateStyle {
            // Time only.
            case .none: nil
            // "Thu".
            case .weekday: date.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated))
            // "Thu 10".
            case .weekdayAndDay: date.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated).day())
            // "Dec 10".
            case .monthAndDay: date.formatted(Date.FormatStyle(locale: locale).month(.abbreviated).day())
            // "Thu, Dec 10".
            case .full:
                date.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated).month(.abbreviated).day())
            }
        // Date, two spaces, time.
        return [datePart, time].compactMap { $0 }.joined(separator: "  ")
    }

    /// A locale with its hour cycle replaced when the user picked one.
    /// - Parameters:
    ///   - base: The locale to start from.
    ///   - hourCycle: The user's choice.
    static func locale(_ base: Locale, hourCycle: ClockHourCycle) -> Locale {
        // The locale's parts, to change one of them.
        var components = Locale.Components(locale: base)
        // Apply the choice.
        switch hourCycle {
        // Keep the locale's own.
        case .system: return base
        // 1–12 with AM/PM.
        case .twelve: components.hourCycle = .oneToTwelve
        // 0–23.
        case .twentyFour: components.hourCycle = .zeroToTwentyThree
        }
        // Build the changed locale.
        return Locale(components: components)
    }
}
