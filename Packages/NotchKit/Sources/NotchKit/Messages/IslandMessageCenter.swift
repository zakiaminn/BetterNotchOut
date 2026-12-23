// AppKit says when the app was started.
import AppKit

/// Takes messages from links and Shortcuts to the feature that shows them, if the user turned it on.
///
/// The app delegate and the Shortcuts action only know this center. As long as the feature is off,
/// nothing they bring gets any further.
@MainActor
public final class IslandMessageCenter {
    /// The one the app uses.
    public static let shared = IslandMessageCenter()
    /// How long after its start the app may still be starting features: a link can be what starts it.
    public static let startup: TimeInterval = 10

    /// Shows a message; nil while the feature is off.
    private var show: (@MainActor (IslandMessage, IslandMessage.Source) -> Void)?
    /// The link that started the app, until the feature is ready.
    private var waiting: IslandMessage?
    /// Not too many.
    private var limit = RateLimit(burst: 5, perSecond: 0.5)
    /// Whether the app is just starting.
    private let isStarting: @MainActor () -> Bool

    /// Creates a center of its own; the app uses `shared`.
    /// - Parameter isStarting: Whether the app is just starting.
    public init(
        isStarting: @escaping @MainActor () -> Bool = {
            // Since macOS launched it.
            NSRunningApplication.current.launchDate.map { Date().timeIntervalSince($0) < startup } ?? false
        }
    ) {
        // Kept.
        self.isStarting = isStarting
    }

    /// Lets messages through from now on.
    /// - Parameter show: Shows one.
    /// - Returns: Stops letting them through when cancelled.
    public func allow(_ show: @escaping @MainActor (IslandMessage, IslandMessage.Source) -> Void) -> ChangeSubscription
    {
        // From now on.
        self.show = show
        // The one that started the app.
        if let waiting, isStarting() { show(waiting, .link) }
        // Shown, or too old.
        waiting = nil
        // Nothing gets through any more after that.
        return ChangeSubscription { [weak self] in self?.show = nil }
    }

    /// Takes a link the system handed to the app.
    /// - Parameter url: The link.
    public func open(_ url: URL) {
        // Never the link itself: it can hold anything.
        do {
            // A message.
            guard let message = try IslandMessage(link: url) else {
                // Nothing we do.
                return Log.app.notice("unknown link ignored")
            }
            // Not yet: kept for the moment the feature starts, which may be never.
            guard show != nil || !isStarting() else {
                waiting = message
                return
            }
            // Shown, if allowed.
            try deliver(message, from: .link)
        } catch {
            // Why not.
            Log.app.notice("link ignored: \(String(describing: error), privacy: .public)")
        }
    }

    /// Shows a message from Shortcuts.
    /// - Parameter message: The message.
    public func run(_ message: IslandMessage) async throws {
        // The action may have started the app: give the feature a moment.
        while show == nil, isStarting() { try await Task.sleep(for: .milliseconds(100)) }
        // Shown, if allowed.
        try deliver(message, from: .shortcut)
    }

    /// Shows a message, if that's allowed and there weren't too many.
    /// - Parameters:
    ///   - message: The message.
    ///   - source: Where it came from.
    private func deliver(_ message: IslandMessage, from source: IslandMessage.Source) throws(IslandMessageError) {
        // Off.
        guard let show else { throw .notAllowed }
        // Too many.
        guard limit.take() else { throw .tooMany }
        // On the island.
        show(message, source)
    }
}
