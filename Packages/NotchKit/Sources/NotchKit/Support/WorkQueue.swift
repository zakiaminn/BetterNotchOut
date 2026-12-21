/// Runs asynchronous steps one after another, in the order they were added.
///
/// A feature that turns something in another actor on and off quickly (a permission that comes and
/// goes) uses it so "off" can never overtake "on".
@MainActor
public final class WorkQueue {
    /// The newest step; it waits for the one before it.
    private var last: Task<Void, Never>?

    /// Creates an empty queue.
    public init() {}

    /// Adds a step.
    /// - Parameter work: The step.
    public func add(_ work: @escaping @MainActor () async -> Void) {
        // The one before it.
        let previous = last
        // Then this one.
        last = Task {
            // Its turn comes.
            await previous?.value
            // Done.
            await work()
        }
    }

    /// Waits until every step added so far is done.
    public func finish() async {
        // The newest comes last.
        await last?.value
    }
}
