// Foundation provides TimeInterval and Date.
import Foundation
// NotchKit provides SettingKey.
import NotchKit

/// Weather settings (CAL-11).
enum WeatherSettings {
    /// The place picked in Settings, as JSON (`WeatherPlace`); empty until the user picks one.
    static let place = SettingKey<String>("weather.place", default: "")
    /// Which unit temperatures show in.
    static let unit = SettingKey<TemperatureUnit>("weather.unit", default: .system)
}

/// When the Weather card may go to the network. Pure, so every rule is tested.
enum WeatherRefreshPolicy {
    /// Data younger than this is fresh enough (weather is fetched every 30 minutes at most).
    static let maximumAge: TimeInterval = 30 * 60
    /// The shortest wait between tries, so a failing server isn't asked on every glance.
    static let retryInterval: TimeInterval = 60

    /// Whether to fetch now: a place is set, the card is on screen, nothing is loading, the data
    /// is missing or older than 30 minutes, and the last try wasn't a moment ago.
    /// - Parameters:
    ///   - hasPlace: Whether the user picked a place.
    ///   - isVisible: Whether the card is on screen.
    ///   - isLoading: Whether a request is under way.
    ///   - fetched: When the shown data was fetched, if any.
    ///   - attempted: When the last request started, if any.
    ///   - now: The moment to judge at.
    static func shouldFetch(
        hasPlace: Bool, isVisible: Bool, isLoading: Bool, fetched: Date?, attempted: Date?, now: Date
    ) -> Bool {
        // Nothing to ask about, nobody looking, or already asking.
        guard hasPlace, isVisible, !isLoading else { return false }
        // Fresh data needs no request.
        if let fetched, now.timeIntervalSince(fetched) < maximumAge { return false }
        // A try a moment ago (which failed, or the data would be fresh) waits a little.
        if let attempted, now.timeIntervalSince(attempted) < retryInterval { return false }
        // Go.
        return true
    }
}
