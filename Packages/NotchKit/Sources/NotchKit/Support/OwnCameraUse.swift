// Foundation provides UUID.
import Foundation

/// Whether this app uses a camera itself. macOS only says that a camera is on, not for whom, so the
/// camera guard needs to know when it's for our own mirror.
@MainActor
public final class OwnCameraUse {
    /// The one the app shares.
    public static let shared = OwnCameraUse()
    /// How long a camera may take to turn off after we let go of it.
    private let grace: Duration

    /// Whether it's used, or was until a moment ago.
    public private(set) var isInUse = false
    /// Who wants to know when that ends.
    private var handlers: [UUID: @MainActor () -> Void] = [:]
    /// Wakes when the camera must be off.
    private let ending = DeadlineAlarm()

    /// Creates a record of its own; the app uses `shared`.
    /// - Parameter grace: How long a camera may take to turn off.
    public init(grace: Duration = .seconds(2)) {
        // Kept.
        self.grace = grace
    }

    /// Says our camera is about to turn on.
    public func begin() {
        // Not ending any more.
        ending.cancel()
        // From now on.
        isInUse = true
    }

    /// Says we let go of the camera.
    public func end() {
        // It wasn't used.
        guard isInUse else { return }
        // It takes a moment to turn off.
        ending.cancel()
        // Then it's somebody else's.
        ending.arm(at: .now + grace) { [weak self] in
            // Gone since.
            guard let self else { return }
            // Over.
            isInUse = false
            // Told.
            for handler in handlers.values { handler() }
        }
    }

    /// Follows the end of our own use.
    /// - Parameter handler: Runs when the camera must be off.
    /// - Returns: Stops following when cancelled.
    public func observe(_ handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A key of its own.
        let id = UUID()
        // Kept.
        handlers[id] = handler
        // Forgotten when cancelled.
        return ChangeSubscription { [weak self] in self?.handlers[id] = nil }
    }
}
