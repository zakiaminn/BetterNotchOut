/// Lets a burst through and then only so many per second: a loop in someone's script must not bury
/// the island.
public struct RateLimit: Sendable {
    /// How many may come at once.
    private let burst: Double
    /// How many more are allowed each second.
    private let perSecond: Double
    /// How many are allowed now.
    private var left: Double
    /// When that was counted.
    private var counted: ContinuousClock.Instant

    /// Creates a full allowance.
    /// - Parameters:
    ///   - burst: How many may come at once.
    ///   - perSecond: How many more are allowed each second.
    ///   - now: The time.
    public init(burst: Int, perSecond: Double, now: ContinuousClock.Instant = .now) {
        // Kept.
        self.burst = Double(burst)
        // Kept.
        self.perSecond = perSecond
        // All of it.
        left = Double(burst)
        // From now.
        counted = now
    }

    /// Takes one, if there's one left.
    /// - Parameter now: The time.
    /// - Returns: Whether it's allowed.
    public mutating func take(now: ContinuousClock.Instant = .now) -> Bool {
        // What came back since.
        left = min(burst, left + max(0, (now - counted).timeInterval) * perSecond)
        // Counted.
        counted = now
        // Used up.
        guard left >= 1 else { return false }
        // One less.
        left -= 1
        // Allowed.
        return true
    }
}
