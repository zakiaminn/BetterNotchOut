// Foundation provides the units.
import Foundation

/// "90 f to c": an amount, what it's in and what it should be in.
struct ConversionRequest: Equatable, Sendable {
    /// The amount.
    var amount: Double
    /// The unit or currency it's in, as typed, lowercase.
    var from: String
    /// The unit or currency wanted, as typed, lowercase.
    var to: String

    /// The words between the two.
    private static let joiners: Set<String> = ["to", "in", "as", "into", "=", "→"]
    /// Currency signs written before the amount.
    private static let signs: [Character: String] = [
        "$": "usd", "€": "eur", "£": "gbp", "¥": "jpy", "₹": "inr", "₩": "krw", "₺": "try", "₪": "ils", "₱": "php",
        "฿": "thb",
    ]

    /// Reads a line of text, or gives nil when it isn't a conversion.
    /// - Parameters:
    ///   - text: What was typed, such as "1,5 km in miles" or "$50 to eur".
    ///   - locale: How the user writes numbers.
    init?(_ text: String, locale: Locale = .current) {
        // Lowercase words, with "90f" and "$50" pulled apart.
        var words = Self.words(in: text.lowercased().replacingOccurrences(of: "->", with: " to "))
        // A sign before the amount goes after it.
        if let first = words.first, first.count == 1, let sign = first.first, let code = Self.signs[sign],
            words.count > 1
        {
            // "50 usd".
            words.replaceSubrange(0...1, with: [words[1], code])
        }
        // "amount from … to …"; "in" may also be the unit inches ("5 in to cm", "1 ft in in"), so
        // it's the last one with something on both sides.
        guard
            let joiner = words.indices.last(where: {
                $0 >= 2 && $0 < words.count - 1 && Self.joiners.contains(words[$0])
            }),
            let amount = Self.number(words[0], locale: locale)
        else { return nil }
        // The amount.
        self.amount = amount
        // What it's in.
        from = Self.named(words[1..<joiner])
        // What it should be in.
        to = Self.named(words[(joiner + 1)...])
    }

    /// A unit's words together, or a currency sign's code.
    /// - Parameter words: The words.
    private static func named(_ words: ArraySlice<String>) -> String {
        // As typed.
        let name = words.joined(separator: " ")
        // A lone sign is a currency.
        guard name.count == 1, let sign = name.first else { return name }
        // Its code, or the letter itself ("m").
        return signs[sign] ?? name
    }

    /// Splits text into numbers, words and signs.
    /// - Parameter text: The text, lowercase.
    private static func words(in text: String) -> [String] {
        // What's found.
        var words: [String] = []
        // The kind of the character before.
        var previous: Kind?
        // Each character.
        for character in text {
            // Its kind.
            let kind = Kind(character)
            // Between words.
            if kind == .space {
                // The next one starts a new word.
                previous = nil
                // Not kept.
                continue
            }
            // More of the same word, or the start of one.
            if kind == previous, kind != .sign {
                words[words.count - 1].append(character)
            } else {
                words.append(String(character))
            }
            // Remembered.
            previous = kind
        }
        // Done.
        return words
    }

    /// What a character is part of.
    private enum Kind {
        /// A number: digits, separators and a minus.
        case number
        /// A word, or a unit like "km/h", "°c" and "m²".
        case word
        /// A currency sign.
        case sign
        /// Nothing.
        case space

        /// Sorts a character.
        /// - Parameter character: The character.
        init(_ character: Character) {
            // By class.
            if character.isWhitespace {
                // Between words.
                self = .space
            } else if character.isASCII && character.isNumber || ".,'-−".contains(character) {
                // Part of a number.
                self = .number
            } else if ConversionRequest.signs[character] != nil {
                // Money.
                self = .sign
            } else {
                // Anything else.
                self = .word
            }
        }
    }

    /// Reads a number the way the user writes them, with or without grouping.
    /// - Parameters:
    ///   - text: The digits.
    ///   - locale: The user's locale.
    static func number(_ text: String, locale: Locale) -> Double? {
        // A real minus sign.
        let text = text.replacingOccurrences(of: "−", with: "-")
        // The decimal separator the user writes.
        let decimal = locale.decimalSeparator ?? "."
        // The grouping one.
        let grouping = locale.groupingSeparator ?? ","
        // Without grouping, with a point.
        let plain = text.replacingOccurrences(of: grouping, with: "").replacingOccurrences(of: decimal, with: ".")
        // As a number, or as written ("1.5" in a comma locale isn't 15).
        if grouping == ".", text.filter({ $0 == "." }).count == 1, let dot = text.firstIndex(of: "."),
            text.distance(from: dot, to: text.endIndex) != 4
        {
            // A point that can't be grouping.
            return Double(text)
        }
        // Read.
        return Double(plain)
    }
}

/// Units the palette converts between, by every name they're usually typed as.
enum UnitConversion {
    /// One kind of measurement.
    private struct Family: Sendable {
        /// Converts a value from one named unit to another.
        let convert: @Sendable (Double, String, String) -> (value: Double, symbol: String)?

        /// Describes a family.
        /// - Parameters:
        ///   - type: What's measured.
        ///   - units: Each unit and its names, the first being the one shown.
        init<Unit: Dimension>(of type: Unit.Type, _ units: [(unit: Unit, names: [String])]) {
            // By name.
            let table = Dictionary(
                units.flatMap { entry in entry.names.map { (UnitConversion.key($0), (entry.unit, entry.names[0])) } },
                uniquingKeysWith: { first, _ in first })
            // Looks both up.
            convert = { value, from, to in
                // Both in this family.
                guard let source = table[UnitConversion.key(from)], let target = table[UnitConversion.key(to)] else {
                    return nil
                }
                // Foundation does the sums.
                return (Measurement(value: value, unit: source.0).converted(to: target.0).value, target.1)
            }
        }
    }

    /// Converts an amount, or gives nil when the units aren't known or don't go together.
    /// - Parameter request: What was asked.
    static func convert(_ request: ConversionRequest) -> (value: Double, symbol: String)? {
        // The first family that knows both.
        families.lazy.compactMap { $0.convert(request.amount, request.from, request.to) }.first
    }

    /// A unit's name as it's looked up: no case and no spaces, so "sq ft" and "SqFt" are one.
    /// - Parameter name: The name.
    private static func key(_ name: String) -> String {
        // Lowercase letters and signs.
        name.lowercased().filter { !$0.isWhitespace }
    }

    /// Every family.
    private static let families: [Family] = [
        // Temperature.
        Family(
            of: UnitTemperature.self,
            [
                (.celsius, ["°C", "c", "celsius", "degrees celsius", "degrees c"]),
                (.fahrenheit, ["°F", "f", "fahrenheit", "degrees fahrenheit", "degrees f"]),
                (.kelvin, ["K", "kelvin"]),
            ]),
        // Length.
        Family(
            of: UnitLength.self,
            [
                (.millimeters, ["mm", "millimeter", "millimeters", "millimetre", "millimetres"]),
                (.centimeters, ["cm", "centimeter", "centimeters", "centimetre", "centimetres"]),
                (.meters, ["m", "meter", "meters", "metre", "metres"]),
                (.kilometers, ["km", "kilometer", "kilometers", "kilometre", "kilometres", "kms"]),
                (.inches, ["in", "inch", "inches", "\""]), (.feet, ["ft", "foot", "feet"]),
                (.yards, ["yd", "yard", "yards"]),
                (.miles, ["mi", "mile", "miles"]), (.nauticalMiles, ["nmi", "nautical mile", "nautical miles"]),
            ]),
        // Mass.
        Family(
            of: UnitMass.self,
            [
                (.milligrams, ["mg", "milligram", "milligrams"]), (.grams, ["g", "gram", "grams"]),
                (.kilograms, ["kg", "kilo", "kilos", "kilogram", "kilograms", "kgs"]),
                (.metricTons, ["t", "ton", "tons", "tonne", "tonnes"]), (.ounces, ["oz", "ounce", "ounces"]),
                (.pounds, ["lb", "lbs", "pound", "pounds"]), (.stones, ["st", "stone", "stones"]),
            ]),
        // Volume.
        Family(
            of: UnitVolume.self,
            [
                (.milliliters, ["ml", "milliliter", "milliliters", "millilitre", "millilitres"]),
                (.liters, ["l", "liter", "liters", "litre", "litres"]), (.teaspoons, ["tsp", "teaspoon", "teaspoons"]),
                (.tablespoons, ["tbsp", "tablespoon", "tablespoons"]),
                (.fluidOunces, ["fl oz", "fluid ounce", "fluid ounces"]), (.cups, ["cup", "cups"]),
                (.pints, ["pt", "pint", "pints"]), (.quarts, ["qt", "quart", "quarts"]),
                (.gallons, ["gal", "gallon", "gallons"]), (.cubicMeters, ["m³", "m3", "cubic meters", "cubic metres"]),
            ]),
        // Speed.
        Family(
            of: UnitSpeed.self,
            [
                (.kilometersPerHour, ["km/h", "kmh", "kph", "kmph"]), (.milesPerHour, ["mph", "mi/h"]),
                (.metersPerSecond, ["m/s", "mps"]), (.knots, ["kn", "knot", "knots"]),
            ]),
        // Area.
        Family(
            of: UnitArea.self,
            [
                (.squareMeters, ["m²", "m2", "sqm", "square meters", "square metres"]),
                (.squareFeet, ["ft²", "ft2", "sqft", "sq ft", "square feet"]),
                (.squareKilometers, ["km²", "km2", "square kilometers", "square kilometres"]),
                (.squareMiles, ["mi²", "mi2", "square miles"]), (.hectares, ["ha", "hectare", "hectares"]),
                (.acres, ["ac", "acre", "acres"]),
            ]),
        // Time.
        Family(
            of: UnitDuration.self,
            [
                (.milliseconds, ["ms", "millisecond", "milliseconds"]),
                (.seconds, ["s", "sec", "secs", "second", "seconds"]),
                (.minutes, ["min", "mins", "minute", "minutes"]), (.hours, ["h", "hr", "hrs", "hour", "hours"]),
                (UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), ["d", "day", "days"]),
                (
                    UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800)),
                    ["wk", "week", "weeks"]
                ),
            ]),
        // Data.
        Family(
            of: UnitInformationStorage.self,
            [
                (.bytes, ["B", "byte", "bytes"]), (.kilobytes, ["KB", "kilobyte", "kilobytes"]),
                (.megabytes, ["MB", "megabyte", "megabytes"]), (.gigabytes, ["GB", "gigabyte", "gigabytes"]),
                (.terabytes, ["TB", "terabyte", "terabytes"]), (.kibibytes, ["KiB"]), (.mebibytes, ["MiB"]),
                (.gibibytes, ["GiB"]), (.tebibytes, ["TiB"]), (.bits, ["bit", "bits"]),
                (.megabits, ["Mb", "mbit", "megabit", "megabits"]), (.gigabits, ["Gb", "gbit", "gigabit", "gigabits"]),
            ]),
        // Energy.
        Family(
            of: UnitEnergy.self,
            [
                (.joules, ["J", "joule", "joules"]), (.kilojoules, ["kJ", "kilojoule", "kilojoules"]),
                (.kilocalories, ["kcal", "cal", "calorie", "calories"]), (.kilowattHours, ["kWh"]),
            ]),
        // Pressure.
        Family(
            of: UnitPressure.self,
            [
                (.bars, ["bar", "bars"]), (.poundsForcePerSquareInch, ["psi"]),
                (.kilopascals, ["kPa", "kilopascal", "kilopascals"]), (.hectopascals, ["hPa"]),
                (.millimetersOfMercury, ["mmHg"]),
            ]),
        // Power.
        Family(
            of: UnitPower.self,
            [
                (.watts, ["W", "watt", "watts"]), (.kilowatts, ["kW", "kilowatt", "kilowatts"]),
                (.horsepower, ["hp", "horsepower"]),
            ]),
        // Fuel: not linear (more miles per gallon is fewer litres).
        Family(
            of: UnitFuelEfficiency.self,
            [
                (.litersPer100Kilometers, ["L/100km", "l/100 km"]), (.milesPerGallon, ["mpg"]),
            ]),
        // Angle.
        Family(
            of: UnitAngle.self,
            [
                (.degrees, ["°", "deg", "degree", "degrees"]), (.radians, ["rad", "radian", "radians"]),
            ]),
    ]
}
