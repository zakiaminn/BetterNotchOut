/// A handle for a change subscription (settings, permissions); call `cancel()` to stop it.
///
/// Subscriptions don't cancel themselves on deinit: keep the handle, or give it to a feature's
/// `ResourceLedger`, which cancels it when the feature stops.
@MainActor
public final class ChangeSubscription {
    /// Removes the handler from whatever it was registered with; nil once cancelled.
    private var onCancel: (@MainActor () -> Void)?

    /// Creates a subscription that runs `onCancel` when cancelled.
    /// - Parameter onCancel: Removes the handler from its source.
    public init(onCancel: @escaping @MainActor () -> Void) {
        // Keep the removal closure until cancel().
        self.onCancel = onCancel
    }

    /// True until `cancel()` runs.
    public var isActive: Bool {
        // Still holding the removal closure means not yet cancelled.
        onCancel != nil
    }

    /// Stops the subscription. Calling it twice is harmless.
    public func cancel() {
        // Run the removal once.
        onCancel?()
        // Drop it so a second cancel does nothing.
        onCancel = nil
    }
}
