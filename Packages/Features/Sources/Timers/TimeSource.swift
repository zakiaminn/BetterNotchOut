// CoreGraphics provides CGEventSource, which reports how long the user has been away.
import CoreGraphics
// Foundation provides Date.
import Foundation

/// Reads a monotonic clock that keeps counting while the Mac sleeps.
///
/// Timers keep a deadline on this clock and compute what's left from it instead of counting
/// ticks, so a late or missed tick changes nothing and they never drift (PRD §13, M4: under
/// 100 ms per hour). Tests inject a manual source.
protocol TimeSource: Sendable {
    /// The current instant.
    var now: ContinuousClock.Instant { get }
}

/// The real clock: `ContinuousClock`, which reads `mach_continuous_time` and so includes sleep.
struct SystemTimeSource: TimeSource {
    /// Creates the source.
    init() {}

    /// Now on the continuous clock.
    var now: ContinuousClock.Instant {
        // Ask the clock.
        ContinuousClock.now
    }
}

/// Tells how long the user has been away from the keyboard and pointer.
protocol IdleSource: Sendable {
    /// Seconds since the last keyboard, pointer or trackpad event in this login session.
    var secondsSinceLastInput: TimeInterval { get }
}

/// The real idle time, from the window server's event source. Needs no permission.
struct SystemIdleSource: IdleSource {
    /// Creates the source.
    init() {}

    /// Seconds since any input event.
    var secondsSinceLastInput: TimeInterval {
        // `~0` is kCGAnyInputEventType: the newest event of any input kind.
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .null)
    }
}

/// Converts between the continuous clock and wall-clock dates, for views that schedule by `Date`.
enum ClockBridge {
    /// The wall-clock date of an instant on the continuous clock.
    /// - Parameters:
    ///   - instant: The instant to convert.
    ///   - now: The continuous clock's now, read at the same moment as `date`.
    ///   - date: The wall clock's now.
    static func date(of instant: ContinuousClock.Instant, now: ContinuousClock.Instant, date: Date = Date()) -> Date {
        // The offset from now, in seconds (negative for the past).
        let offset = (instant - now).seconds
        // Shift the wall clock by the same amount.
        return date.addingTimeInterval(offset)
    }
}

extension Duration {
    /// The duration in seconds, as a Double.
    var seconds: Double {
        // Whole seconds plus the attosecond fraction.
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    /// A duration of a whole number of minutes.
    /// - Parameter minutes: The number of minutes.
    static func minutes(_ minutes: Int) -> Duration {
        // Sixty seconds each.
        .seconds(minutes * 60)
    }
}
