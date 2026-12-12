// Foundation provides basic types.
import Foundation

/// A stopwatch as a plain value (TIME-02).
///
/// Like the countdown it never counts ticks: it keeps the time banked before the last start and
/// the instant of that start, and computes the total when asked.
struct Stopwatch: Equatable, Sendable {
    /// Time banked from earlier runs.
    private(set) var banked: Duration = .zero
    /// When the current run started, while running.
    private(set) var startedAt: ContinuousClock.Instant?
    /// Lap totals, oldest first: the elapsed time when each lap was taken.
    private(set) var laps: [Duration] = []

    /// Creates a stopwatch at zero.
    init() {}

    /// Whether it's running.
    var isRunning: Bool {
        // Running means a run is in progress.
        startedAt != nil
    }

    /// Whether it was started and not reset.
    var isActive: Bool {
        // Running, or paused with time on it.
        isRunning || banked > .zero
    }

    /// The total elapsed time at a moment.
    /// - Parameter now: The moment, on the continuous clock.
    func elapsed(at now: ContinuousClock.Instant) -> Duration {
        // Banked time plus the current run, if any.
        banked + (startedAt.map { max(.zero, now - $0) } ?? .zero)
    }

    /// Starts or continues.
    /// - Parameter now: The moment it starts.
    mutating func start(at now: ContinuousClock.Instant) {
        // Already running: nothing to do.
        guard startedAt == nil else { return }
        // Remember when this run began.
        startedAt = now
    }

    /// Pauses, banking the current run.
    /// - Parameter now: The moment it pauses.
    mutating func pause(at now: ContinuousClock.Instant) {
        // Only a running stopwatch can pause.
        guard let startedAt else { return }
        // Bank the run.
        banked += max(.zero, now - startedAt)
        // No run in progress.
        self.startedAt = nil
    }

    /// Records a lap at the current total.
    /// - Parameter now: The moment of the lap.
    mutating func lap(at now: ContinuousClock.Instant) {
        // Only while running.
        guard isRunning else { return }
        // The total at this moment.
        laps.append(elapsed(at: now))
    }

    /// The length of each lap (the difference between consecutive lap totals), newest first.
    var lapSplits: [Duration] {
        // Pair each lap with the one before it (zero before the first).
        let splits = laps.enumerated().map { index, total in
            // The previous total, or zero.
            total - (index > 0 ? laps[index - 1] : .zero)
        }
        // Newest first for lists.
        return splits.reversed()
    }

    /// Back to zero.
    mutating func reset() {
        // Clear everything.
        self = Stopwatch()
    }
}
