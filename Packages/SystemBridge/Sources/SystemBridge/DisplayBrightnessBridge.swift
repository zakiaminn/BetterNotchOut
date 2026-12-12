// CoreGraphics provides CGDirectDisplayID.
import CoreGraphics
// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation

/// Reads and sets a display's brightness, from 0 to 1.
///
/// Features use this protocol so their tests run against `MemoryDisplayBrightness` and never
/// change the real screen.
public protocol DisplayBrightnessControlling: Sendable {
    /// Whether the bridge can be used, and if not, why.
    func availability() async -> BridgeAvailability
    /// Whether a display's brightness can be changed (built-in and some Apple displays).
    /// - Parameter display: The display.
    func canChange(_ display: CGDirectDisplayID) async -> Bool
    /// A display's brightness, or nil when it can't be read.
    /// - Parameter display: The display.
    func brightness(of display: CGDirectDisplayID) async -> Float?
    /// Sets a display's brightness.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - display: The display.
    /// - Returns: Whether it was set.
    @discardableResult func setBrightness(_ value: Float, of display: CGDirectDisplayID) async -> Bool
}

/// Display brightness through the private DisplayServices framework, which is what the
/// brightness keys and Control Center use for built-in and Apple displays.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.DisplayServices.disabled -bool YES`.
public actor DisplayBrightnessBridge: DisplayBrightnessControlling {
    /// The shared instance.
    public static let shared = DisplayBrightnessBridge()
    /// The bridge's kill switch (`SystemBridge.DisplayServices.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "DisplayServices")
    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
    /// Where the framework's binary lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"

    /// `DisplayServicesGetBrightness(display, &brightness)`: 0 on success.
    private typealias GetFunction = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    /// `DisplayServicesSetBrightness(display, brightness)`: 0 on success.
    private typealias SetFunction = @convention(c) (CGDirectDisplayID, Float) -> Int32
    /// `DisplayServicesCanChangeBrightness(display)`: true when the display supports it.
    private typealias CanChangeFunction = @convention(c) (CGDirectDisplayID) -> Bool
    /// `DisplayServicesBrightnessChanged(display, brightness)`: tells the system UI (Control Center).
    private typealias ChangedFunction = @convention(c) (CGDirectDisplayID, Double) -> Void

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The getter.
    private var getFunction: GetFunction?
    /// The setter.
    private var setFunction: SetFunction?
    /// The capability check.
    private var canChangeFunction: CanChangeFunction?
    /// The change notice (optional: older systems may lack it).
    private var changedFunction: ChangedFunction?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the macOS version, the framework and each symbol.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Older systems weren't checked.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Say which version is needed.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard let framework else { return .frameworkMissing(path: Self.frameworkPath) }
        // Look the symbols up once.
        if getFunction == nil {
            // The getter.
            getFunction = framework.function(named: "DisplayServicesGetBrightness", as: GetFunction.self)
            // The setter.
            setFunction = framework.function(named: "DisplayServicesSetBrightness", as: SetFunction.self)
            // The capability check.
            canChangeFunction = framework.function(
                named: "DisplayServicesCanChangeBrightness", as: CanChangeFunction.self)
            // The change notice.
            changedFunction = framework.function(named: "DisplayServicesBrightnessChanged", as: ChangedFunction.self)
        }
        // Each required symbol.
        guard getFunction != nil else { return .symbolMissing(name: "DisplayServicesGetBrightness") }
        // The setter.
        guard setFunction != nil else { return .symbolMissing(name: "DisplayServicesSetBrightness") }
        // The check.
        guard canChangeFunction != nil else { return .symbolMissing(name: "DisplayServicesCanChangeBrightness") }
        // Ready.
        return .available
    }

    /// Whether a display's brightness can be changed.
    /// - Parameter display: The display.
    public func canChange(_ display: CGDirectDisplayID) -> Bool {
        // Unavailable bridges answer no.
        guard availability().isAvailable, let canChangeFunction else { return false }
        // Ask DisplayServices.
        return canChangeFunction(display)
    }

    /// A display's brightness, or nil when it can't be read.
    /// - Parameter display: The display.
    public func brightness(of display: CGDirectDisplayID) -> Float? {
        // Unavailable bridges answer nil.
        guard availability().isAvailable, let getFunction else { return nil }
        // Room for the answer.
        var value: Float = 0
        // Read it; nonzero is an error.
        guard getFunction(display, &value) == 0 else { return nil }
        // Within range.
        return min(max(value, 0), 1)
    }

    /// Sets a display's brightness and tells the system UI.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - display: The display.
    /// - Returns: Whether it was set.
    @discardableResult
    public func setBrightness(_ value: Float, of display: CGDirectDisplayID) -> Bool {
        // Unavailable bridges change nothing.
        guard availability().isAvailable, let setFunction else { return false }
        // Within range.
        let clamped = min(max(value, 0), 1)
        // Set it; nonzero is an error.
        guard setFunction(display, clamped) == 0 else { return false }
        // Keep Control Center's slider in step.
        changedFunction?(display, Double(clamped))
        // Done.
        return true
    }
}

/// Display brightness held in memory, for tests.
public actor MemoryDisplayBrightness: DisplayBrightnessControlling {
    /// Brightness by display; a display missing here can't be changed.
    public private(set) var levels: [CGDirectDisplayID: Float]
    /// What the bridge reports.
    private let state: BridgeAvailability

    /// Creates displays with brightness levels.
    /// - Parameters:
    ///   - levels: Brightness by display.
    ///   - availability: What the bridge reports.
    public init(levels: [CGDirectDisplayID: Float], availability: BridgeAvailability = .available) {
        // The levels.
        self.levels = levels
        // The availability.
        self.state = availability
    }

    /// What the bridge reports.
    public func availability() -> BridgeAvailability {
        // As configured.
        state
    }

    /// Whether a display is known and the bridge works.
    /// - Parameter display: The display.
    public func canChange(_ display: CGDirectDisplayID) -> Bool {
        // Both.
        state.isAvailable && levels[display] != nil
    }

    /// A display's level.
    /// - Parameter display: The display.
    public func brightness(of display: CGDirectDisplayID) -> Float? {
        // Only when available.
        state.isAvailable ? levels[display] : nil
    }

    /// Sets a known display's level.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - display: The display.
    /// - Returns: Whether it was set.
    @discardableResult
    public func setBrightness(_ value: Float, of display: CGDirectDisplayID) -> Bool {
        // Only known displays.
        guard canChange(display) else { return false }
        // Store it within range.
        levels[display] = min(max(value, 0), 1)
        // Done.
        return true
    }
}
