// AppKit provides NSWindow.
import AppKit

/// Everything a running feature holds on to, so stopping it can release all of it.
///
/// PRD goal 4: turning a feature off tears down its timers, observers, taps and windows. Features
/// acquire those through their ledger instead of directly; the registry then checks the ledger is
/// empty after `stop()`, and the lifecycle tests assert the same for every feature.
@MainActor
public final class ResourceLedger {
    /// The kinds of resource a feature can hold.
    public enum Kind: String, CaseIterable, Sendable {
        /// A repeating or one-shot timer.
        case timer
        /// A notification or change observer.
        case observer
        /// An async task.
        case task
        /// A CGEvent tap (from M3 on).
        case eventTap
        /// A window the feature owns.
        case window
        /// Something registered with the core, such as a tab.
        case registration
    }

    /// Identifies one tracked resource so it can be released early.
    public struct Token: Hashable, Sendable {
        /// A unique, increasing number.
        public let id: UInt64
        /// What kind of resource it is.
        public let kind: Kind
    }

    /// One tracked resource and how to release it.
    private struct Entry {
        /// The resource kind, for counting.
        let kind: Kind
        /// Releases the resource.
        let release: @MainActor () -> Void
    }

    /// Live resources by token ID.
    private var entries: [UInt64: Entry] = [:]
    /// The next token ID to hand out.
    private var nextID: UInt64 = 0

    /// Creates an empty ledger.
    public init() {}

    /// True when the ledger holds nothing.
    public var isEmpty: Bool {
        // No entries means nothing to release.
        entries.isEmpty
    }

    /// How many resources of one kind are held.
    /// - Parameter kind: The kind to count.
    public func count(of kind: Kind) -> Int {
        // Count entries of that kind.
        entries.values.filter { $0.kind == kind }.count
    }

    /// Non-zero counts per kind, for leak reports.
    public var summary: [Kind: Int] {
        // Start with no counts.
        var result: [Kind: Int] = [:]
        // Tally each entry.
        for entry in entries.values {
            // Add one to its kind.
            result[entry.kind, default: 0] += 1
        }
        // Hand back the tally.
        return result
    }

    /// Tracks any resource with a custom release closure.
    /// - Parameters:
    ///   - kind: What kind of resource it is.
    ///   - release: Releases it; called exactly once.
    /// - Returns: A token to release it early.
    @discardableResult
    public func track(_ kind: Kind, release: @escaping @MainActor () -> Void) -> Token {
        // Take the next ID.
        let token = makeToken(kind)
        // Store the entry.
        entries[token.id] = Entry(kind: kind, release: release)
        // Hand back the token.
        return token
    }

    /// Releases one resource now. Unknown or already-released tokens are ignored.
    /// - Parameter token: The resource to release.
    public func release(_ token: Token) {
        // Remove the entry first so a re-entrant release can't run it twice.
        guard let entry = entries.removeValue(forKey: token.id) else { return }
        // Release it.
        entry.release()
    }

    /// Releases everything, newest first (the reverse of acquisition order).
    public func releaseAll() {
        // Newest first, so later resources that depend on earlier ones go away first.
        for id in entries.keys.sorted(by: >) {
            // Remove the entry first so a re-entrant release can't run it twice.
            guard let entry = entries.removeValue(forKey: id) else { continue }
            // Release it.
            entry.release()
        }
    }

    /// Observes a notification on the main actor until released.
    /// - Parameters:
    ///   - name: The notification to observe.
    ///   - object: Only notifications from this sender, or nil for any.
    ///   - center: The center to observe (default, workspace or distributed).
    ///   - handler: Runs on the main actor for each notification.
    @discardableResult
    public func observe(
        _ name: Notification.Name,
        object: AnyObject? = nil,
        in center: NotificationCenter = .default,
        handler: @escaping @MainActor () -> Void
    ) -> Token {
        // Reuse the payload variant with an empty payload.
        observe(name, object: object, in: center, extract: { _ in () }, handler: { _ in handler() })
    }

    /// Observes a notification and hands a Sendable payload taken from it to the main actor.
    ///
    /// `Notification` itself isn't Sendable, so `extract` pulls out what the handler needs
    /// (a userInfo value, the sender's identifier) before the hop to the main actor.
    /// - Parameters:
    ///   - name: The notification to observe.
    ///   - object: Only notifications from this sender, or nil for any.
    ///   - center: The center to observe (default, workspace or distributed).
    ///   - extract: Reads the payload from the notification.
    ///   - handler: Receives the payload on the main actor.
    @discardableResult
    public func observe<Payload: Sendable>(
        _ name: Notification.Name,
        object: AnyObject? = nil,
        in center: NotificationCenter = .default,
        extract: @escaping @Sendable (Notification) -> Payload,
        handler: @escaping @MainActor (Payload) -> Void
    ) -> Token {
        // Deliver on the main queue so the handler can run on the main actor.
        let observer = center.addObserver(forName: name, object: object, queue: .main) { notification in
            // Pull the payload out before leaving the notification's context.
            let payload = extract(notification)
            // The main queue is the main actor's executor.
            MainActor.assumeIsolated {
                // Forward the payload.
                handler(payload)
            }
        }
        // Removing the observer is the release.
        return track(.observer) {
            // Remove from the same center.
            center.removeObserver(observer)
        }
    }

    /// Tracks a change subscription (settings, permissions) and cancels it on release.
    /// - Parameter subscription: The subscription to own.
    @discardableResult
    public func own(_ subscription: ChangeSubscription) -> Token {
        // Cancelling is the release.
        track(.observer) {
            // Stop receiving changes.
            subscription.cancel()
        }
    }

    /// Runs `handler` every `interval` seconds on the main run loop until released.
    ///
    /// PRD rule 2: timers get at least 10% leeway so macOS can batch wakeups.
    /// - Parameters:
    ///   - interval: Seconds between firings.
    ///   - leeway: Fraction of the interval macOS may shift a firing by; values below 0.1 are raised to 0.1.
    ///   - handler: Runs on the main actor.
    @discardableResult
    public func repeating(
        every interval: TimeInterval,
        leeway: Double = 0.1,
        handler: @escaping @MainActor () -> Void
    ) -> Token {
        // Build the timer without scheduling it yet.
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            // Timers on the main run loop fire on the main thread.
            MainActor.assumeIsolated {
                // Run the work.
                handler()
            }
        }
        // Apply the leeway, never less than 10%.
        timer.tolerance = interval * max(leeway, 0.1)
        // Schedule it on the main run loop in common modes, so it also fires while menus track.
        RunLoop.main.add(timer, forMode: .common)
        // Invalidating is the release.
        return track(.timer) {
            // Stop and unschedule the timer.
            timer.invalidate()
        }
    }

    /// Starts a task on the main actor that is cancelled on release.
    ///
    /// The entry removes itself when the task finishes on its own, so a finished task doesn't
    /// count as a held resource.
    /// - Parameter operation: The async work.
    @discardableResult
    public func task(_ operation: @escaping @MainActor () async -> Void) -> Token {
        // Reserve the token first so the task can remove its own entry.
        let token = makeToken(.task)
        // Start the work.
        let task = Task { @MainActor [weak self] in
            // Run the feature's operation.
            await operation()
            // Finished on its own: drop the entry without cancelling anything.
            self?.entries[token.id] = nil
        }
        // Cancelling is the release.
        entries[token.id] = Entry(kind: .task) {
            // Ask the task to stop.
            task.cancel()
        }
        // Hand back the token.
        return token
    }

    /// Takes ownership of a window and closes it on release.
    /// - Parameter window: The window to own.
    @discardableResult
    public func own(_ window: NSWindow) -> Token {
        // Closing is the release.
        track(.window) {
            // Hide it immediately.
            window.orderOut(nil)
            // Close it so AppKit tears it down.
            window.close()
        }
    }

    /// Hands out the next token.
    /// - Parameter kind: The resource kind.
    private func makeToken(_ kind: Kind) -> Token {
        // Advance the counter.
        nextID &+= 1
        // Build the token.
        return Token(id: nextID, kind: kind)
    }
}
