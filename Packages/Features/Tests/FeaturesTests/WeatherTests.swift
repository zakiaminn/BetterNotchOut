// Foundation provides URL, URLComponents and UserDefaults.
import Foundation
// NotchKit provides FixtureFetcher, the context and the registries.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides OSAllocatedUnfairLock, to count requests from any thread.
import os

// The feature under test.
@testable import Weather

/// Open-Meteo parsing, weather codes, units and when the card may fetch (CAL-11). Every answer is
/// a recorded fixture; nothing touches the network.
@MainActor
@Suite("Weather")
struct WeatherTests {
    /// A forecast for Berlin, recorded from Open-Meteo with the app's own query.
    static let forecastJSON = """
        {
            "latitude": 52.512604,
            "longitude": 13.419517,
            "generationtime_ms": 0.3070831298828125,
            "utc_offset_seconds": 3600,
            "timezone": "Europe/Berlin",
            "timezone_abbreviation": "GMT+1",
            "elevation": 38.0,
            "current_units": {
                "time": "unixtime",
                "interval": "seconds",
                "temperature_2m": "°C",
                "weather_code": "wmo code",
                "is_day": ""
            },
            "current": {"time": 1796976900, "interval": 900, "temperature_2m": 0.7, "weather_code": 61, "is_day": 1},
            "daily_units": {
                "time": "unixtime",
                "weather_code": "wmo code",
                "temperature_2m_max": "°C",
                "temperature_2m_min": "°C",
                "sunrise": "unixtime",
                "sunset": "unixtime"
            },
            "daily": {
                "time": [1796943600, 1797030000, 1797116400, 1797202800, 1797289200, 1797375600],
                "weather_code": [80, 77, 80, 71, 61, 3],
                "temperature_2m_max": [3.7, 4.0, 7.4, 1.5, 10.7, 10.7],
                "temperature_2m_min": [0.6, -0.0, 0.4, 0.3, 1.0, 4.9],
                "sunrise": [1796972800, 1797059261, 1797145719, 1797232175, 1797318628, 1797405079],
                "sunset": [1797000724, 1797087120, 1797173520, 1797259923, 1797346330, 1797432740]
            }
        }
        """

    /// Air quality for Berlin, recorded from Open-Meteo.
    static let airQualityJSON = """
        {
            "latitude": 52.5,
            "longitude": 13.400002,
            "generationtime_ms": 0.3930330276489258,
            "utc_offset_seconds": 3600,
            "timezone": "Europe/Berlin",
            "timezone_abbreviation": "GMT+1",
            "elevation": 38.0,
            "current_units": {"time": "unixtime", "interval": "seconds", "us_aqi": "USAQI"},
            "current": {"time": 1796976000, "interval": 3600, "us_aqi": 26}
        }
        """

    /// A geocoding search for "Berlin", recorded from Open-Meteo and cut to two results.
    static let searchJSON = """
        {
            "results": [
                {
                    "id": 2950159, "name": "Berlin", "latitude": 52.52437, "longitude": 13.41053,
                    "elevation": 74.0, "feature_code": "PPLC", "country_code": "DE", "admin1_id": 2950157,
                    "timezone": "Europe/Berlin", "population": 3426354, "country_id": 2921044,
                    "country": "Germany", "admin1": "State of Berlin"
                },
                {
                    "id": 5083330, "name": "Berlin", "latitude": 44.46867, "longitude": -71.18508,
                    "elevation": 311.0, "feature_code": "PPL", "country_code": "US", "admin1_id": 5090174,
                    "timezone": "America/New_York", "population": 9367, "country_id": 6252001,
                    "country": "United States", "admin1": "New Hampshire"
                }
            ],
            "generationtime_ms": 0.14579296
        }
        """

    /// What Open-Meteo answers when a search finds nothing, recorded.
    static let emptySearchJSON = #"{"generationtime_ms":0.08189678}"#

    /// Berlin, as the Settings page saves it.
    static let berlin = WeatherPlace(name: "Berlin", detail: "Germany", latitude: 52.52, longitude: 13.41)

    /// US English, so formatted text is predictable.
    let locale = Locale(identifier: "en_US")

    /// A fixture fetcher answering each Open-Meteo host from a body (nil answers 404), and a log
    /// of the URLs it was asked for.
    /// - Parameters:
    ///   - forecast: The forecast body and status.
    ///   - air: The air quality body and status.
    ///   - search: The geocoding body.
    static func fetcher(
        forecast: FixtureFetcher.Response? = .text(forecastJSON), air: FixtureFetcher.Response? = .text(airQualityJSON),
        search: String? = searchJSON
    ) -> (FixtureFetcher, OSAllocatedUnfairLock<[URL]>) {
        // Every URL asked for.
        let log = OSAllocatedUnfairLock<[URL]>(initialState: [])
        // Answer by host.
        let fetcher = FixtureFetcher { request in
            // Record it.
            if let url = request.url { log.withLock { $0.append(url) } }
            // Pick the answer.
            switch request.url?.host {
            // Forecasts.
            case "api.open-meteo.com": return forecast
            // Air quality.
            case "air-quality-api.open-meteo.com": return air
            // Searches.
            case "geocoding-api.open-meteo.com": return search.map { .text($0) }
            // Anything else is a 404.
            default: return nil
            }
        }
        // Both.
        return (fetcher, log)
    }

    /// The query items of a URL by name.
    /// - Parameter url: The URL.
    func query(_ url: URL?) -> [String: String] {
        // Parse it.
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        // Name to value.
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    /// The URLs ask for what the card shows, in the place's time zone, with dotted coordinates.
    @Test func buildsURLs() {
        // The forecast URL's query.
        let forecast = query(OpenMeteoClient.forecastURL(for: Self.berlin))
        // Coordinates to four places.
        #expect(forecast["latitude"] == "52.5200")
        // Longitude too.
        #expect(forecast["longitude"] == "13.4100")
        // Current conditions.
        #expect(forecast["current"] == "temperature_2m,weather_code,is_day")
        // Daily values.
        #expect(forecast["daily"] == "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset")
        // The place's own zone.
        #expect(forecast["timezone"] == "auto")
        // Unix times.
        #expect(forecast["timeformat"] == "unixtime")
        // Today plus five.
        #expect(forecast["forecast_days"] == "6")
        // The air quality URL's query.
        let air = query(OpenMeteoClient.airQualityURL(for: Self.berlin))
        // The US index.
        #expect(air["current"] == "us_aqi")
        // The search URL's query.
        let search = query(OpenMeteoClient.searchURL(name: "São Paulo", language: "pt"))
        // The name as typed.
        #expect(search["name"] == "São Paulo")
        // In the user's language.
        #expect(search["language"] == "pt")
        // On the right host.
        #expect(OpenMeteoClient.searchURL(name: "x", language: "en")?.host == "geocoding-api.open-meteo.com")
    }

    /// Searches read names, regions and coordinates; empty answers and one-letter queries give
    /// nothing.
    @Test func searches() async throws {
        // Answers with the recorded search.
        let (fetcher, log) = Self.fetcher()
        // The client.
        let client = OpenMeteoClient(fetcher: fetcher)
        // Search.
        let places = try await client.search("Berlin", language: "en")
        // Two places.
        #expect(places.count == 2)
        // The capital, with its state and country.
        #expect(places.first?.detail == "State of Berlin, Germany")
        // Its coordinates.
        #expect(places.first?.latitude == 52.52437)
        // The town in New Hampshire.
        #expect(places.last?.detail == "New Hampshire, United States")
        // One letter isn't sent.
        #expect(try await client.search("B", language: "en").isEmpty)
        // Only the first search was sent.
        #expect(log.withLock { $0.count } == 1)
        // Nothing found.
        let empty = OpenMeteoClient(fetcher: Self.fetcher(search: Self.emptySearchJSON).0)
        // An empty list, not an error.
        #expect(try await empty.search("Qzxqzx", language: "en").isEmpty)
    }

    /// The recorded forecast becomes a report in Berlin's zone, with today's sun times and the
    /// air quality index.
    @Test func readsForecast() async throws {
        // The client over the fixtures.
        let client = OpenMeteoClient(fetcher: Self.fetcher().0)
        // A fixed stamp.
        let now = Date(timeIntervalSince1970: 1_796_977_000)
        // Fetch.
        let report = try await client.report(for: Self.berlin, now: now)
        // Now.
        #expect(report.temperature == 0.7)
        // Rain.
        #expect(report.condition == .rain)
        // During the day.
        #expect(report.isDay)
        // Six days.
        #expect(report.days.count == 6)
        // Five ahead.
        #expect(report.upcoming.count == 5)
        // Berlin's zone.
        #expect(report.timeZone.identifier == "Europe/Berlin")
        // Today's sunrise.
        #expect(report.today?.sunrise == Date(timeIntervalSince1970: 1_796_972_800))
        // Tomorrow's low was "-0.0".
        #expect(report.days[1].low == 0)
        // The index.
        #expect(report.airQuality == 26)
        // Stamped.
        #expect(report.fetched == now)
    }

    /// A failed air quality request leaves the index out; a failed forecast fails the report;
    /// a null index and short columns are tolerated.
    @Test func toleratesGaps() async throws {
        // Air quality answers 500.
        let noAir = OpenMeteoClient(fetcher: Self.fetcher(air: .text("oops", status: 500)).0)
        // The report still comes.
        let report = try await noAir.report(for: Self.berlin, now: Date())
        // Without an index.
        #expect(report.airQuality == nil)
        // A null index.
        let nullAir = OpenMeteoClient(fetcher: Self.fetcher(air: .text(#"{"current":{"us_aqi":null}}"#)).0)
        // Reads as none.
        #expect(try await nullAir.report(for: Self.berlin, now: Date()).airQuality == nil)
        // The forecast answers 502.
        let broken = OpenMeteoClient(fetcher: Self.fetcher(forecast: .text("", status: 502)).0)
        // That fails.
        await #expect(throws: HTTPError.status(502)) {
            // Fetch.
            try await broken.report(for: Self.berlin, now: Date())
        }
        // Columns with a null and a short one.
        let ragged = """
            {
                "timezone": "Nowhere/Unknown", "utc_offset_seconds": -18000,
                "current": {"temperature_2m": -3.2, "weather_code": 71, "is_day": 0},
                "daily": {
                    "time": [1, 2, 3], "weather_code": [71, null, 3],
                    "temperature_2m_max": [1.0, 2.0, 3.0], "temperature_2m_min": [-1.0, -2.0]
                }
            }
            """
        // Decoded straight.
        let forecast = try JSONDecoder().decode(ForecastResponse.self, from: Data(ragged.utf8))
        // Built.
        let partial = OpenMeteoClient.report(from: forecast, airQuality: nil, fetched: Date())
        // Only the first day has every value.
        #expect(partial.days.count == 1)
        // No sun times.
        #expect(partial.today?.sunrise == nil)
        // Night.
        #expect(!partial.isDay)
        // An unknown zone name falls back to the offset.
        #expect(partial.timeZone.secondsFromGMT() == -18000)
    }

    /// WMO codes map to our conditions, symbols with a night variant, words and skies.
    @Test func mapsWeatherCodes() {
        // Every code in the table, with its condition.
        let table: [(Int, WeatherCondition)] = [
            (0, .clear), (1, .mainlyClear), (2, .partlyCloudy), (3, .overcast), (45, .fog), (48, .fog),
            (51, .drizzle), (55, .drizzle), (56, .freezingDrizzle), (61, .rain), (65, .rain), (66, .freezingRain),
            (71, .snow), (75, .snow), (77, .snowGrains), (80, .rainShowers), (82, .rainShowers), (85, .snowShowers),
            (95, .thunderstorm), (96, .thunderstormWithHail), (99, .thunderstormWithHail), (42, .unknown),
        ]
        // Each one.
        for (code, condition) in table {
            // Maps as the WMO table says.
            #expect(WeatherCondition(code: code) == condition, "code \(code)")
        }
        // Clear days show a sun.
        #expect(WeatherCondition.clear.systemImage(isDay: true) == "sun.max.fill")
        // Clear nights show the moon.
        #expect(WeatherCondition.clear.systemImage(isDay: false) == "moon.stars.fill")
        // Cloud has no night variant.
        #expect(WeatherCondition.overcast.systemImage(isDay: false) == "cloud.fill")
        // Our words.
        #expect(WeatherCondition.rainShowers.word == "Showers")
        // Skies group conditions.
        #expect(WeatherCondition.freezingRain.sky == .rain)
        // Snow grains are snow.
        #expect(WeatherCondition.snowGrains.sky == .snow)
        // Day and night skies differ.
        #expect(WeatherSky.clear.colors(isDay: true) != WeatherSky.clear.colors(isDay: false))
    }

    /// Temperatures convert, round to whole degrees and never show minus zero; the system choice
    /// follows the locale.
    @Test func formatsTemperatures() {
        // Celsius.
        #expect(WeatherFormat.temperature(0.7, unit: .celsius, locale: locale) == "1°")
        // Fahrenheit: 33.26.
        #expect(WeatherFormat.temperature(0.7, unit: .fahrenheit, locale: locale) == "33°")
        // Just below zero.
        #expect(WeatherFormat.temperature(-0.4, unit: .celsius, locale: locale) == "0°")
        // Well below.
        #expect(WeatherFormat.temperature(-12.6, unit: .celsius, locale: locale) == "-13°")
        // The US uses Fahrenheit.
        #expect(TemperatureUnit.system.resolved(locale: locale) == .fahrenheit)
        // Germany uses Celsius.
        #expect(TemperatureUnit.system.resolved(locale: Locale(identifier: "de_DE")) == .celsius)
        // An explicit choice wins.
        #expect(TemperatureUnit.celsius.resolved(locale: locale) == .celsius)
    }

    /// Air quality bands follow the EPA's breakpoints.
    @Test func airQualityBands() {
        // Zero.
        #expect(AirQualityLevel(index: 0) == .good)
        // The top of good.
        #expect(AirQualityLevel(index: 50) == .good)
        // Just past it.
        #expect(AirQualityLevel(index: 51) == .moderate)
        // The top of the sensitive band.
        #expect(AirQualityLevel(index: 150) == .poorForSome)
        // Unhealthy.
        #expect(AirQualityLevel(index: 151) == .unhealthy)
        // Very unhealthy.
        #expect(AirQualityLevel(index: 300) == .veryUnhealthy)
        // Hazardous.
        #expect(AirQualityLevel(index: 301) == .hazardous)
    }

    /// The card shows more as it grows.
    @Test func detailBySize() {
        // One cell.
        #expect(WeatherFormat.detail(for: .small) == .compact)
        // Wide.
        #expect(WeatherFormat.detail(for: .wide) == .standard)
        // Tall.
        #expect(WeatherFormat.detail(for: .tall) == .standard)
        // Two by two.
        #expect(WeatherFormat.detail(for: .large) == .full)
        // Bigger still.
        #expect(WeatherFormat.detail(for: HomeCardSpan(columns: 4, rows: 3)) == .full)
    }

    /// The card fetches only with a place, on screen, not already loading, with data over 30
    /// minutes old, and not right after a try.
    @Test func refreshPolicy() {
        // A moment.
        let now = Date(timeIntervalSince1970: 1_000_000)
        // Everything allows it.
        #expect(
            WeatherRefreshPolicy.shouldFetch(
                hasPlace: true, isVisible: true, isLoading: false, fetched: nil, attempted: nil, now: now))
        // No place.
        #expect(
            !WeatherRefreshPolicy.shouldFetch(
                hasPlace: false, isVisible: true, isLoading: false, fetched: nil, attempted: nil, now: now))
        // Off screen.
        #expect(
            !WeatherRefreshPolicy.shouldFetch(
                hasPlace: true, isVisible: false, isLoading: false, fetched: nil, attempted: nil, now: now))
        // Already loading.
        #expect(
            !WeatherRefreshPolicy.shouldFetch(
                hasPlace: true, isVisible: true, isLoading: true, fetched: nil, attempted: nil, now: now))
        // Fetched 29 minutes ago.
        #expect(
            !WeatherRefreshPolicy.shouldFetch(
                hasPlace: true, isVisible: true, isLoading: false, fetched: now.addingTimeInterval(-29 * 60),
                attempted: now.addingTimeInterval(-29 * 60), now: now))
        // Fetched 31 minutes ago.
        #expect(
            WeatherRefreshPolicy.shouldFetch(
                hasPlace: true, isVisible: true, isLoading: false, fetched: now.addingTimeInterval(-31 * 60),
                attempted: now.addingTimeInterval(-31 * 60), now: now))
        // A failed try 20 seconds ago.
        #expect(
            !WeatherRefreshPolicy.shouldFetch(
                hasPlace: true, isVisible: true, isLoading: false, fetched: nil, attempted: now.addingTimeInterval(-20),
                now: now))
    }

    /// The running feature sends nothing until the card shows with a place set, fetches once,
    /// then waits 30 minutes; a new place starts over.
    @Test func featureFetchesOnlyWhenVisible() async throws {
        // A throwaway defaults domain.
        let suite = "WeatherTests.\(UUID().uuidString)"
        // Fresh settings.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        // Where cards go.
        let cards = HomeCardRegistry()
        // The feature's context.
        let context = FeatureContext(
            featureID: WeatherFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            homeCards: cards)
        // Recorded answers, counted.
        let (fetcher, log) = Self.fetcher()
        // The feature.
        let feature = WeatherFeature(context: context, fetcher: fetcher)
        // Start it.
        try await feature.start()
        // The card is offered and shows by default.
        #expect(cards.card(id: WeatherFeature.cardID)?.showsByDefault == true)
        // On screen without a place: nothing sent.
        feature.cardVisibilityChanged(true)
        // Nothing.
        #expect(log.withLock { $0.isEmpty })
        // Pick Berlin while the card shows.
        settings[WeatherSettings.place] = Self.berlin.encoded
        // Wait for the answer.
        try await waitUntilLoaded(feature.model)
        // Forecast and air quality, once each.
        #expect(log.withLock { $0.count } == 2)
        // The report arrived.
        #expect(feature.model.report?.temperature == 0.7)
        // Off and on screen again right away.
        feature.cardVisibilityChanged(false)
        // Back.
        feature.cardVisibilityChanged(true)
        // Fresh data: nothing more sent.
        #expect(log.withLock { $0.count } == 2)
        // 31 minutes later, still on screen.
        feature.refreshIfNeeded(now: Date().addingTimeInterval(31 * 60))
        // Wait for it.
        try await waitUntilLoaded(feature.model)
        // Two more.
        #expect(log.withLock { $0.count } == 4)
        // Off screen, 31 more minutes on.
        feature.cardVisibilityChanged(false)
        // Ask.
        feature.refreshIfNeeded(now: Date().addingTimeInterval(62 * 60))
        // Nobody is looking: nothing sent.
        #expect(log.withLock { $0.count } == 4)
        // Stop.
        await feature.stop()
        // Nothing left behind.
        #expect(context.resources.isEmpty)
        // Clean up the defaults domain.
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Waits until the model isn't loading, up to two seconds.
    /// - Parameter model: The model.
    func waitUntilLoaded(_ model: WeatherModel) async throws {
        // Up to 200 short naps.
        for _ in 0..<200 where model.isLoading {
            // Let the request finish.
            try await Task.sleep(for: .milliseconds(10))
        }
        // It finished.
        #expect(!model.isLoading)
    }
}
