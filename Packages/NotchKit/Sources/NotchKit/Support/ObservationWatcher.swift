// Observation provides withObservationTracking.
import Observation

/// Runs a handler whenever any observable value read by `track` changes, until cancelled.
///
/// `withObservationTracking` fires only once per registration; this re-registers after each
/// change, so code outside SwiftUI can follow `@Observable` models (the tab and status
/// registries) without polling.
@MainActor
public final class ObservationWatcher {
    /// Reads the values to watch.
    private let track: @MainActor () -> Void
    /// Runs after a change.
    private let onChange: @MainActor () -> Void
    /// False once cancelled.
    private var isActive = true

    /// Starts watching.
    /// - Parameters:
    ///   - track: Reads the observable values to watch.
    ///   - onChange: Runs on the main actor after any of them changes.
    public init(track: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        // Store the reader.
        self.track = track
        // Store the handler.
        self.onChange = onChange
        // Register for the first change.
        register()
    }

    /// Stops watching. The pending registration fires once more and is ignored.
    public func cancel() {
        // Ignore anything still pending.
        isActive = false
    }

    /// Reads the values inside a tracking scope, so the next change calls back.
    private func register() {
        // Track every observable read made by `track`.
        withObservationTracking {
            // Read the values.
            track()
        } onChange: { [weak self] in
            // The change hasn't been applied yet when this runs, so hop to the next main-actor turn.
            Task { @MainActor [weak self] in
                // Gone or cancelled: stop.
                guard let self, self.isActive else { return }
                // Tell the owner.
                self.onChange()
                // And watch for the next change.
                self.register()
            }
        }
    }
}
