// Foundation provides UUID.
import Foundation
// Observation provides the @Observable macro.
import Observation

/// Whether the user is in a focus session right now, for features that follow it (M4).
///
/// The Pomodoro timer reports its focus sessions here; focus sounds can play during them and the
/// activity rings count their minutes, without those features knowing about each other. It's a
/// signal, not a timer: nothing runs while nobody reports.
@MainActor
@Observable
public final class FocusSession {
    /// The one session signal every feature shares.
    public static let shared = FocusSession()

    /// Whether a focus session is running.
    public private(set) var isFocusing = false
    /// The feature that reported the running session, if any.
    public private(set) var source: FeatureID?

    /// Handlers to run after a change.
    @ObservationIgnored private var handlers: [UUID: @MainActor (Bool) -> Void] = [:]

    /// Creates a signal; features use `shared`, tests make their own.
    public init() {}

    /// Reports that a focus session started or ended.
    /// - Parameters:
    ///   - focusing: Whether one is running now.
    ///   - source: The feature reporting it.
    public func set(_ focusing: Bool, from source: FeatureID) {
        // Starting and ending are checked differently.
        if focusing {
            // Already running for this feature: nothing changes.
            guard !(isFocusing && self.source == source) else { return }
        } else {
            // Only a running session, and only its own feature, can end it.
            guard isFocusing, self.source == source else { return }
        }
        // Store the new state.
        isFocusing = focusing
        // Remember who reported it, or forget when it ended.
        self.source = focusing ? source : nil
        // Tell the followers.
        for handler in handlers.values {
            // Pass the new state.
            handler(focusing)
        }
    }

    /// Runs `handler` after each change, until the subscription is cancelled.
    /// - Parameter handler: Receives whether a session is running.
    public func onChange(perform handler: @escaping @MainActor (Bool) -> Void) -> ChangeSubscription {
        // A key for this handler.
        let id = UUID()
        // Store it.
        handlers[id] = handler
        // Cancelling removes exactly this handler.
        return ChangeSubscription { [weak self] in
            // Forget it.
            self?.handlers[id] = nil
        }
    }
}
