// Foundation provides the maths.
import Foundation
// Observation redraws the Settings page.
import Observation
// SystemBridge says whether the sensor can be read.
import SystemBridge

/// What the calibration meter in Settings shows (INP-09).
///
/// The running feature feeds it only while somebody is looking, so it costs nothing otherwise.
@MainActor
@Observable
final class KnockMeter {
    /// The meter the Settings page shows.
    static let shared = KnockMeter()

    /// The weakest push the meter shows, in g.
    static let weakest = 0.01
    /// The strongest.
    static let strongest = 0.6

    /// Whether the chassis can be felt; nil until it's known.
    var availability: MotionAvailability?
    /// Whether the sensor is running now.
    var isRunning = false
    /// The last push, from 0 to 1.
    var level = 0.0
    /// The last knocks counted: where and how many.
    var lastKnock: (source: KnockSource, count: Int)?
    /// Told when somebody starts or stops looking.
    @ObservationIgnored var watchingChanged: (@MainActor () -> Void)?
    /// How many views show it.
    private(set) var watchers = 0

    /// Somebody is looking.
    var isWatched: Bool { watchers > 0 }

    /// A view appeared or disappeared.
    /// - Parameter isVisible: Which.
    func watch(_ isVisible: Bool) {
        // Never below none.
        watchers = max(0, watchers + (isVisible ? 1 : -1))
        // Told.
        watchingChanged?()
    }

    /// Where a strength is on the meter, from 0 to 1; each step is the same factor, like loudness.
    /// - Parameter strength: The strength in g.
    static func position(of strength: Double) -> Double {
        // Nothing.
        guard strength > weakest else { return 0 }
        // On a logarithmic scale.
        return min(1, log(strength / weakest) / log(strongest / weakest))
    }

    /// Takes a new push, letting the bar fall slowly so a knock can be seen.
    /// - Parameter strength: The strongest since the last time, in g.
    func show(strength: Double) {
        // Up at once, down bit by bit.
        level = max(Self.position(of: strength), level * 0.85)
    }
}
