// Foundation reads numbers.
import Foundation
// NotchKit provides the settings.
import NotchKit
// SystemBridge provides the fans.
import SystemBridge

/// Who decides how fast a fan turns.
enum FanMode: String, CaseIterable, Sendable {
    /// The firmware, as always.
    case automatic
    /// The user: never slower than a set speed.
    case manual
    /// The temperature: faster as the processor gets warmer.
    case curve
}

/// What the user wants of one fan. A speed is always a floor; the helper lets the fan turn faster
/// when the Mac gets warm, and gives it back to the firmware at 95 °C.
struct FanChoice: Equatable, Sendable {
    /// Temperatures a curve can start and end at.
    static let temperatures = 40.0...90
    /// The least room between a curve's start and end.
    static let smallestSpan = 5.0
    /// How far it has to cool below the start before the firmware gets the fan back, so it doesn't
    /// start and stop all the time.
    static let hysteresis = 3.0

    /// Who decides.
    var mode = FanMode.automatic
    /// The set speed, from slowest (0) to fastest (1).
    var share = 0.5
    /// Below this temperature a curve leaves the fan to the firmware.
    var from = 55.0
    /// At this temperature a curve has it at full speed.
    var to = 85.0

    /// The speed to hold a fan at, or nil to leave it to the firmware.
    /// - Parameters:
    ///   - fan: The fan.
    ///   - celsius: The processor's temperature, or nil when it can't be read.
    ///   - isHeld: Whether it's held now.
    func speed(of fan: FanReading, celsius: Double?, isHeld: Bool) -> Int? {
        // How far between slowest and fastest.
        let wanted: Double
        // By mode.
        switch mode {
        // The firmware's.
        case .automatic: return nil
        // As set.
        case .manual: wanted = share
        // By temperature.
        case .curve:
            // Nothing to go by, or cool enough.
            guard let celsius, celsius >= (isHeld ? from - Self.hysteresis : from) else { return nil }
            // Straight from start to end.
            wanted = (celsius - from) / max(to - from, Self.smallestSpan)
        }
        // In turns per minute.
        return Int((fan.minimum + min(max(wanted, 0), 1) * (fan.maximum - fan.minimum)).rounded())
    }

    /// Moves the curve's start, pushing the end along when they get too close.
    /// - Parameter celsius: The new start.
    mutating func start(at celsius: Double) {
        // Room for the end.
        from = min(celsius, Self.temperatures.upperBound - Self.smallestSpan)
        // Pushed.
        to = max(to, from + Self.smallestSpan)
    }

    /// Moves the curve's end, pushing the start along when they get too close.
    /// - Parameter celsius: The new end.
    mutating func end(at celsius: Double) {
        // Room for the start.
        to = max(celsius, Self.temperatures.lowerBound + Self.smallestSpan)
        // Pushed.
        from = min(from, to - Self.smallestSpan)
    }
}

/// The Fans feature's settings.
enum FanSettings {
    /// Every fan's choice, one line each: number, mode, speed, start and end.
    static let choices = SettingKey<[String]>("fans.choices", default: [])

    /// Reads the choices.
    /// - Parameter settings: The store.
    /// - Returns: The choices, by fan. Lines that make no sense are left out.
    @MainActor
    static func read(_ settings: SettingsStore) -> [Int: FanChoice] {
        // Each line.
        let pairs = settings[choices].compactMap { line -> (Int, FanChoice)? in
            // Its five parts.
            let parts = line.split(separator: " ")
            // All there, and numbers where they should be.
            guard parts.count == 5, let fan = Int(parts[0]), let mode = FanMode(rawValue: String(parts[1])),
                let share = Double(parts[2]), let from = Double(parts[3]), let to = Double(parts[4]),
                (0...1).contains(share), FanChoice.temperatures.contains(from), FanChoice.temperatures.contains(to),
                to - from >= FanChoice.smallestSpan
            else { return nil }
            // Read.
            return (fan, FanChoice(mode: mode, share: share, from: from, to: to))
        }
        // The last one counts.
        return Dictionary(pairs) { _, last in last }
    }

    /// Writes the choices.
    /// - Parameters:
    ///   - all: The choices, by fan.
    ///   - settings: The store.
    @MainActor
    static func write(_ all: [Int: FanChoice], to settings: SettingsStore) {
        // One line each, in order.
        settings[choices] = all.sorted { $0.key < $1.key }.map { fan, choice in
            // The five parts.
            "\(fan) \(choice.mode.rawValue) \(choice.share) \(choice.from) \(choice.to)"
        }
    }
}
