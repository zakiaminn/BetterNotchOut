// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation

/// Asks the window server whether anything is capturing the screen right now: a screen recording,
/// screen sharing, a video call sharing the screen (BEH-05 "hidden everywhere").
///
/// Uses SkyLight's `SLSIsScreenWatcherPresent`, which turns true while any capture is running.
/// There is no change notification for it, so the caller polls it, and only while the user chose
/// "hidden everywhere". Like every private bridge it's an actor, checks its kill switch, the macOS
/// version and the symbol, and reports why it's unavailable instead of crashing.
public actor ScreenCaptureBridge {
    /// The shared instance.
    public static let shared = ScreenCaptureBridge()

    /// The bridge's kill switch (`SystemBridge.ScreenCapture.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "ScreenCapture")

    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)

    /// The C signature of `SLSIsScreenWatcherPresent`: no arguments, returns a Boolean.
    private typealias WatcherPresentFunction = @convention(c) () -> Bool

    /// The defaults database the kill switch reads; tests inject a private suite.
    private let defaults: UserDefaults
    /// The opened framework, loaded on first use and kept afterwards.
    private var framework: PrivateFramework?
    /// The resolved function, cached after the first lookup.
    private var watcherPresentFunction: WatcherPresentFunction?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A defaults suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // Open the named suite (tests) or fall back to the app's standard defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks, in order, the kill switch, the macOS version, the framework and the symbol.
    public func availability() -> BridgeAvailability {
        // A user-engaged kill switch wins over everything else.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Refuse to run on systems older than we've checked.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Report the minimum so diagnostics can show it.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Open the framework lazily the first time it's needed.
        if framework == nil {
            // SkyLight is where the window server's client calls live.
            framework = PrivateFramework(path: SkyLightBridge.frameworkPath)
        }
        // Without the framework there's nothing to call.
        guard let framework else { return .frameworkMissing(path: SkyLightBridge.frameworkPath) }
        // Resolve the symbol lazily and cache it.
        if watcherPresentFunction == nil {
            // Look up the C function by name.
            watcherPresentFunction = framework.function(
                named: "SLSIsScreenWatcherPresent", as: WatcherPresentFunction.self)
        }
        // A missing symbol means Apple renamed or removed it.
        guard watcherPresentFunction != nil else { return .symbolMissing(name: "SLSIsScreenWatcherPresent") }
        // Everything checked out.
        return .available
    }

    /// Whether a capture is running; nil when the bridge is unavailable.
    public func isCaptureActive() -> Bool? {
        // Run every check first; they also load and cache the function.
        guard availability().isAvailable, let function = watcherPresentFunction else { return nil }
        // Ask the window server.
        return function()
    }
}
