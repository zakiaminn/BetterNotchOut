// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation

/// Example private-framework bridge: SkyLight, the window server's client library.
///
/// This is the template every private bridge follows:
/// 1. it is an actor, so window-server calls never run on the main thread;
/// 2. it checks the kill switch, the macOS version and every symbol before use;
/// 3. it reports why it's unavailable instead of crashing.
///
/// M0 only reads the main connection ID, which later milestones (Spaces, lock screen) build on.
public actor SkyLightBridge {
    /// The shared instance; one connection to the framework is enough for the whole app.
    public static let shared = SkyLightBridge()

    /// The bridge's kill switch (`SystemBridge.SkyLight.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "SkyLight")

    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)

    /// Where the SkyLight binary lives (inside the dyld shared cache on modern macOS).
    static let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

    /// The C signature of `SLSMainConnectionID`: no arguments, returns the connection ID.
    private typealias MainConnectionIDFunction = @convention(c) () -> Int32

    /// The defaults database the kill switch reads; tests inject a private suite.
    private let defaults: UserDefaults
    /// The opened framework, loaded on first use and kept afterwards.
    private var framework: PrivateFramework?
    /// The resolved `SLSMainConnectionID` function, cached after the first lookup.
    private var mainConnectionIDFunction: MainConnectionIDFunction?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A defaults suite to read the kill switch from; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // Open the named suite (tests) or fall back to the app's standard defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks, in order, the kill switch, the macOS version, the framework and the symbol.
    public func availability() -> BridgeAvailability {
        // A user-engaged kill switch wins over everything else.
        guard !Self.killSwitch.isEngaged(in: defaults) else {
            // Report that the bridge was turned off on purpose.
            return .killed
        }
        // Refuse to run on systems older than we've checked.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Report the minimum so diagnostics can show it.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Open the framework lazily the first time it's needed.
        if framework == nil {
            // dlopen the binary; nil means it isn't on this system.
            framework = PrivateFramework(path: Self.frameworkPath)
        }
        // Without the framework there's nothing to call.
        guard let framework else {
            // Report the path we tried.
            return .frameworkMissing(path: Self.frameworkPath)
        }
        // Resolve the symbol lazily and cache it.
        if mainConnectionIDFunction == nil {
            // Look up the C function by name.
            mainConnectionIDFunction = framework.function(
                named: "SLSMainConnectionID", as: MainConnectionIDFunction.self)
        }
        // A missing symbol means Apple renamed or removed it.
        guard mainConnectionIDFunction != nil else {
            // Report which symbol is gone.
            return .symbolMissing(name: "SLSMainConnectionID")
        }
        // Everything checked out.
        return .available
    }

    /// Returns this process's window-server connection ID, or nil when the bridge is unavailable.
    public func mainConnectionID() -> Int32? {
        // Run every check first; they also load and cache the function.
        guard availability().isAvailable, let function = mainConnectionIDFunction else {
            // Unavailable bridges answer nil rather than crash.
            return nil
        }
        // Call into SkyLight.
        return function()
    }
}
