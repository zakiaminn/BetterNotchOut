// Foundation provides the Objective-C runtime and UserDefaults.
import Foundation

/// macOS's own charge limit, where this version has one.
public protocol SystemChargeLimiting: Sendable {
    /// Whether this Mac and macOS support it.
    func isSupported() async -> Bool
    /// The limit in percent, or nil when it's off or unknown.
    func limit() async -> Int?
    /// Sets the limit, or turns it off with nil.
    /// - Parameter percent: One of `SystemChargeLimitBridge.steps`, or nil.
    /// - Returns: Whether macOS took it.
    func setLimit(_ percent: Int?) async -> Bool
    /// Charges to 100 % once; macOS goes back to the limit by itself.
    /// - Returns: Whether macOS took it.
    func chargeFullyOnce() async -> Bool
}

/// macOS's own charge limit through the private PowerUI framework, the one Battery settings uses.
///
/// It's the better way where it exists: no helper, and macOS keeps the limit while asleep, off and
/// after an update. Older versions have the class but say "not supported".
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.PowerUI.disabled -bool YES`.
public actor SystemChargeLimitBridge: SystemChargeLimiting {
    /// The shared instance.
    public static let shared = SystemChargeLimitBridge()
    /// The bridge's kill switch (`SystemBridge.PowerUI.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "PowerUI")
    /// The limits macOS offers.
    public static let steps = [80, 85, 90, 95, 100]
    /// Where the framework's binary lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI"
    /// The class that talks to macOS's charging service.
    static let className = "PowerUISmartChargeClient"
    /// Every method used, checked before any is called.
    static let selectors = [
        "initWithClientName:", "isMCLSupported", "getMCLLimitWithError:", "setMCLLimit:error:", "disableMCL:",
        "temporarilyDisableMCL:", "isMCLCurrentlyEnabled:",
    ]

    /// Takes a name and returns a ready object.
    private typealias InitFunction = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
    /// Answers yes or no.
    private typealias FlagFunction = @convention(c) (AnyObject, Selector) -> Bool
    /// Does something that may fail.
    private typealias ActionFunction =
        @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
    /// Sets a percentage.
    private typealias SetFunction =
        @convention(c) (AnyObject, Selector, UInt8, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
    /// Reads a percentage.
    private typealias GetFunction =
        @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt8
    /// Reads a state.
    private typealias StateFunction =
        @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt64

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The object that answers.
    private var client: AnyObject?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the framework, the class and each method.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard framework != nil else { return .frameworkMissing(path: Self.frameworkPath) }
        // Its class.
        guard let type = NSClassFromString(Self.className) else { return .symbolMissing(name: Self.className) }
        // The first method it lacks.
        if let missing = Self.selectors.first(where: { !type.instancesRespond(to: NSSelectorFromString($0)) }) {
            // Named.
            return .symbolMissing(name: missing)
        }
        // Ready.
        return .available
    }

    /// Whether this Mac and macOS support a limit.
    public func isSupported() -> Bool {
        // The object and its method.
        guard let client = connected(), let ask = method("isMCLSupported", of: client, as: FlagFunction.self)
        else { return false }
        // Asked.
        return ask(client, NSSelectorFromString("isMCLSupported"))
    }

    /// The limit in percent, or nil when it's off or unknown.
    public func limit() -> Int? {
        // Only where it exists.
        guard isSupported(), let client = connected(),
            let state = method("isMCLCurrentlyEnabled:", of: client, as: StateFunction.self),
            let read = method("getMCLLimitWithError:", of: client, as: GetFunction.self)
        else { return nil }
        // Off.
        guard state(client, NSSelectorFromString("isMCLCurrentlyEnabled:"), nil) != 0 else { return nil }
        // The percentage.
        let percent = Int(read(client, NSSelectorFromString("getMCLLimitWithError:"), nil))
        // A real one.
        return (1...100).contains(percent) ? percent : nil
    }

    /// Sets the limit, or turns it off with nil.
    /// - Parameter percent: One of `steps`, or nil.
    /// - Returns: Whether macOS took it.
    public func setLimit(_ percent: Int?) -> Bool {
        // Only where it exists.
        guard isSupported(), let client = connected() else { return false }
        // Off.
        guard let percent else {
            // Its method.
            guard let stop = method("disableMCL:", of: client, as: ActionFunction.self) else { return false }
            // Asked.
            return stop(client, NSSelectorFromString("disableMCL:"), nil)
        }
        // Only what macOS offers itself.
        guard Self.steps.contains(percent), let set = method("setMCLLimit:error:", of: client, as: SetFunction.self)
        else { return false }
        // Asked.
        return set(client, NSSelectorFromString("setMCLLimit:error:"), UInt8(percent), nil)
    }

    /// Charges to 100 % once.
    /// - Returns: Whether macOS took it.
    public func chargeFullyOnce() -> Bool {
        // Only where it exists.
        guard isSupported(), let client = connected(),
            let pause = method("temporarilyDisableMCL:", of: client, as: ActionFunction.self)
        else { return false }
        // Asked.
        return pause(client, NSSelectorFromString("temporarilyDisableMCL:"), nil)
    }

    /// The object that answers, made on first use; nil when the bridge isn't available.
    private func connected() -> AnyObject? {
        // Checked every time, so the kill switch works at once.
        guard availability().isAvailable else { return nil }
        // Made before.
        if let client { return client }
        // Its class, and room for one.
        guard let type = NSClassFromString(Self.className) as? NSObject.Type,
            let empty = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
            let initialize = method("initWithClientName:", of: empty, as: InitFunction.self)
        else { return nil }
        // Named after the app.
        client = initialize(empty, NSSelectorFromString("initWithClientName:"), "BetterNotchOut")?.takeRetainedValue()
        // Ready.
        return client
    }

    /// A method as a C function, or nil when the object lacks it.
    /// - Parameters:
    ///   - name: The method's selector.
    ///   - object: The object.
    ///   - type: The function type.
    private func method<Function>(_ name: String, of object: AnyObject, as type: Function.Type) -> Function? {
        // Its code.
        guard let method = class_getInstanceMethod(object_getClass(object), NSSelectorFromString(name)) else {
            // Not there.
            return nil
        }
        // As a C function.
        return unsafeBitCast(method_getImplementation(method), to: type)
    }
}

/// macOS's charge limit held in memory, for tests.
public actor MemorySystemChargeLimit: SystemChargeLimiting {
    /// The limit.
    public private(set) var percent: Int?
    /// How often a full charge was asked for.
    public private(set) var fullCharges = 0
    /// Whether it's supported.
    private let supported: Bool

    /// Creates a limit.
    /// - Parameters:
    ///   - isSupported: Whether it's supported.
    ///   - percent: The limit.
    public init(isSupported: Bool = true, percent: Int? = nil) {
        // Kept.
        supported = isSupported
        // Kept.
        self.percent = percent
    }

    /// Whether it's supported.
    public func isSupported() -> Bool {
        // As given.
        supported
    }

    /// The limit.
    public func limit() -> Int? {
        // As set.
        percent
    }

    /// Sets the limit.
    /// - Parameter percent: The limit, or nil.
    public func setLimit(_ percent: Int?) -> Bool {
        // Only when supported, and only what macOS offers.
        guard supported, percent.map(SystemChargeLimitBridge.steps.contains) ?? true else { return false }
        // Kept.
        self.percent = percent
        // Done.
        return true
    }

    /// Counts a full charge.
    public func chargeFullyOnce() -> Bool {
        // Counted.
        fullCharges += 1
        // Done when supported.
        return supported
    }
}
