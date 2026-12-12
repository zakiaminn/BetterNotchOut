// CoreGraphics provides the public cursor hide and show calls.
import CoreGraphics
// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation

/// Changes the pointer's size and hides it while idle, for presentations.
public protocol PointerControlling: Sendable {
    /// Whether the pointer can be changed on this Mac right now.
    func availability() async -> BridgeAvailability
    /// The pointer's current size (1 is normal), or nil when unavailable.
    func scale() async -> Double?
    /// Sets the pointer's size.
    /// - Parameter scale: 1 is normal; macOS allows up to 4.
    /// - Returns: Whether it changed.
    @discardableResult func setScale(_ scale: Double) async -> Bool
    /// Hides or shows the pointer, even while another app is in front.
    /// - Parameter hidden: Hidden or shown.
    /// - Returns: Whether it changed.
    @discardableResult func setHidden(_ hidden: Bool) async -> Bool
}

/// The pointer's size and visibility through SkyLight, the window server's private client library.
///
/// Follows the bridge template: an actor (so window-server calls never run on the main thread),
/// a kill switch, a minimum macOS, and checked symbols. Hiding uses the public CoreGraphics calls
/// after asking the window server to honour them while another app is in front. It keeps its hide
/// balanced so a show always undoes it.
public actor CursorBridge: PointerControlling {
    /// The shared instance.
    public static let shared = CursorBridge()

    /// The bridge's kill switch (`SystemBridge.Cursor.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "Cursor")

    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)

    /// Where SkyLight lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

    /// `SLSMainConnectionID`: this process's connection to the window server.
    private typealias MainConnectionFunction = @convention(c) () -> Int32
    /// `SLSGetCursorScale`: reads the pointer's size into a float.
    private typealias GetScaleFunction = @convention(c) (Int32, UnsafeMutablePointer<Float>) -> Int32
    /// `SLSSetCursorScale`: sets the pointer's size.
    private typealias SetScaleFunction = @convention(c) (Int32, Float) -> Int32
    /// `SLSSetConnectionProperty`: sets a property on a connection.
    private typealias SetPropertyFunction = @convention(c) (Int32, Int32, CFString, CFBoolean) -> Int32

    /// The defaults the kill switch reads; tests inject a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The resolved functions.
    private var mainConnection: MainConnectionFunction?
    /// Reads the size.
    private var getScale: GetScaleFunction?
    /// Sets the size.
    private var setScaleFunction: SetScaleFunction?
    /// Sets a connection property.
    private var setProperty: SetPropertyFunction?
    /// Whether this bridge hid the pointer (so shows stay balanced).
    private var isHidden = false
    /// Whether the window server was asked to honour hiding in the background.
    private var hidesInBackground = false

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite, or the app's defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the macOS version, the framework and each symbol.
    public func availability() -> BridgeAvailability {
        // Turned off on purpose.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Too old.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Say which.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Opened once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing.
        guard let framework else { return .frameworkMissing(path: Self.frameworkPath) }
        // Each symbol, resolved once.
        if mainConnection == nil {
            // The connection.
            mainConnection = framework.function(named: "SLSMainConnectionID", as: MainConnectionFunction.self)
            // Reading the size.
            getScale = framework.function(named: "SLSGetCursorScale", as: GetScaleFunction.self)
            // Setting it.
            setScaleFunction = framework.function(named: "SLSSetCursorScale", as: SetScaleFunction.self)
            // Connection properties.
            setProperty = framework.function(named: "SLSSetConnectionProperty", as: SetPropertyFunction.self)
        }
        // Report the first missing one.
        for (name, present) in [
            ("SLSMainConnectionID", mainConnection != nil), ("SLSGetCursorScale", getScale != nil),
            ("SLSSetCursorScale", setScaleFunction != nil), ("SLSSetConnectionProperty", setProperty != nil),
        ] where !present {
            // Gone.
            return .symbolMissing(name: name)
        }
        // Ready.
        return .available
    }

    /// The pointer's current size, or nil when unavailable.
    public func scale() -> Double? {
        // Checked and resolved.
        guard availability().isAvailable, let mainConnection, let getScale else { return nil }
        // Filled in by the call.
        var value: Float = 1
        // Read.
        guard getScale(mainConnection(), &value) == 0 else { return nil }
        // As a double.
        return Double(value)
    }

    /// Sets the pointer's size, clamped to what macOS allows.
    /// - Parameter scale: 1 is normal.
    @discardableResult
    public func setScale(_ scale: Double) -> Bool {
        // Checked and resolved.
        guard availability().isAvailable, let mainConnection, let setScaleFunction else { return false }
        // Within macOS's range.
        let clamped = Float(min(4, max(1, scale)))
        // Set.
        return setScaleFunction(mainConnection(), clamped) == 0
    }

    /// Hides or shows the pointer, keeping hides and shows balanced.
    /// - Parameter hidden: Hidden or shown.
    @discardableResult
    public func setHidden(_ hidden: Bool) -> Bool {
        // Already so.
        guard hidden != isHidden else { return true }
        // Showing never needs the private call.
        if !hidden {
            // Shown.
            let shown = CGDisplayShowCursor(CGMainDisplayID()) == .success
            // Remembered.
            if shown { isHidden = false }
            // Done.
            return shown
        }
        // Checked and resolved.
        guard availability().isAvailable, let mainConnection, let setProperty else { return false }
        // Asked once to honour hiding while another app is in front.
        if !hidesInBackground {
            // The connection.
            let connection = mainConnection()
            // Set.
            hidesInBackground =
                setProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
        }
        // Without it the hide would apply only while this app is in front.
        guard hidesInBackground else { return false }
        // Hidden.
        let hid = CGDisplayHideCursor(CGMainDisplayID()) == .success
        // Remembered.
        if hid { isHidden = true }
        // Done.
        return hid
    }
}

/// A pointer that only records what it was told, for tests.
public actor MemoryPointerControl: PointerControlling {
    /// The size.
    public private(set) var currentScale: Double
    /// Whether hidden.
    public private(set) var isHidden = false
    /// What availability reports.
    private let available: BridgeAvailability

    /// Creates the fake.
    /// - Parameters:
    ///   - scale: The starting size.
    ///   - availability: What availability reports.
    public init(scale: Double = 1, availability: BridgeAvailability = .available) {
        // The size.
        self.currentScale = scale
        // The answer.
        self.available = availability
    }

    /// The fixed answer.
    public func availability() -> BridgeAvailability {
        // As given.
        available
    }

    /// The size, when available.
    public func scale() -> Double? {
        // Only when available.
        available.isAvailable ? currentScale : nil
    }

    /// Records a size.
    /// - Parameter scale: The size.
    @discardableResult
    public func setScale(_ scale: Double) -> Bool {
        // Only when available.
        guard available.isAvailable else { return false }
        // Clamped like the real one.
        currentScale = min(4, max(1, scale))
        // Changed.
        return true
    }

    /// Records hidden or shown.
    /// - Parameter hidden: Hidden or shown.
    @discardableResult
    public func setHidden(_ hidden: Bool) -> Bool {
        // Showing always works; hiding only when available.
        guard !hidden || available.isAvailable else { return false }
        // Recorded.
        isHidden = hidden
        // Changed.
        return true
    }
}
