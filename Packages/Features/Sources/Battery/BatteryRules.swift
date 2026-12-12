// SystemBridge provides battery readings and process samples.
import SystemBridge

/// What the alerts look at, as the user set it.
struct BatteryAlertOptions: Equatable {
    /// Warn at this percentage; nil for never.
    var low: Int?
    /// Say when the charge reaches this percentage; nil for never.
    var charged: Int?
    /// Say when the charger comes and goes.
    var plugged: Bool
}

/// Something to tell the user about the Mac's battery.
enum BatteryAlert: Equatable {
    /// It's getting low.
    case low(BatteryDetails)
    /// It reached the level the user asked about.
    case charged(BatteryDetails)
    /// The charger was connected.
    case pluggedIn(BatteryDetails)
    /// The charger was disconnected.
    case unplugged(BatteryDetails)
}

/// Decides which alerts to show from one reading to the next (BAT-02).
struct BatteryRules {
    /// The last reading.
    private var last: BatteryDetails?
    /// Whether this discharge was warned about.
    private var warned = false

    /// Compares a reading with the last one.
    /// - Parameters:
    ///   - battery: The new reading.
    ///   - options: What the user wants to hear about.
    /// - Returns: The alerts, the most important first.
    mutating func check(_ battery: BatteryDetails, options: BatteryAlertOptions) -> [BatteryAlert] {
        // The alerts.
        var alerts: [BatteryAlert] = []
        // Low: on battery, at or under the level, once until it's charged above it again.
        if let low = options.low, battery.percent <= low, !battery.isPluggedIn {
            // Once.
            if !warned { alerts.append(.low(battery)) }
            // Remembered.
            warned = true
        } else {
            // It may warn again.
            warned = false
        }
        // The rest compares with before; the first reading has nothing to compare with.
        if let last {
            // Reached the level while charging.
            if let charged = options.charged, battery.isPluggedIn, last.percent < charged, battery.percent >= charged {
                // Once: the next reading starts above.
                alerts.append(.charged(battery))
            }
            // The charger came or went.
            if options.plugged, battery.isPluggedIn != last.isPluggedIn {
                // Which one.
                alerts.append(battery.isPluggedIn ? .pluggedIn(battery) : .unplugged(battery))
            }
        }
        // For next time.
        last = battery
        // Done.
        return alerts
    }
}

/// Finds an app that keeps the processor busy while the Mac runs on battery (BAT-02).
struct DrainWatch {
    /// How busy counts: this share of one core.
    static let share = 0.8
    /// How many looks in a row it has to be that busy.
    static let looks = 5

    /// A process and how it was doing.
    private struct Entry {
        /// The last sample.
        var sample: ProcessSample
        /// How many looks in a row it was busy.
        var busy: Int
    }

    /// What's known about each process.
    private var entries: [Int32: Entry] = [:]

    /// Compares a look with the last one.
    /// - Parameters:
    ///   - samples: Every process now.
    ///   - seconds: How long ago the last look was.
    /// - Returns: The processes that have just been busy for long enough, the busiest first. Each is
    ///   named once until it calms down.
    mutating func check(_ samples: [ProcessSample], seconds: Double) -> [ProcessSample] {
        // Too soon to say anything.
        guard seconds > 0 else { return [] }
        // What's known afterwards; processes that ended are forgotten.
        var next: [Int32: Entry] = [:]
        // Who's busy, and how much.
        var found: [(sample: ProcessSample, share: Double)] = []
        // Each process.
        for sample in samples {
            // The same one as before, not another with its number.
            let before = entries[sample.id].flatMap { $0.sample.started == sample.started ? $0 : nil }
            // How much of a core it used since then.
            let used = before.map { (sample.cpuSeconds - $0.sample.cpuSeconds) / seconds } ?? 0
            // One more, or calm again.
            let busy = used >= Self.share ? (before?.busy ?? 0) + 1 : 0
            // Long enough, exactly now.
            if busy == Self.looks { found.append((sample, used)) }
            // For next time.
            next[sample.id] = Entry(sample: sample, busy: busy)
        }
        // Kept.
        entries = next
        // The busiest first.
        return found.sorted { $0.share > $1.share }.map(\.sample)
    }

    /// Forgets everything: the Mac was plugged in.
    mutating func reset() {
        // Nothing known.
        entries = [:]
    }
}
