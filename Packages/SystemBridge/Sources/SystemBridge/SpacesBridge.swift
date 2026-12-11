// ColorSync provides CGDisplayCreateUUIDFromDisplayID.
import ColorSync
// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation

/// Asks the window server which displays are showing a full-screen Space (BEH-03).
///
/// Window frames alone can't tell: on a notched Mac a full-screen app's window stops below the
/// camera housing, exactly where a zoomed window with a hidden Dock would. SkyLight's
/// `SLSCopyManagedDisplaySpaces` reports each display's current Space and its type, where 4 means
/// full screen. Like every private bridge it's an actor, checks its kill switch, the macOS version
/// and the symbols, and reports why it's unavailable instead of crashing.
public actor SpacesBridge {
    /// The shared instance.
    public static let shared = SpacesBridge()

    /// The bridge's kill switch (`SystemBridge.Spaces.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "Spaces")

    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)

    /// The Space type SkyLight uses for full-screen Spaces.
    static let fullScreenSpaceType = 4

    /// The C signature of `SLSMainConnectionID`.
    private typealias MainConnectionFunction = @convention(c) () -> Int32
    /// The C signature of `SLSCopyManagedDisplaySpaces`: a connection in, a retained array out.
    private typealias CopySpacesFunction = @convention(c) (Int32) -> Unmanaged<CFArray>?

    /// The defaults database the kill switch reads; tests inject a private suite.
    private let defaults: UserDefaults
    /// The opened framework, loaded on first use and kept afterwards.
    private var framework: PrivateFramework?
    /// The resolved connection function.
    private var mainConnection: MainConnectionFunction?
    /// The resolved Spaces function.
    private var copySpaces: CopySpacesFunction?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A defaults suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // Open the named suite (tests) or fall back to the app's standard defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks, in order, the kill switch, the macOS version, the framework and the symbols.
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
        // Resolve the connection function lazily and cache it.
        if mainConnection == nil {
            // Look it up by name.
            mainConnection = framework.function(named: "SLSMainConnectionID", as: MainConnectionFunction.self)
        }
        // A missing symbol means Apple renamed or removed it.
        guard mainConnection != nil else { return .symbolMissing(name: "SLSMainConnectionID") }
        // Resolve the Spaces function lazily and cache it.
        if copySpaces == nil {
            // Look it up by name.
            copySpaces = framework.function(named: "SLSCopyManagedDisplaySpaces", as: CopySpacesFunction.self)
        }
        // A missing symbol means Apple renamed or removed it.
        guard copySpaces != nil else { return .symbolMissing(name: "SLSCopyManagedDisplaySpaces") }
        // Everything checked out.
        return .available
    }

    /// The displays, out of those given, whose current Space is a full-screen app's; nil when the
    /// bridge is unavailable or the answer has an unexpected shape.
    /// - Parameter displays: The displays to check.
    public func fullScreenDisplays(_ displays: [CGDirectDisplayID]) -> Set<CGDirectDisplayID>? {
        // Run every check first; they also load and cache the functions.
        guard availability().isAvailable, let mainConnection, let copySpaces else { return nil }
        // One entry per display (or a single "Main" entry when displays share Spaces).
        guard let array = copySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        // Hand the parsing to the pure helper.
        return Self.fullScreenDisplays(in: array, displays: displays.map { ($0, Self.uuid(of: $0)) })
    }

    /// Picks the full-screen displays out of SkyLight's answer. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - spaces: SkyLight's array of per-display dictionaries.
    ///   - displays: Each display with its UUID string.
    static func fullScreenDisplays(
        in spaces: [[String: Any]], displays: [(id: CGDirectDisplayID, uuid: String?)]
    ) -> Set<CGDirectDisplayID> {
        // The answer so far.
        var result = Set<CGDirectDisplayID>()
        // Each display entry.
        for entry in spaces {
            // Its current Space.
            guard let current = entry["Current Space"] as? [String: Any],
                (current["type"] as? Int) == fullScreenSpaceType
            else { continue }
            // Which display it belongs to.
            let identifier = entry["Display Identifier"] as? String
            // "Main" means displays share Spaces: it applies to every display.
            if identifier == "Main" {
                // All of them.
                result.formUnion(displays.map(\.id))
            } else {
                // The display with that UUID.
                result.formUnion(displays.filter { $0.uuid == identifier }.map(\.id))
            }
        }
        // Hand back the set.
        return result
    }

    /// A display's UUID string, as SkyLight names displays.
    /// - Parameter display: The display.
    private static func uuid(of display: CGDirectDisplayID) -> String? {
        // ColorSync derives it from the display's EDID.
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
        // As text.
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
