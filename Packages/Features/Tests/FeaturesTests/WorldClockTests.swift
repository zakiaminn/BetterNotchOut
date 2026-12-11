// Foundation provides Date, TimeZone and Locale.
import Foundation
// NotchKit provides HomeCardSpan, the context and the registries.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import WorldClock

/// The world clock's formatting, offsets, search and pill clock (CAL-10).
@MainActor
@Suite("World clock")
struct WorldClockTests {
    /// US English, so formatted text is predictable.
    let locale = Locale(identifier: "en_US")

    /// A time zone by identifier; GMT if the test machine lacks it, so a typo fails an expectation.
    /// - Parameter identifier: The identifier.
    func zone(_ identifier: String) -> TimeZone {
        // Look it up.
        TimeZone(identifier: identifier) ?? .gmt
    }

    /// A moment from UTC parts.
    /// - Parameters:
    ///   - day: Day of December 2026.
    ///   - hour: Hour, UTC.
    ///   - minute: Minute.
    ///   - second: Second.
    func december(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        // A Gregorian calendar in UTC.
        var calendar = Calendar(identifier: .gregorian)
        // UTC.
        calendar.timeZone = .gmt
        // Build the date.
        let components = DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second)
        // Fall back to the epoch only to avoid a force unwrap.
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    /// Times follow the city's zone and the chosen hour cycle; the pill leaves out AM/PM.
    @Test func formatsTimes() {
        // Noon UTC.
        let noon = december(11, 12, 5)
        // Tokyo is nine hours ahead: 21:05.
        #expect(WorldClockFormat.time(noon, in: zone("Asia/Tokyo"), hourCycle: .twentyFour, locale: locale) == "21:05")
        // The 12-hour form.
        let twelve = WorldClockFormat.time(noon, in: zone("Asia/Tokyo"), hourCycle: .twelve, locale: locale)
        // Has the hour and minute.
        #expect(twelve.contains("9:05"))
        // And the day period.
        #expect(twelve.contains("PM"))
        // The pill's form drops the day period.
        let pill = WorldClockFormat.time(
            noon, in: zone("Asia/Tokyo"), hourCycle: .twelve, showsDayPeriod: false, locale: locale)
        // Just the time.
        #expect(pill == "9:05")
    }

    /// Day differences read as tomorrow, yesterday or nothing.
    @Test func dayDifferences() {
        // 20:00 UTC: noon in Los Angeles, 05:00 the next day in Tokyo.
        let moment = december(11, 20)
        // Tokyo is a day ahead of Los Angeles.
        #expect(WorldClockFormat.dayDifference(moment, in: zone("Asia/Tokyo"), from: zone("America/Los_Angeles")) == 1)
        // And Los Angeles a day behind Tokyo.
        #expect(
            WorldClockFormat.dayDifference(moment, in: zone("America/Los_Angeles"), from: zone("Asia/Tokyo")) == -1)
        // London is on the same day as Los Angeles.
        #expect(
            WorldClockFormat.dayDifference(moment, in: zone("Europe/London"), from: zone("America/Los_Angeles")) == 0)
        // Kiritimati (UTC+14) and Pago Pago (UTC−11) can be two days apart.
        #expect(
            WorldClockFormat.dayDifference(
                december(11, 10, 30), in: zone("Pacific/Kiritimati"), from: zone("Pacific/Pago_Pago"))
                == 2)
        // Labels.
        #expect(WorldClockFormat.dayLabel(0) == nil)
        // One day ahead.
        #expect(WorldClockFormat.dayLabel(1) == "Tomorrow")
        // One day behind.
        #expect(WorldClockFormat.dayLabel(-1) == "Yesterday")
        // Two ahead.
        #expect(WorldClockFormat.dayLabel(2) == "+2 days")
    }

    /// Offsets count hours and leftover minutes, ahead or behind, and follow daylight saving.
    @Test func offsets() {
        // A December moment.
        let winter = december(11, 12)
        // Tokyo is 17 hours ahead of Los Angeles in winter.
        let tokyo = WorldClockFormat.offset(winter, in: zone("Asia/Tokyo"), from: zone("America/Los_Angeles"))
        // 17 hours.
        #expect(tokyo == 17 * 3600)
        // Labelled with a plus.
        #expect(WorldClockFormat.offsetLabel(seconds: tokyo) == "+17 h")
        // New York is five hours behind London in winter.
        #expect(WorldClockFormat.offsetLabel(seconds: -5 * 3600) == "−5 h")
        // India is five and a half hours ahead of UTC.
        let india = WorldClockFormat.offset(winter, in: zone("Asia/Kolkata"), from: .gmt)
        // Minutes are kept.
        #expect(WorldClockFormat.offsetLabel(seconds: india) == "+5:30 h")
        // Nepal is 5:45 ahead.
        #expect(WorldClockFormat.offsetLabel(seconds: 5 * 3600 + 45 * 60) == "+5:45 h")
        // No difference.
        #expect(WorldClockFormat.offsetLabel(seconds: 0) == "Same time")
        // A July moment: London on summer time is one hour ahead of UTC.
        let summer = winter.addingTimeInterval(-150 * 86_400)
        // Daylight saving counts.
        #expect(WorldClockFormat.offset(summer, in: zone("Europe/London"), from: .gmt) == 3600)
    }

    /// The pill's timer aims just past the next minute boundary, never more than a minute away.
    @Test func nextMinute() {
        // 12:05:20 UTC.
        let moment = december(11, 12, 5, 20)
        // Forty seconds to 12:06, plus the margin.
        #expect(
            abs(WorldClockFormat.secondsToNextMinute(after: moment) - (40 + WorldClockFormat.boundaryMargin)) < 0.001)
        // Exactly on a boundary: a whole minute to the next.
        let boundary = december(11, 12, 6)
        // Sixty seconds plus the margin.
        #expect(
            abs(WorldClockFormat.secondsToNextMinute(after: boundary) - (60 + WorldClockFormat.boundaryMargin)) < 0.001)
        // Half a second before a boundary.
        let late = boundary.addingTimeInterval(-0.5)
        // Half a second plus the margin.
        #expect(
            abs(WorldClockFormat.secondsToNextMinute(after: late) - (0.5 + WorldClockFormat.boundaryMargin)) < 0.001)
    }

    /// The card shows one city per cell, at most four.
    @Test func cardCounts() {
        // One cell, one city.
        #expect(WorldClockFormat.visibleCount(for: .small) == 1)
        // Two cells, two cities.
        #expect(WorldClockFormat.visibleCount(for: .wide) == 2)
        // Four cells, four cities.
        #expect(WorldClockFormat.visibleCount(for: .large) == 4)
        // Eight cells still four.
        #expect(WorldClockFormat.visibleCount(for: HomeCardSpan(columns: 4, rows: 2)) == 4)
    }

    /// City names come from identifiers; search ranks city prefixes first and also finds regions
    /// and localized zone names.
    @Test func searchesCities() {
        // Underscores become spaces.
        #expect(CitySearch.cityName(for: "America/New_York") == "New York")
        // Nested identifiers keep their region.
        #expect(CitySearch.region(for: "America/Argentina/Buenos_Aires") == "America, Argentina")
        // Identifiers without a region.
        #expect(CitySearch.cityName(for: "UTC") == "UTC")
        // A small index.
        let entries = CitySearch.entries(
            identifiers: [
                "America/New_York", "Asia/Tokyo", "America/Los_Angeles", "Europe/London", "America/Sao_Paulo",
            ],
            locale: locale)
        // A city prefix.
        #expect(CitySearch.matches(for: "tok", in: entries, locale: locale).map(\.timeZoneID) == ["Asia/Tokyo"])
        // Case and accents don't matter.
        #expect(CitySearch.matches(for: "SÃO", in: entries, locale: locale).map(\.timeZoneID) == ["America/Sao_Paulo"])
        // Inside a city's name.
        #expect(CitySearch.matches(for: "york", in: entries, locale: locale).map(\.timeZoneID) == ["America/New_York"])
        // A region finds every city in it, alphabetically.
        #expect(
            CitySearch.matches(for: "america", in: entries, locale: locale).map(\.city) == [
                "Los Angeles", "New York", "Sao Paulo",
            ])
        // A localized zone name ("Pacific Time") finds Los Angeles.
        #expect(
            CitySearch.matches(for: "pacific", in: entries, locale: locale).map(\.timeZoneID) == ["America/Los_Angeles"]
        )
        // Blank queries find nothing.
        #expect(CitySearch.matches(for: "  ", in: entries, locale: locale).isEmpty)
        // The real list is searchable.
        #expect(
            CitySearch.matches(for: "paris", in: CitySearch.entries(locale: locale), locale: locale).first?.timeZoneID
                == "Europe/Paris")
    }

    /// The city list survives a round trip through its setting, and damaged values read as empty.
    @Test func cityListCoding() {
        // Two cities.
        let cities = [WorldCity(timeZoneID: "Asia/Tokyo", name: "Tokyo"), WorldCity(timeZoneID: "UTC", name: "UTC")]
        // Round trip.
        #expect(WorldCityList.decode(WorldCityList.encode(cities)) == cities)
        // Nothing saved.
        #expect(WorldCityList.decode("").isEmpty)
        // Garbage.
        #expect(WorldCityList.decode("{nope").isEmpty)
    }

    /// The pill clock shows only while switched on, follows the chosen city, and leaves nothing
    /// behind when the feature stops.
    @Test func pillClock() async throws {
        // A throwaway defaults domain.
        let suite = "WorldClockTests.\(UUID().uuidString)"
        // Fresh settings.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        // Where status items go.
        let status = StatusRegistry()
        // The feature's context.
        let context = FeatureContext(
            featureID: WorldClockFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            status: status)
        // Two cities.
        settings[WorldClockSettings.cities] = WorldCityList.encode([
            WorldCity(timeZoneID: "Asia/Tokyo", name: "Tokyo"), WorldCity(timeZoneID: "Europe/London", name: "London"),
        ])
        // The feature.
        let feature = WorldClockFeature(context: context)
        // Start it.
        try await feature.start()
        // Off by default: no item, no timer.
        #expect(status.items.isEmpty)
        // No timer either.
        #expect(context.resources.count(of: .timer) == 0)
        // Switch the pill on.
        settings[WorldClockSettings.pillClock] = true
        // One item, for the first city.
        #expect(status.items.map(\.id) == [WorldClockFeature.pillID])
        // Named after Tokyo.
        #expect(status.items.first?.accessibilityLabel.hasPrefix("Tokyo") == true)
        // One one-shot timer.
        #expect(context.resources.count(of: .timer) == 1)
        // Choose London.
        settings[WorldClockSettings.pillCity] = "Europe/London"
        // Still one item, now London.
        #expect(status.items.first?.accessibilityLabel.hasPrefix("London") == true)
        // Still one timer.
        #expect(context.resources.count(of: .timer) == 1)
        // Switch it off.
        settings[WorldClockSettings.pillClock] = false
        // Gone.
        #expect(status.items.isEmpty)
        // And the timer.
        #expect(context.resources.count(of: .timer) == 0)
        // Stop.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
        // Clean up the defaults domain.
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}
