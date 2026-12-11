// Foundation provides URL, URLComponents, JSON decoding and TimeZone.
import Foundation
// NotchKit provides HTTPFetching.
import NotchKit

/// A place the user picked in Settings: its name and coordinates (CAL-11).
struct WeatherPlace: Codable, Hashable, Sendable, Identifiable {
    /// The town's name, e.g. "Berlin".
    let name: String
    /// Where it is, e.g. "State of Berlin, Germany"; may be empty.
    let detail: String
    /// Degrees north.
    let latitude: Double
    /// Degrees east.
    let longitude: Double

    /// The coordinates identify a place.
    var id: String {
        // Rounded so the same town found twice matches.
        String(format: "%.3f,%.3f", latitude, longitude)
    }

    /// The saved place, or nil when none is saved or the value is damaged.
    /// - Parameter json: The saved JSON.
    static func decode(_ json: String) -> WeatherPlace? {
        // Nothing saved yet.
        guard !json.isEmpty else { return nil }
        // A damaged value reads as no place.
        return try? JSONDecoder().decode(WeatherPlace.self, from: Data(json.utf8))
    }

    /// The place as JSON, for saving.
    var encoded: String {
        // Encode; a failure (which plain values can't cause) saves nothing.
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        // JSON is UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }
}

/// One day of the forecast, in the place's own time zone.
struct WeatherDay: Equatable, Sendable {
    /// The day's local midnight.
    let date: Date
    /// The WMO weather code for the day.
    let code: Int
    /// The day's high, in °C.
    let high: Double
    /// The day's low, in °C.
    let low: Double
    /// Sunrise, when the sun rises that day.
    let sunrise: Date?
    /// Sunset, when the sun sets that day.
    let sunset: Date?
}

/// Everything the Weather card shows. Temperatures are kept in °C and converted for display, so
/// switching units never needs a new request.
struct WeatherReport: Equatable, Sendable {
    /// The temperature now, in °C.
    let temperature: Double
    /// The WMO weather code now.
    let code: Int
    /// Whether the sun is up at the place now.
    let isDay: Bool
    /// Today first, then the days ahead.
    let days: [WeatherDay]
    /// The place's time zone, for sunrise, sunset and weekday names.
    let timeZone: TimeZone
    /// The US air quality index now, when Open-Meteo has one.
    let airQuality: Int?
    /// When the report was fetched.
    let fetched: Date
}

/// Talks to Open-Meteo, which needs no key (CAL-11). Sends the typed city name when searching and
/// the place's coordinates when fetching, nothing else (PRD §11).
struct OpenMeteoClient: Sendable {
    /// The geocoding search endpoint.
    static let geocodingEndpoint = "https://geocoding-api.open-meteo.com/v1/search"
    /// The forecast endpoint.
    static let forecastEndpoint = "https://api.open-meteo.com/v1/forecast"
    /// The air quality endpoint.
    static let airQualityEndpoint = "https://air-quality-api.open-meteo.com/v1/air-quality"
    /// Today plus five days ahead.
    static let forecastDays = 6

    /// Sends the requests; the real network in the app, fixtures in tests.
    let fetcher: any HTTPFetching

    /// The search URL for a city name.
    /// - Parameters:
    ///   - name: What the user typed.
    ///   - language: The language for place names, e.g. "en".
    static func searchURL(name: String, language: String) -> URL? {
        // The endpoint.
        var components = URLComponents(string: geocodingEndpoint)
        // The name, a handful of results, names in the user's language.
        components?.queryItems = [
            // What was typed.
            URLQueryItem(name: "name", value: name),
            // Enough to pick from.
            URLQueryItem(name: "count", value: "8"),
            // Place names in the user's language.
            URLQueryItem(name: "language", value: language),
            // JSON.
            URLQueryItem(name: "format", value: "json"),
        ]
        // The full URL.
        return components?.url
    }

    /// The forecast URL for a place: current conditions, daily highs and lows, codes, sunrise and
    /// sunset, in the place's own time zone, with times as Unix seconds.
    /// - Parameter place: The place.
    static func forecastURL(for place: WeatherPlace) -> URL? {
        // The endpoint.
        var components = URLComponents(string: forecastEndpoint)
        // The coordinates and what to send back.
        components?.queryItems =
            coordinates(of: place) + [
                // Now.
                URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
                // Each day.
                URLQueryItem(
                    name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset"),
                // Days in the place's own time zone.
                URLQueryItem(name: "timezone", value: "auto"),
                // Times as Unix seconds, so no local-time parsing is needed.
                URLQueryItem(name: "timeformat", value: "unixtime"),
                // Today and five more.
                URLQueryItem(name: "forecast_days", value: "\(forecastDays)"),
            ]
        // The full URL.
        return components?.url
    }

    /// The air quality URL for a place: the US AQI now.
    /// - Parameter place: The place.
    static func airQualityURL(for place: WeatherPlace) -> URL? {
        // The endpoint.
        var components = URLComponents(string: airQualityEndpoint)
        // The coordinates and the index.
        components?.queryItems =
            coordinates(of: place) + [
                // The US AQI now.
                URLQueryItem(name: "current", value: "us_aqi"),
                // The place's own time zone.
                URLQueryItem(name: "timezone", value: "auto"),
                // Times as Unix seconds.
                URLQueryItem(name: "timeformat", value: "unixtime"),
            ]
        // The full URL.
        return components?.url
    }

    /// Latitude and longitude query items, to four decimals (about 10 m) with a dot whatever the
    /// locale.
    /// - Parameter place: The place.
    static func coordinates(of place: WeatherPlace) -> [URLQueryItem] {
        // Both coordinates.
        [
            // North.
            URLQueryItem(name: "latitude", value: String(format: "%.4f", place.latitude)),
            // East.
            URLQueryItem(name: "longitude", value: String(format: "%.4f", place.longitude)),
        ]
    }

    /// Places matching a typed name.
    /// - Parameters:
    ///   - name: What the user typed.
    ///   - language: The language for place names.
    func search(_ name: String, language: String) async throws -> [WeatherPlace] {
        // The trimmed name.
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Open-Meteo needs at least two characters.
        guard trimmed.count >= 2, let url = Self.searchURL(name: trimmed, language: language) else { return [] }
        // Ask.
        let response = try await fetcher.json(GeocodingResponse.self, for: URLRequest(url: url))
        // No "results" key means nothing found.
        return (response.results ?? []).map { result in
            // The region and country, when known.
            let detail = [result.admin1, result.country].compactMap { $0 }.filter { !$0.isEmpty }
            // The place.
            return WeatherPlace(
                name: result.name, detail: detail.joined(separator: ", "), latitude: result.latitude,
                longitude: result.longitude)
        }
    }

    /// The weather at a place: the forecast, plus air quality when it's available. A failed air
    /// quality request leaves the index out rather than failing the report.
    /// - Parameters:
    ///   - place: The place.
    ///   - now: The moment the report is stamped with.
    func report(for place: WeatherPlace, now: Date) async throws -> WeatherReport {
        // Both URLs.
        guard let forecastURL = Self.forecastURL(for: place), let airURL = Self.airQualityURL(for: place) else {
            // Coordinates always make valid URLs; this guards against the impossible.
            throw HTTPError.unreadable("bad coordinates")
        }
        // Air quality runs alongside the forecast.
        async let air = airQuality(from: airURL)
        // The forecast.
        let forecast = try await fetcher.json(ForecastResponse.self, for: URLRequest(url: forecastURL))
        // Combine.
        return Self.report(from: forecast, airQuality: await air, fetched: now)
    }

    /// The US AQI, or nil when the request or the data fails.
    /// - Parameter url: The air quality URL.
    private func airQuality(from url: URL) async -> Int? {
        // Optional: any error means no index.
        let response = try? await fetcher.json(AirQualityResponse.self, for: URLRequest(url: url))
        // The index, if present.
        return response?.current?.usAqi.map { Int($0.rounded()) }
    }

    /// Builds a report from a decoded forecast. Days with missing values are left out.
    /// - Parameters:
    ///   - forecast: The decoded forecast.
    ///   - airQuality: The US AQI, if any.
    ///   - fetched: The moment to stamp.
    static func report(from forecast: ForecastResponse, airQuality: Int?, fetched: Date) -> WeatherReport {
        // The place's zone by name, else by offset, else UTC.
        let zone =
            forecast.timezone.flatMap(TimeZone.init(identifier:))
            ?? forecast.utcOffsetSeconds.flatMap(TimeZone.init(secondsFromGMT:)) ?? .gmt
        // The daily columns.
        let daily = forecast.daily
        // One day per row that has every value it needs.
        let days = daily.time.indices.compactMap { index -> WeatherDay? in
            // The code, high and low must all be there.
            guard let code = daily.weatherCode.value(at: index), let high = daily.temperature2mMax.value(at: index),
                let low = daily.temperature2mMin.value(at: index)
            else { return nil }
            // The day.
            return WeatherDay(
                date: Date(timeIntervalSince1970: TimeInterval(daily.time[index])), code: code, high: high, low: low,
                sunrise: daily.sunrise?.value(at: index).map { Date(timeIntervalSince1970: $0) },
                sunset: daily.sunset?.value(at: index).map { Date(timeIntervalSince1970: $0) })
        }
        // Put it together; a missing day/night flag counts as day.
        return WeatherReport(
            temperature: forecast.current.temperature2m, code: forecast.current.weatherCode,
            isDay: (forecast.current.isDay ?? 1) == 1, days: days, timeZone: zone, airQuality: airQuality,
            fetched: fetched)
    }
}

/// Open-Meteo's geocoding answer.
struct GeocodingResponse: Decodable {
    /// One place found.
    struct Result: Decodable {
        /// The town's name.
        let name: String
        /// Degrees north.
        let latitude: Double
        /// Degrees east.
        let longitude: Double
        /// The country's name.
        let country: String?
        /// The state or region.
        let admin1: String?
    }

    /// The places found; missing when there are none.
    let results: [Result]?
}

/// Open-Meteo's forecast answer, with times as Unix seconds.
struct ForecastResponse: Decodable {
    /// The conditions now.
    struct Current: Decodable {
        /// The temperature, in °C.
        let temperature2m: Double
        /// The WMO weather code.
        let weatherCode: Int
        /// 1 while the sun is up.
        let isDay: Int?

        /// Open-Meteo's names for the values.
        enum CodingKeys: String, CodingKey {
            /// "temperature_2m".
            case temperature2m = "temperature_2m"
            /// "weather_code".
            case weatherCode = "weather_code"
            /// "is_day".
            case isDay = "is_day"
        }
    }

    /// One column per value, one row per day.
    struct Daily: Decodable {
        /// Each day's local midnight, as Unix seconds.
        let time: [Int]
        /// Each day's WMO code.
        let weatherCode: [Int?]
        /// Each day's high, in °C.
        let temperature2mMax: [Double?]
        /// Each day's low, in °C.
        let temperature2mMin: [Double?]
        /// Each day's sunrise, as Unix seconds (missing in polar day or night).
        let sunrise: [Double?]?
        /// Each day's sunset, as Unix seconds.
        let sunset: [Double?]?

        /// Open-Meteo's names for the columns.
        enum CodingKeys: String, CodingKey {
            /// "time".
            case time
            /// "weather_code".
            case weatherCode = "weather_code"
            /// "temperature_2m_max".
            case temperature2mMax = "temperature_2m_max"
            /// "temperature_2m_min".
            case temperature2mMin = "temperature_2m_min"
            /// "sunrise".
            case sunrise
            /// "sunset".
            case sunset
        }
    }

    /// The place's time zone identifier.
    let timezone: String?
    /// The place's offset from UTC, in seconds.
    let utcOffsetSeconds: Int?
    /// The conditions now.
    let current: Current
    /// The days ahead.
    let daily: Daily

    /// Open-Meteo's names for the parts used.
    enum CodingKeys: String, CodingKey {
        /// "timezone".
        case timezone
        /// "utc_offset_seconds".
        case utcOffsetSeconds = "utc_offset_seconds"
        /// "current".
        case current
        /// "daily".
        case daily
    }
}

/// Open-Meteo's air quality answer.
struct AirQualityResponse: Decodable {
    /// The index now.
    struct Current: Decodable {
        /// The US AQI; null where there's no data.
        let usAqi: Double?

        /// Open-Meteo's name for the index.
        enum CodingKeys: String, CodingKey {
            /// "us_aqi".
            case usAqi = "us_aqi"
        }
    }

    /// The values now.
    let current: Current?
}

/// Reading Open-Meteo's daily columns, which can be short or hold nulls.
extension Array {
    /// The value at an index of a daily column, or nil when the column is short or the value is
    /// null.
    /// - Parameter index: The index.
    fileprivate func value<Wrapped>(at index: Int) -> Wrapped? where Element == Wrapped? {
        // Past the end reads as missing; inside, the value may itself be null.
        indices.contains(index) ? self[index] : nil
    }
}
