// Foundation provides basic types.
import Foundation

/// The time, for waiting until the lock screen is up. Tests bring a made-up one.
@MainActor
public protocol LockClock: Sendable {
    /// The time since some moment in the past. It stands still while the Mac sleeps, as macOS's own animations do.
    var now: Duration { get }
    /// Waits.
    /// - Parameter length: How long at least.
    /// - Throws: When whoever waits is cancelled.
    func sleep(for length: Duration) async throws
}

/// The Mac's own clock.
struct SystemLockClock: LockClock {
    /// Where the counting begins. Only differences matter.
    private static let start = SuspendingClock.now

    /// The time since then, without the Mac's sleep.
    var now: Duration {
        // The difference.
        SuspendingClock.now - Self.start
    }

    /// Waits on the same clock.
    /// - Parameter length: How long at least.
    func sleep(for length: Duration) async throws {
        // One wake-up at the end.
        try await Task.sleep(for: length, clock: .suspending)
    }
}
