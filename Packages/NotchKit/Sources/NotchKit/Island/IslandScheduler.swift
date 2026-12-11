// Foundation provides TimeInterval.
import Foundation

/// One delayed action that can be cancelled before it runs.
@MainActor
public protocol ScheduledWork: AnyObject {
    /// Prevents the action from running. Harmless after it ran.
    func cancel()
}

/// Runs one-shot delayed actions on the main actor. Injected so tests can control time.
@MainActor
public protocol IslandScheduler: AnyObject {
    /// Runs `action` once after `delay` seconds unless cancelled first.
    /// - Parameters:
    ///   - delay: Seconds to wait.
    ///   - action: The work to run on the main actor.
    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ScheduledWork
}

/// The real scheduler: one sleeping task per delay, so nothing runs (and nothing wakes the CPU)
/// unless the island is actually waiting on something.
@MainActor
public final class TaskIslandScheduler: IslandScheduler {
    /// A pending task, cancelled through `ScheduledWork`.
    private final class Work: ScheduledWork {
        /// The sleeping task.
        let task: Task<Void, Never>

        /// Wraps a task.
        /// - Parameter task: The sleeping task.
        init(task: Task<Void, Never>) {
            // Keep it for cancel().
            self.task = task
        }

        /// Cancels the sleep, so the action never runs.
        func cancel() {
            // Wake the task with cancellation.
            task.cancel()
        }
    }

    /// Creates the scheduler.
    public init() {}

    /// Sleeps on the main actor, then runs the action if still wanted.
    public func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ScheduledWork {
        // Start the sleeping task.
        let task = Task { @MainActor in
            // 10% tolerance lets macOS coalesce the wakeup with others (PRD rule 2).
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay * 0.1))
            // Cancelled while sleeping: do nothing.
            guard !Task.isCancelled else { return }
            // Run the action.
            action()
        }
        // Hand back a cancellable handle.
        return Work(task: task)
    }
}
