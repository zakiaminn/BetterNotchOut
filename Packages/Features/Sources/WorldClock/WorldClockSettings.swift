// NotchKit provides SettingKey.
import NotchKit

/// World clock settings (CAL-10).
enum WorldClockSettings {
    /// The cities, in order, as JSON (`WorldCityList`).
    static let cities = SettingKey<String>("worldclock.cities", default: "")
    /// Show one city's time beside the notch.
    static let pillClock = SettingKey<Bool>("worldclock.pillClock", default: false)
    /// The time zone identifier of the city beside the notch; empty means the first city.
    static let pillCity = SettingKey<String>("worldclock.pillCity", default: "")
}
