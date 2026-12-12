// Foundation provides the maths.
import Foundation
// SystemBridge provides motion samples.
import SystemBridge

/// Finds knocks on the chassis in the motion sensor's samples (INP-09).
///
/// A knock is a sharp push that comes out of stillness and is over within a tenth of a second.
/// Carrying the Mac or moving the table lasts longer; a hum never rises above what was there
/// before. Typing can look just like a knock, so it's ruled out elsewhere, by asking macOS when the
/// last key was pressed.
struct ChassisDetector: Sendable {
    /// The shortest time between two knocks.
    static let spacing: TimeInterval = 0.12
    /// How long after the peak it must have died down.
    static let decay: TimeInterval = 0.07
    /// How far back stillness is looked for.
    static let stillness: TimeInterval = 0.06
    /// The part of a knock's rise that doesn't count as "before" it.
    static let rise: TimeInterval = 0.015
    /// How quickly gravity's direction is followed, as a time constant.
    static let gravityTime: TimeInterval = 0.1

    /// How strong a knock must be, in g.
    var threshold: Double

    /// The resting acceleration: gravity, in whatever direction the Mac lies.
    private var rest: (x: Double, y: Double, z: Double)?
    /// The last sample's time.
    private var last: TimeInterval = 0
    /// Recent strengths, oldest first.
    private var recent: [(time: TimeInterval, strength: Double)] = []
    /// A push that may turn out to be a knock: when it began and its peak.
    private var candidate: (start: TimeInterval, peak: Double, peakTime: TimeInterval)?
    /// When the last push began, knock or not.
    private var lastPush: TimeInterval = -.infinity
    /// The strongest since it was last asked, for the meter.
    private var strongest = 0.0

    /// Creates a detector.
    /// - Parameter threshold: How strong a knock must be, in g.
    init(threshold: Double) {
        // Kept.
        self.threshold = threshold
    }

    /// The strength a knock needs at a sensitivity.
    /// - Parameter sensitivity: From 0 (firm knocks only) to 1 (the lightest).
    static func threshold(sensitivity: Double) -> Double {
        // From half a g down to three hundredths, evenly to the hand.
        0.5 * pow(0.06, min(1, max(0, sensitivity)))
    }

    /// The strongest push since this was last asked.
    mutating func takeStrongest() -> Double {
        // Starts over.
        defer { strongest = 0 }
        // Until now.
        return strongest
    }

    /// Takes a sample.
    /// - Parameter sample: The sample.
    /// - Returns: When a knock began, once it's sure to be one.
    mutating func feed(_ sample: MotionSample) -> TimeInterval? {
        // How hard it's pushed, without gravity.
        let strength = strength(of: sample)
        // For the meter.
        strongest = max(strongest, strength)
        // What's too old to matter.
        let oldest = sample.time - Self.stillness
        // Dropped from the front, where the oldest are: looking at all of them 200 times a second costs more.
        while let first = recent.first, first.time < oldest { recent.removeFirst() }
        // Kept for the next ones.
        defer { recent.append((sample.time, strength)) }
        // A push being looked at.
        if let candidate { return judge(candidate, strength: strength, at: sample.time) }
        // Strong enough, and not the tail of the last one.
        guard strength >= threshold, sample.time - lastPush >= Self.spacing else { return nil }
        // Counted from here, knock or not.
        lastPush = sample.time
        // Nearly still until just before.
        let before = recent.lazy.filter { sample.time - $0.time > Self.rise }.map(\.strength).max() ?? 0
        // Otherwise it's part of something longer.
        guard before < threshold * 0.4 else { return nil }
        // Maybe.
        candidate = (sample.time, strength, sample.time)
        // Not sure yet.
        return nil
    }

    /// Follows a push until it's clear what it was.
    /// - Parameters:
    ///   - push: The push so far.
    ///   - strength: The strength now.
    ///   - time: The time now.
    /// - Returns: When it began, if it was a knock.
    private mutating func judge(
        _ push: (start: TimeInterval, peak: Double, peakTime: TimeInterval), strength: Double, at time: TimeInterval
    ) -> TimeInterval? {
        // Still rising.
        if strength > push.peak, time - push.start < Self.decay {
            // The new peak.
            candidate = (push.start, strength, time)
            // Not sure yet.
            return nil
        }
        // Not long enough to tell.
        guard time - push.peakTime >= Self.decay else { return nil }
        // Decided either way.
        candidate = nil
        // Over by now: a knock. Still going: the Mac is being moved.
        let tail = recent.lazy.filter { time - $0.time < 0.02 }.map(\.strength).max() ?? strength
        // A third of the peak is dying down.
        return max(tail, strength) < push.peak * 0.35 ? push.start : nil
    }

    /// How hard the chassis is pushed, without gravity.
    /// - Parameter sample: The sample.
    private mutating func strength(of sample: MotionSample) -> Double {
        // The first one is the resting position; so is the first after a pause.
        guard let rest, sample.time - last < 0.5, sample.time >= last else {
            // Starts from here.
            self.rest = (sample.x, sample.y, sample.z)
            // Now.
            last = sample.time
            // Nothing to compare with.
            return 0
        }
        // How far the resting position follows.
        let share = min(1, (sample.time - last) / Self.gravityTime)
        // Now.
        last = sample.time
        // The difference from rest.
        let (x, y, z) = (sample.x - rest.x, sample.y - rest.y, sample.z - rest.z)
        // Followed slowly.
        self.rest = (rest.x + x * share, rest.y + y * share, rest.z + z * share)
        // Its length.
        return (x * x + y * y + z * z).squareRoot()
    }
}
