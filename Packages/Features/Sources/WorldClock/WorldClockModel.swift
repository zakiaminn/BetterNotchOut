// Foundation provides TimeZone, Calendar, date formatting and JSON coding.
import Foundation
// NotchKit provides ClockHourCycle and HomeCardSpan.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// One city on the world clock: a time zone and the name the user sees (CAL-10).
struct WorldCity: Codable, Hashable, Sendable, Identifiable {
    /// The time zone identifier, e.g. "Asia/Tokyo".
    let timeZoneID: String
    /// The name shown on the card, e.g. "Tokyo".
    var name: String

    /// The time zone identifies the city, so a zone is on the list once.
    var id: String {
        // The identifier.
        timeZoneID
    }

    /// The time zone, or nil when macOS no longer knows the identifier.
    var timeZone: TimeZone? {
        // Foundation looks it up.
        TimeZone(identifier: timeZoneID)
    }
}

/// Reads and writes the city list, which is saved as JSON in one setting.
enum WorldCityList {
    /// The cities in saved order; an empty or unreadable value is an empty list.
    /// - Parameter json: The saved JSON.
    static func decode(_ json: String) -> [WorldCity] {
        // Nothing saved yet.
        guard !json.isEmpty else { return [] }
        // A damaged value reads as no cities rather than failing.
        return (try? JSONDecoder().decode([WorldCity].self, from: Data(json.utf8))) ?? []
    }

    /// The cities as JSON, for saving.
    /// - Parameter cities: The cities in order.
    static func encode(_ cities: [WorldCity]) -> String {
        // Encode; a failure (which plain strings can't cause) saves an empty list.
        guard let data = try? JSONEncoder().encode(cities) else { return "" }
        // JSON is UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }
}

/// Times, day differences and offsets for the world clock. Pure, so every rule is tested.
enum WorldClockFormat {
    /// The most cities the Home card shows.
    static let cardLimit = 4
    /// A small margin after the minute boundary, so the pill never redraws a hair early.
    static let boundaryMargin: TimeInterval = 0.05

    /// The time in a zone, e.g. "21:05" or "9:05 PM".
    /// - Parameters:
    ///   - date: The moment.
    ///   - zone: The city's time zone.
    ///   - hourCycle: 12- or 24-hour time, or the locale's choice.
    ///   - showsDayPeriod: Whether 12-hour times keep "AM"/"PM" (the narrow pill leaves it out).
    ///   - locale: The locale; the user's by default.
    static func time(
        _ date: Date, in zone: TimeZone, hourCycle: ClockHourCycle, showsDayPeriod: Bool = true,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        // The locale with the user's hour cycle applied.
        let locale = Self.locale(locale, hourCycle: hourCycle)
        // With the day period: the locale's own hours and minutes.
        if showsDayPeriod {
            // Formatted in the city's zone.
            return date.formatted(Date.FormatStyle(locale: locale, timeZone: zone).hour().minute())
        }
        // Without it, a formatter with the locale's pattern minus the day period ("h:mm a" → "h:mm";
        // the format style pads the hour to "09:05" when told to omit it).
        let formatter = DateFormatter()
        // The locale, for digits and separators.
        formatter.locale = locale
        // The city's zone.
        formatter.timeZone = zone
        // The pattern.
        formatter.dateFormat = pillPattern(locale: locale)
        // Format it.
        return formatter.string(from: date)
    }

    /// The locale's hours-and-minutes pattern without the day period: "h:mm" for US English,
    /// "HH:mm" for German, "H.mm" for Finnish.
    /// - Parameter locale: The locale, with the hour cycle already applied.
    static func pillPattern(locale: Locale) -> String {
        // "j" asks for the locale's preferred hour cycle.
        let pattern = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: locale) ?? "HH:mm"
        // Drop the day period fields ("a", "b", "B") and the space they leave.
        return String(pattern.filter { !"abB".contains($0) }).trimmingCharacters(in: .whitespaces)
    }

    /// A locale with its hour cycle replaced when the user picked one in Settings → Look.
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

    /// How many calendar days the city is ahead of the Mac: 1 for tomorrow, -1 for yesterday.
    /// - Parameters:
    ///   - date: The moment.
    ///   - zone: The city's time zone.
    ///   - home: The Mac's time zone.
    static func dayDifference(_ date: Date, in zone: TimeZone, from home: TimeZone) -> Int {
        // A Gregorian calendar to read the day in each zone.
        var calendar = Calendar(identifier: .gregorian)
        // The city's zone first.
        calendar.timeZone = zone
        // The city's year, month and day.
        let there = calendar.dateComponents([.year, .month, .day], from: date)
        // Then the Mac's zone.
        calendar.timeZone = home
        // The Mac's year, month and day.
        let here = calendar.dateComponents([.year, .month, .day], from: date)
        // Compare both days in one fixed zone so daylight saving can't shift them.
        calendar.timeZone = .gmt
        // Both days as midnights in that zone.
        guard let thereDay = calendar.date(from: there), let hereDay = calendar.date(from: here) else { return 0 }
        // Whole days between them.
        return calendar.dateComponents([.day], from: hereDay, to: thereDay).day ?? 0
    }

    /// "Tomorrow", "Yesterday" or "+2 days"; nil on the same day, which needs no label.
    /// - Parameter difference: Days ahead of the Mac.
    static func dayLabel(_ difference: Int) -> String? {
        // Pick by the difference.
        switch difference {
        // Same day: nothing to say.
        case 0: return nil
        // One day ahead.
        case 1: return String(localized: "Tomorrow", bundle: .module)
        // One day behind.
        case -1: return String(localized: "Yesterday", bundle: .module)
        // Further ahead (only across the date line's extremes).
        case 2...: return String(localized: "+\(difference) days", bundle: .module)
        // Further behind.
        default: return String(localized: "−\(-difference) days", bundle: .module)
        }
    }

    /// Seconds the city's clock is ahead of the Mac's at a moment; negative when behind.
    /// - Parameters:
    ///   - date: The moment (daylight saving makes the offset change over the year).
    ///   - zone: The city's time zone.
    ///   - home: The Mac's time zone.
    static func offset(_ date: Date, in zone: TimeZone, from home: TimeZone) -> Int {
        // Each zone's distance from UTC at that moment, subtracted.
        zone.secondsFromGMT(for: date) - home.secondsFromGMT(for: date)
    }

    /// "Same time", "+9 h", "−5 h" or "+5:30 h".
    /// - Parameter seconds: Seconds ahead of the Mac.
    static func offsetLabel(seconds: Int) -> String {
        // No difference.
        guard seconds != 0 else { return String(localized: "Same time", bundle: .module) }
        // A real minus sign reads better than a hyphen.
        let sign = seconds > 0 ? "+" : "−"
        // Whole minutes of difference.
        let minutes = abs(seconds) / 60
        // Hours and the minutes left over (India is 5:30 ahead of UTC, Nepal 5:45).
        let amount =
            minutes % 60 == 0 ? "\(minutes / 60)" : "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
        // e.g. "+9 h".
        return String(localized: "\(sign)\(amount) h", bundle: .module)
    }

    /// Seconds from a moment to just after the next minute boundary, so a one-shot timer can wake
    /// the pill clock once a minute instead of ticking every second.
    /// - Parameter date: The moment.
    static func secondsToNextMinute(after date: Date) -> TimeInterval {
        // Seconds since the reference date, whose minutes line up with every zone's minutes.
        let seconds = date.timeIntervalSinceReferenceDate
        // The next whole minute.
        let next = ((seconds / 60).rounded(.down) + 1) * 60
        // The wait, plus a small margin.
        return next - seconds + boundaryMargin
    }

    /// How many cities a card of a size shows: one per cell, at most four.
    /// - Parameter span: The card's size.
    static func visibleCount(for span: HomeCardSpan) -> Int {
        // One city per cell, capped.
        min(cardLimit, span.columns * span.rows)
    }
}

/// A time zone offered by the city search.
struct CityMatch: Identifiable, Hashable, Sendable {
    /// The time zone identifier.
    let timeZoneID: String
    /// The city part, e.g. "New York".
    let city: String
    /// The rest of the identifier, e.g. "America" or "America, Argentina".
    let region: String
    /// The zone's localized name, e.g. "Eastern Time"; empty when macOS has none.
    let zoneName: String

    /// The time zone identifies the match.
    var id: String {
        // The identifier.
        timeZoneID
    }
}

/// Searches macOS's time zones by city, identifier and localized zone name (CAL-10).
enum CitySearch {
    /// One searchable time zone, with its text folded once.
    struct Entry: Sendable {
        /// What a result shows.
        let match: CityMatch
        /// The city, folded.
        let foldedCity: String
        /// The identifier with spaces for underscores, folded.
        let foldedIdentifier: String
        /// The localized zone name, folded.
        let foldedZoneName: String
    }

    /// The city part of an identifier: "America/New_York" → "New York".
    /// - Parameter identifier: A time zone identifier.
    static func cityName(for identifier: String) -> String {
        // The last path component, or the whole identifier ("UTC").
        let last = identifier.split(separator: "/").last.map(String.init) ?? identifier
        // Underscores stand for spaces.
        return last.replacingOccurrences(of: "_", with: " ")
    }

    /// The rest of an identifier: "America/Argentina/Buenos_Aires" → "America, Argentina".
    /// - Parameter identifier: A time zone identifier.
    static func region(for identifier: String) -> String {
        // Every component but the city.
        let parts = identifier.split(separator: "/").dropLast()
        // Readable words, comma-separated.
        return parts.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
    }

    /// Lowercased, accent-free text, so "sao" finds "São Paulo".
    /// - Parameters:
    ///   - text: The text.
    ///   - locale: The locale whose case rules apply.
    static func fold(_ text: String, locale: Locale) -> String {
        // Fold case and diacritics.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
    }

    /// The searchable entries for a list of identifiers; built once per search session because
    /// localized zone names are slow to look up.
    /// - Parameters:
    ///   - identifiers: Time zone identifiers.
    ///   - locale: The locale for zone names.
    static func entries(
        identifiers: [String] = TimeZone.knownTimeZoneIdentifiers, locale: Locale = .autoupdatingCurrent
    ) -> [Entry] {
        // One entry per identifier.
        identifiers.map { identifier in
            // The city part.
            let city = cityName(for: identifier)
            // The localized generic name, e.g. "Central European Time".
            let zoneName = TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: locale) ?? ""
            // The match a result shows.
            let match = CityMatch(
                timeZoneID: identifier, city: city, region: region(for: identifier), zoneName: zoneName)
            // Fold everything once.
            return Entry(
                match: match, foldedCity: fold(city, locale: locale),
                foldedIdentifier: fold(identifier.replacingOccurrences(of: "_", with: " "), locale: locale),
                foldedZoneName: fold(zoneName, locale: locale))
        }
    }

    /// The best matches for a query: cities starting with it first, then cities containing it,
    /// then identifiers ("america") and localized zone names ("pacific").
    /// - Parameters:
    ///   - query: What the user typed.
    ///   - entries: The searchable entries.
    ///   - locale: The locale whose case rules apply.
    ///   - limit: The most results.
    static func matches(
        for query: String, in entries: [Entry], locale: Locale = .autoupdatingCurrent, limit: Int = 12
    ) -> [CityMatch] {
        // The query, trimmed and folded like the entries.
        let needle = fold(query.trimmingCharacters(in: .whitespacesAndNewlines), locale: locale)
        // Nothing typed: no results.
        guard !needle.isEmpty else { return [] }
        // Matches with their rank; lower ranks come first.
        var ranked: [(rank: Int, match: CityMatch)] = []
        // Check each entry.
        for entry in entries {
            // How well it matches, if at all.
            let rank: Int
            // A city starting with the query is the best match.
            if entry.foldedCity.hasPrefix(needle) {
                // Best.
                rank = 0
            } else if entry.foldedCity.contains(needle) {
                // The query inside the city's name.
                rank = 1
            } else if entry.foldedIdentifier.contains(needle) {
                // The region, e.g. "europe".
                rank = 2
            } else if entry.foldedZoneName.contains(needle) {
                // The zone's name, e.g. "pacific".
                rank = 3
            } else {
                // No match.
                continue
            }
            // Keep it.
            ranked.append((rank, entry.match))
        }
        // Best rank first, then alphabetically by city.
        let sorted = ranked.sorted { ($0.rank, $0.match.city) < ($1.rank, $1.match.city) }
        // The first few.
        return sorted.prefix(limit).map(\.match)
    }
}

/// What the world clock's views share.
@MainActor
@Observable
final class WorldClockModel {
    /// Bumped when the Mac's time zone or clock changes, so the card redraws at once.
    var revision = 0
}
