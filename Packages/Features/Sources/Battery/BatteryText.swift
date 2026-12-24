// NotchKit provides reading texts.
import NotchKit
// SystemBridge provides battery readings.
import SystemBridge

/// A battery reading in words.
enum BatteryText {
    /// What the battery is doing: "Charging", "Full", "On battery"…
    /// - Parameter battery: The reading.
    static func state(_ battery: BatteryDetails) -> String {
        // On its own.
        guard battery.isPluggedIn else { return String(localized: "On battery", bundle: .texts) }
        // Filling up.
        if battery.isCharging { return String(localized: "Charging", bundle: .texts) }
        // Done, or held by a limit or by macOS.
        return battery.isFull
            ? String(localized: "Full", bundle: .texts)
            : String(localized: "Plugged in, not charging", bundle: .texts)
    }

    /// How long until it's empty or full, or nil while macOS is still working that out.
    /// - Parameter battery: The reading.
    static func time(_ battery: BatteryDetails) -> String? {
        // Known.
        guard let minutes = battery.minutesLeft, minutes > 0 else { return nil }
        // Until full.
        if battery.isCharging {
            // "1h 5m until full".
            return String(localized: "\(ReadingText.minutes(minutes)) until full", bundle: .texts)
        }
        // Until empty.
        return battery.isPluggedIn ? nil : String(localized: "\(ReadingText.minutes(minutes)) left", bundle: .texts)
    }

    /// Everything else there is to know, as names and values.
    /// - Parameter battery: The reading.
    static func rows(_ battery: BatteryDetails) -> [(title: String, value: String)] {
        // Only what this Mac reports.
        [
            // How much of its first capacity is left.
            battery.health.map {
                (String(localized: "Health", bundle: .texts), ReadingText.percent(Double($0) / 100))
            },
            // Full charges so far.
            battery.cycles.map { (String(localized: "Cycles", bundle: .texts), $0.formatted()) },
            // How much it holds now.
            battery.capacity.map { capacity in
                // Of how much when new.
                (
                    String(localized: "Capacity", bundle: .texts),
                    battery.designCapacity.map { "\(capacity.formatted()) / \($0.formatted()) mAh" }
                        ?? "\(capacity.formatted()) mAh"
                )
            },
            // How warm it is.
            battery.celsius.map {
                (String(localized: "Temperature", bundle: .texts), ReadingText.temperature($0))
            },
            // What flows in or out.
            battery.watts.map {
                (
                    String(localized: "Power", bundle: .texts),
                    "\($0.formatted(.number.precision(.fractionLength(1)))) W"
                )
            },
            // What the charger can give.
            battery.chargerWatts.map { (String(localized: "Charger", bundle: .texts), "\($0) W") },
        ].compactMap { $0 }
    }

    /// A symbol for a level.
    /// - Parameter battery: The reading.
    static func symbol(_ battery: BatteryDetails) -> String {
        // With a bolt while it charges.
        if battery.isCharging { return "battery.100percent.bolt" }
        // By quarters.
        switch battery.percent {
        // Nearly empty.
        case ..<13: return "battery.0percent"
        // A quarter.
        case ..<38: return "battery.25percent"
        // Half.
        case ..<63: return "battery.50percent"
        // Three quarters.
        case ..<88: return "battery.75percent"
        // Full.
        default: return "battery.100percent"
        }
    }
}
