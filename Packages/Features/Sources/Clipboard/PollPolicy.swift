// CoreGraphics provides the HID idle time.
import CoreGraphics
// Foundation provides ProcessInfo and TimeInterval.
import Foundation

/// What the clipboard poll's interval depends on, sampled before each wait.
struct PollConditions: Sendable, Equatable {
    /// Seconds since the last keyboard, mouse or trackpad event.
    var idleSeconds: TimeInterval = 0
    /// The screen is locked or every display is asleep: nobody can copy anything.
    var isSuspended = false
    /// Low Power Mode is on.
    var isLowPowerMode = false
    /// The Mac's thermal state.
    var thermalState: ProcessInfo.ThermalState = .nominal
    /// Seconds since the pasteboard last changed (a large number when it hasn't since launch).
    var secondsSinceLastChange: TimeInterval = .infinity
}

/// The clipboard poll's schedule: the longest interval that still feels instant, with leeway, backing off when nobody's there.
///
/// `NSPasteboard` has no change notification, so `changeCount` has to be polled. The schedule
/// keeps that to the fewest wakeups that still feel instant:
/// - 1.5 s while the user is active, which keeps the whole app inside the 1 wakeup/s budget;
/// - 0.3 s for a few seconds after a change, because copies come in bursts (copy twice to open,
///   copying several snippets in a row);
/// - 6 s once the user has been idle for a minute (nothing gets copied without input);
/// - none while the screen is locked or asleep;
/// - twice as slow in Low Power Mode or at serious thermal pressure, four times at critical.
///
/// The moments where staleness would show are covered by immediate checks instead of polling:
/// opening the island, switching apps and pressing the history shortcut all check at once.
enum PollPolicy {
    /// Interval while the user is active.
    static let active: Duration = .milliseconds(1500)
    /// Interval right after a change.
    static let burst: Duration = .milliseconds(300)
    /// How long the burst rate lasts after a change, in seconds.
    static let burstWindow: TimeInterval = 4
    /// Interval once the user is idle.
    static let idle: Duration = .seconds(6)
    /// Seconds without input after which the user counts as idle (over 60 s).
    static let idleThreshold: TimeInterval = 60
    /// Fraction of each interval macOS may shift a wakeup by, to batch it with others (at least 10 %).
    static let leewayFraction = 0.2
    /// The slowest the poll ever gets while running.
    static let longest: Duration = .seconds(30)

    /// The wait before the next check, or nil to stop polling until conditions change.
    /// - Parameter conditions: The current conditions.
    static func interval(for conditions: PollConditions) -> Duration? {
        // Locked or asleep: no polling at all; unlocking triggers a check.
        guard !conditions.isSuspended else { return nil }
        // The base rate for the user's activity.
        let base: Duration
        // Idle users copy nothing.
        if conditions.idleSeconds > idleThreshold {
            // Slow rate.
            base = idle
        } else if conditions.secondsSinceLastChange < burstWindow {
            // Just changed: more copies are likely.
            base = burst
        } else {
            // Normal active rate.
            base = active
        }
        // Energy multiplier.
        var factor = 1
        // Low Power Mode halves the rate.
        if conditions.isLowPowerMode { factor *= 2 }
        // Thermal pressure slows it further.
        switch conditions.thermalState {
        // Serious: half the rate.
        case .serious: factor *= 2
        // Critical: a quarter.
        case .critical: factor *= 4
        // Nominal and fair: no change.
        default: break
        }
        // Apply, capped at the slowest rate.
        return min(base * factor, longest)
    }

    /// How far macOS may move a wakeup for an interval.
    /// - Parameter interval: The interval.
    static func tolerance(for interval: Duration) -> Duration {
        // A fixed fraction of the interval.
        interval * leewayFraction
    }
}

/// Reads the system conditions the poll depends on. Safe off the main thread.
enum SystemConditionsReader {
    /// Seconds since the last input event of any kind. Needs no permission.
    static func idleSeconds() -> TimeInterval {
        // `kCGAnyInputEventType` (~0) isn't a named case; imported C enums accept any raw value.
        let anyInput = CGEventType(rawValue: ~0) ?? .mouseMoved
        // The HID system's idle time.
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    }

    /// The current conditions, given what the caller tracks itself.
    /// - Parameters:
    ///   - isSuspended: Locked or asleep, tracked from workspace notifications.
    ///   - lastChange: When the pasteboard last changed, if it has.
    ///   - now: The current time.
    static func current(isSuspended: Bool, lastChange: Date?, now: Date) -> PollConditions {
        // Fill each field.
        PollConditions(
            idleSeconds: idleSeconds(),
            isSuspended: isSuspended,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            secondsSinceLastChange: lastChange.map { now.timeIntervalSince($0) } ?? .infinity)
    }
}
