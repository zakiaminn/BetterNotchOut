// Foundation provides Measurement and Locale.
import Foundation
// NotchKit provides SettingValue and HomeCardSpan.
import NotchKit
// SwiftUI provides Color.
import SwiftUI

/// The kinds of weather the WMO codes that Open-Meteo sends stand for.
enum WeatherCondition: Equatable, Sendable {
    /// Code 0.
    case clear
    /// Code 1.
    case mainlyClear
    /// Code 2.
    case partlyCloudy
    /// Code 3.
    case overcast
    /// Codes 45 and 48.
    case fog
    /// Codes 51, 53 and 55.
    case drizzle
    /// Codes 56 and 57.
    case freezingDrizzle
    /// Codes 61, 63 and 65.
    case rain
    /// Codes 66 and 67.
    case freezingRain
    /// Codes 71, 73 and 75.
    case snow
    /// Code 77.
    case snowGrains
    /// Codes 80, 81 and 82.
    case rainShowers
    /// Codes 85 and 86.
    case snowShowers
    /// Code 95.
    case thunderstorm
    /// Codes 96 and 99.
    case thunderstormWithHail
    /// Any code outside the table.
    case unknown

    /// The condition for a WMO weather code.
    /// - Parameter code: The code.
    init(code: Int) {
        // The WMO table, grouped.
        switch code {
        // Clear sky.
        case 0: self = .clear
        // Mainly clear.
        case 1: self = .mainlyClear
        // Partly cloudy.
        case 2: self = .partlyCloudy
        // Overcast.
        case 3: self = .overcast
        // Fog and rime fog.
        case 45, 48: self = .fog
        // Light, moderate and dense drizzle.
        case 51, 53, 55: self = .drizzle
        // Light and dense freezing drizzle.
        case 56, 57: self = .freezingDrizzle
        // Slight, moderate and heavy rain.
        case 61, 63, 65: self = .rain
        // Light and heavy freezing rain.
        case 66, 67: self = .freezingRain
        // Slight, moderate and heavy snow.
        case 71, 73, 75: self = .snow
        // Snow grains.
        case 77: self = .snowGrains
        // Slight, moderate and violent rain showers.
        case 80, 81, 82: self = .rainShowers
        // Slight and heavy snow showers.
        case 85, 86: self = .snowShowers
        // Thunderstorm.
        case 95: self = .thunderstorm
        // Thunderstorm with slight or heavy hail.
        case 96, 99: self = .thunderstormWithHail
        // Anything else.
        default: self = .unknown
        }
    }

    /// The SF Symbol, with a moon instead of a sun at night.
    /// - Parameter isDay: Whether the sun is up.
    func systemImage(isDay: Bool) -> String {
        // One symbol per condition.
        switch self {
        // Sun or moon and stars.
        case .clear: isDay ? "sun.max.fill" : "moon.stars.fill"
        // A smaller sun, or the moon.
        case .mainlyClear: isDay ? "sun.min.fill" : "moon.fill"
        // A cloud over the sun or moon.
        case .partlyCloudy: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        // A cloud.
        case .overcast: "cloud.fill"
        // A cloud with fog lines.
        case .fog: "cloud.fog.fill"
        // A cloud with drizzle.
        case .drizzle: "cloud.drizzle.fill"
        // A cloud with sleet, for anything freezing.
        case .freezingDrizzle, .freezingRain: "cloud.sleet.fill"
        // A cloud with rain.
        case .rain: "cloud.rain.fill"
        // A cloud with snow.
        case .snow, .snowShowers: "cloud.snow.fill"
        // A snowflake.
        case .snowGrains: "snowflake"
        // Rain with the sun or moon peeking out.
        case .rainShowers: isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        // A cloud with a bolt.
        case .thunderstorm: "cloud.bolt.rain.fill"
        // A cloud with hail.
        case .thunderstormWithHail: "cloud.hail.fill"
        // A thermometer when the code is unknown.
        case .unknown: "thermometer.medium"
        }
    }

    /// Our own short word for the condition.
    var word: String {
        // One word or two per condition.
        switch self {
        // Code 0.
        case .clear: String(localized: "Clear", bundle: .module)
        // Code 1.
        case .mainlyClear: String(localized: "Mostly clear", bundle: .module)
        // Code 2.
        case .partlyCloudy: String(localized: "Some clouds", bundle: .module)
        // Code 3.
        case .overcast: String(localized: "Cloudy", bundle: .module)
        // Fog.
        case .fog: String(localized: "Fog", bundle: .module)
        // Drizzle.
        case .drizzle: String(localized: "Drizzle", bundle: .module)
        // Freezing drizzle.
        case .freezingDrizzle: String(localized: "Icy drizzle", bundle: .module)
        // Rain.
        case .rain: String(localized: "Rain", bundle: .module)
        // Freezing rain.
        case .freezingRain: String(localized: "Icy rain", bundle: .module)
        // Snow.
        case .snow: String(localized: "Snow", bundle: .module)
        // Snow grains.
        case .snowGrains: String(localized: "Snow grains", bundle: .module)
        // Rain showers.
        case .rainShowers: String(localized: "Showers", bundle: .module)
        // Snow showers.
        case .snowShowers: String(localized: "Snow showers", bundle: .module)
        // Thunderstorm.
        case .thunderstorm: String(localized: "Storms", bundle: .module)
        // Thunderstorm with hail.
        case .thunderstormWithHail: String(localized: "Storms and hail", bundle: .module)
        // Unknown code.
        case .unknown: String(localized: "Unknown", bundle: .module)
        }
    }

    /// The sky the card's background suggests.
    var sky: WeatherSky {
        // Group the conditions.
        switch self {
        // Sunny or starry.
        case .clear, .mainlyClear: .clear
        // Grey.
        case .partlyCloudy, .overcast, .unknown: .cloudy
        // Misty.
        case .fog: .fog
        // Wet.
        case .drizzle, .freezingDrizzle, .rain, .freezingRain, .rainShowers: .rain
        // White.
        case .snow, .snowGrains, .snowShowers: .snow
        // Dark.
        case .thunderstorm, .thunderstormWithHail: .storm
        }
    }
}

/// The card's background: a still, subtle gradient by sky and time of day (no animation).
enum WeatherSky: Equatable, Sendable {
    /// Clear or mostly clear.
    case clear
    /// Clouds.
    case cloudy
    /// Fog.
    case fog
    /// Rain, drizzle and showers.
    case rain
    /// Snow.
    case snow
    /// Thunderstorms.
    case storm

    /// The gradient's top and bottom colors, as 0xRRGGBB.
    /// - Parameter isDay: Whether the sun is up.
    func colors(isDay: Bool) -> (top: UInt32, bottom: UInt32) {
        // Our own palette: blues by day, deep navies by night, greyer for cloud and rain.
        switch (self, isDay) {
        // Clear day: sky blue.
        case (.clear, true): (0x2F6DB5, 0x5B9BD8)
        // Clear night: deep navy.
        case (.clear, false): (0x0B1733, 0x1C2C52)
        // Cloudy day: slate.
        case (.cloudy, true): (0x4F5D6C, 0x7A8897)
        // Cloudy night: dark slate.
        case (.cloudy, false): (0x1B222C, 0x313945)
        // Foggy day: pale grey.
        case (.fog, true): (0x6B7378, 0x949B9F)
        // Foggy night: dark grey.
        case (.fog, false): (0x24282D, 0x393E44)
        // Rainy day: blue-grey.
        case (.rain, true): (0x34495C, 0x546A80)
        // Rainy night: dark blue-grey.
        case (.rain, false): (0x121A24, 0x232D3A)
        // Snowy day: cold light blue.
        case (.snow, true): (0x6F87A1, 0xA7B8CA)
        // Snowy night: cold dark blue.
        case (.snow, false): (0x252E3E, 0x3E4A60)
        // Stormy day: bruised violet.
        case (.storm, true): (0x33354D, 0x514E69)
        // Stormy night: near black violet.
        case (.storm, false): (0x110F1B, 0x26223A)
        }
    }

    /// A color from 0xRRGGBB.
    /// - Parameter hex: The packed color.
    static func color(_ hex: UInt32) -> Color {
        // Red, green and blue bytes as fractions.
        Color(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// Air quality bands of the US AQI.
enum AirQualityLevel: Equatable, Sendable {
    /// 0–50.
    case good
    /// 51–100.
    case moderate
    /// 101–150: unhealthy for sensitive groups.
    case poorForSome
    /// 151–200.
    case unhealthy
    /// 201–300.
    case veryUnhealthy
    /// Above 300.
    case hazardous

    /// The band an index falls in.
    /// - Parameter index: The US AQI.
    init(index: Int) {
        // The EPA's breakpoints.
        switch index {
        // Up to 50.
        case ..<51: self = .good
        // Up to 100.
        case ..<101: self = .moderate
        // Up to 150.
        case ..<151: self = .poorForSome
        // Up to 200.
        case ..<201: self = .unhealthy
        // Up to 300.
        case ..<301: self = .veryUnhealthy
        // Above.
        default: self = .hazardous
        }
    }

    /// Our own short word for the band.
    var word: String {
        // One per band.
        switch self {
        // Fine for everyone.
        case .good: String(localized: "Good", bundle: .module)
        // Acceptable.
        case .moderate: String(localized: "Moderate", bundle: .module)
        // Sensitive people may feel it.
        case .poorForSome: String(localized: "Poor for some", bundle: .module)
        // Everyone may feel it.
        case .unhealthy: String(localized: "Unhealthy", bundle: .module)
        // Health alert.
        case .veryUnhealthy: String(localized: "Very unhealthy", bundle: .module)
        // Emergency.
        case .hazardous: String(localized: "Hazardous", bundle: .module)
        }
    }

    /// The dot's color, from green to maroon.
    var color: Color {
        // One per band.
        switch self {
        // Green.
        case .good: .green
        // Yellow.
        case .moderate: .yellow
        // Orange.
        case .poorForSome: .orange
        // Red.
        case .unhealthy: .red
        // Purple.
        case .veryUnhealthy: .purple
        // Maroon.
        case .hazardous: Color(red: 0.5, green: 0, blue: 0.14)
        }
    }
}

/// Which unit temperatures show in.
enum TemperatureUnit: String, CaseIterable, Sendable, SettingValue {
    /// The Mac's own choice (System Settings → General → Language & Region).
    case system
    /// Degrees Celsius.
    case celsius
    /// Degrees Fahrenheit.
    case fahrenheit

    /// The Foundation unit to show.
    /// - Parameter locale: The locale whose preference `system` follows.
    func resolved(locale: Locale = .autoupdatingCurrent) -> UnitTemperature {
        // Pick by choice.
        switch self {
        // The locale's weather unit, which follows the Mac's temperature setting.
        case .system: UnitTemperature(forLocale: locale, usage: .weather)
        // Celsius.
        case .celsius: .celsius
        // Fahrenheit.
        case .fahrenheit: .fahrenheit
        }
    }
}

/// Text for the Weather card. Pure, so the rules are tested.
enum WeatherFormat {
    /// "4°" in the chosen unit, rounded to a whole degree.
    /// - Parameters:
    ///   - celsius: The temperature in °C.
    ///   - unit: The unit to show.
    ///   - locale: The locale for digits.
    static func temperature(_ celsius: Double, unit: UnitTemperature, locale: Locale = .autoupdatingCurrent) -> String {
        // Convert.
        let value = Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: unit).value
        // A broken value would crash the conversion to Int.
        guard value.isFinite else { return "–°" }
        // Whole degrees; an Int has no minus zero, so -0.3 shows as "0°".
        let rounded = Int(value.rounded())
        // The number in the locale's digits, then the degree sign.
        return rounded.formatted(.number.locale(locale)) + "°"
    }

    /// The high and low, e.g. "H 5°  L 1°".
    /// - Parameters:
    ///   - high: The high in °C.
    ///   - low: The low in °C.
    ///   - unit: The unit to show.
    static func highLow(high: Double, low: Double, unit: UnitTemperature) -> String {
        // Both temperatures.
        let highText = temperature(high, unit: unit)
        // The low.
        let lowText = temperature(low, unit: unit)
        // Labelled.
        return String(localized: "H \(highText)  L \(lowText)", bundle: .module)
    }

    /// How much a card of a size shows.
    /// - Parameter span: The card's size.
    static func detail(for span: HomeCardSpan) -> WeatherCardDetail {
        // Two by two or bigger: everything.
        if span.columns >= 2 && span.rows >= 2 { return .full }
        // One cell: the essentials.
        if span.columns == 1 && span.rows == 1 { return .compact }
        // Wide or tall: a little more.
        return .standard
    }
}

/// How much the Weather card shows at its size.
enum WeatherCardDetail: Equatable, Sendable {
    /// A symbol and the temperature.
    case compact
    /// Plus the condition and the day's high and low.
    case standard
    /// Plus five days ahead, sunrise and sunset, and air quality.
    case full
}
