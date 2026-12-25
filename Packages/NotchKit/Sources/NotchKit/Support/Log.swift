// OSLog provides Logger and OSSignposter.
import OSLog

/// Loggers and the signposter shared by the whole app.
///
/// Everything goes to the unified log (Console.app, `log stream`), never to a file or a server.
/// Anything user-derived must be logged with `privacy: .private`.
public enum Log {
    /// The subsystem every logger uses: the released app's identifier, in builds from source too.
    public static let subsystem = "io.github.zakiaminn.betternotchout"

    /// App lifecycle: launch, quit, restart, login item.
    public static let app = Logger(subsystem: subsystem, category: "app")
    /// Island state transitions and input monitors.
    public static let island = Logger(subsystem: subsystem, category: "island")
    /// Display changes and notch geometry.
    public static let displays = Logger(subsystem: subsystem, category: "displays")
    /// Feature discovery and lifecycle.
    public static let features = Logger(subsystem: subsystem, category: "features")
    /// Settings store and migrations.
    public static let settings = Logger(subsystem: subsystem, category: "settings")
    /// Permission checks and requests.
    public static let permissions = Logger(subsystem: subsystem, category: "permissions")
    /// Whether the app's windows come to the front when somebody opens them.
    public static let windows = Logger(subsystem: subsystem, category: "windows")

    /// Signposts for key paths (island transitions, feature start/stop), visible in Instruments.
    public static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)

    /// A logger for one feature, so each feature's messages can be filtered on their own.
    /// - Parameter featureID: The feature's stable identifier, used as the category.
    public static func feature(_ featureID: String) -> Logger {
        // One category per feature: "feature.<id>".
        Logger(subsystem: subsystem, category: "feature.\(featureID)")
    }
}
