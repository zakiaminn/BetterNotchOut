/// A value that only changes once a new one has held for a while.
///
/// Apps let go of the microphone for a moment while they switch headphones, and ask for it for a
/// moment to test it. Neither starts or ends a call.
@MainActor
public final class SteadySignal<Value: Equatable> {
    /// The value everyone goes by.
    public private(set) var value: Value
    /// The new value, while it's waited for.
    private var pending: Value?
    /// Runs when the value changed.
    private let onChange: @MainActor (Value) -> Void
    /// Wakes when the new value held long enough.
    private let alarm = DeadlineAlarm()

    /// Creates the signal.
    /// - Parameters:
    ///   - value: The first value.
    ///   - onChange: Runs when the value changed.
    public init(_ value: Value, onChange: @escaping @MainActor (Value) -> Void) {
        // Kept.
        self.value = value
        // Kept.
        self.onChange = onChange
    }

    /// Takes in what's true now.
    /// - Parameters:
    ///   - new: The value.
    ///   - hold: How long it has to stay that way before it counts.
    public func set(_ new: Value, after hold: Duration) {
        // Back to what it was: the new one didn't last.
        guard new != value else { return cancel() }
        // Already waited for; its time runs from when it was first seen.
        guard new != pending else { return }
        // Waited for now.
        pending = new
        // An earlier one is over.
        alarm.cancel()
        // Counts then.
        alarm.arm(at: .now + hold) { [weak self] in self?.settle(new) }
    }

    /// Takes a value at once, without telling anyone.
    /// - Parameter value: The value.
    public func reset(to value: Value) {
        // Nothing is waited for.
        cancel()
        // From now on.
        self.value = value
    }

    /// Stops waiting for a new value.
    public func cancel() {
        // Nobody.
        pending = nil
        // No wake-up.
        alarm.cancel()
    }

    /// The new value held.
    /// - Parameter new: The value.
    private func settle(_ new: Value) {
        // No longer waited for.
        pending = nil
        // From now on.
        value = new
        // Told.
        onChange(new)
    }
}
