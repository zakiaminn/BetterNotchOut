// Foundation provides NSObject, NSClassFromString and Selector.
import Foundation

/// Reads and sets keyboard backlight levels, from 0 to 1.
///
/// Features use this protocol so their tests run against `MemoryKeyboardBacklight` and never
/// change the real keyboard.
public protocol KeyboardBacklightControlling: Sendable {
    /// Whether the bridge can be used, and if not, why.
    func availability() async -> BridgeAvailability
    /// The backlit keyboards' IDs (the built-in one on a MacBook).
    func keyboardIDs() async -> [UInt64]
    /// A keyboard's backlight level, or nil when it can't be read.
    /// - Parameter keyboard: The keyboard's ID.
    func brightness(of keyboard: UInt64) async -> Float?
    /// Sets a keyboard's backlight level.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - keyboard: The keyboard's ID.
    /// - Returns: Whether it was set.
    @discardableResult func setBrightness(_ value: Float, of keyboard: UInt64) async -> Bool
}

/// The keyboard backlight through the private CoreBrightness framework's
/// `KeyboardBrightnessClient`, the class Control Center's keyboard brightness slider uses.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.CoreBrightness.disabled -bool YES`.
public actor KeyboardBacklightBridge: KeyboardBacklightControlling {
    /// The shared instance.
    public static let shared = KeyboardBacklightBridge()
    /// The bridge's kill switch (`SystemBridge.CoreBrightness.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "CoreBrightness")
    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
    /// Where the framework's binary lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
    /// The private class.
    static let className = "KeyboardBrightnessClient"
    /// `-copyKeyboardBacklightIDs`: an array of numbers, returned retained.
    static let idsSelector = NSSelectorFromString("copyKeyboardBacklightIDs")
    /// `-brightnessForKeyboard:`: a float.
    static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    /// `-setBrightness:forKeyboard:`: a BOOL.
    static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    /// The getter's C shape: receiver, selector, keyboard ID → level.
    private typealias GetFunction = @convention(c) (AnyObject, Selector, UInt64) -> Float
    /// The setter's C shape: receiver, selector, level, keyboard ID → success.
    private typealias SetFunction = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework, which registers the class.
    private var framework: PrivateFramework?
    /// The client object, made once.
    private var client: NSObject?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the macOS version, the framework, the class and each method.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Older systems weren't checked.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Say which version is needed.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Open the framework once (that registers its classes).
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard framework != nil else { return .frameworkMissing(path: Self.frameworkPath) }
        // Make the client once.
        if client == nil, let type = NSClassFromString(Self.className) as? NSObject.Type {
            // A plain alloc-init.
            client = type.init()
        }
        // Missing class.
        guard let client else { return .symbolMissing(name: Self.className) }
        // Each method.
        for selector in [Self.idsSelector, Self.getSelector, Self.setSelector] where !client.responds(to: selector) {
            // Name the missing one.
            return .symbolMissing(name: NSStringFromSelector(selector))
        }
        // Ready.
        return .available
    }

    /// The backlit keyboards' IDs.
    public func keyboardIDs() -> [UInt64] {
        // Unavailable bridges list none.
        guard availability().isAvailable, let client else { return [] }
        // The method returns a retained array ("copy" in its name).
        guard let result = client.perform(Self.idsSelector)?.takeRetainedValue() as? [NSNumber] else { return [] }
        // As plain numbers.
        return result.map(\.uint64Value)
    }

    /// A keyboard's backlight level.
    /// - Parameter keyboard: The keyboard's ID.
    public func brightness(of keyboard: UInt64) -> Float? {
        // Unavailable bridges answer nil.
        guard availability().isAvailable, let client else { return nil }
        // The method's implementation, called with its real C signature.
        let function = unsafeBitCast(client.method(for: Self.getSelector), to: GetFunction.self)
        // Read the level within range.
        return min(max(function(client, Self.getSelector, keyboard), 0), 1)
    }

    /// Sets a keyboard's backlight level.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - keyboard: The keyboard's ID.
    /// - Returns: Whether it was set.
    @discardableResult
    public func setBrightness(_ value: Float, of keyboard: UInt64) -> Bool {
        // Unavailable bridges change nothing.
        guard availability().isAvailable, let client else { return false }
        // The method's implementation, called with its real C signature.
        let function = unsafeBitCast(client.method(for: Self.setSelector), to: SetFunction.self)
        // Set it within range.
        return function(client, Self.setSelector, min(max(value, 0), 1), keyboard)
    }
}

/// Keyboard backlights held in memory, for tests.
public actor MemoryKeyboardBacklight: KeyboardBacklightControlling {
    /// Levels by keyboard ID.
    public private(set) var levels: [UInt64: Float]
    /// What the bridge reports.
    private let state: BridgeAvailability

    /// Creates keyboards with levels.
    /// - Parameters:
    ///   - levels: Levels by keyboard ID.
    ///   - availability: What the bridge reports.
    public init(levels: [UInt64: Float], availability: BridgeAvailability = .available) {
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

    /// The keyboards, in ID order.
    public func keyboardIDs() -> [UInt64] {
        // None when unavailable.
        state.isAvailable ? levels.keys.sorted() : []
    }

    /// A keyboard's level.
    /// - Parameter keyboard: The keyboard's ID.
    public func brightness(of keyboard: UInt64) -> Float? {
        // Only when available.
        state.isAvailable ? levels[keyboard] : nil
    }

    /// Sets a known keyboard's level.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - keyboard: The keyboard's ID.
    /// - Returns: Whether it was set.
    @discardableResult
    public func setBrightness(_ value: Float, of keyboard: UInt64) -> Bool {
        // Only known keyboards.
        guard state.isAvailable, levels[keyboard] != nil else { return false }
        // Store it within range.
        levels[keyboard] = min(max(value, 0), 1)
        // Done.
        return true
    }
}
