// Foundation runs the system's tool.
import Foundation

/// Locks the screen and puts the display to sleep.
public protocol ScreenLocking: Sendable {
    /// Locks the screen at once.
    /// - Returns: Whether macOS took it.
    func lock() async -> Bool
    /// Turns the display off; macOS locks by its own setting.
    /// - Returns: Whether macOS took it.
    func sleepDisplay() async -> Bool
}

/// Locks through the private login framework, the way the Apple menu's Lock Screen does, and
/// sleeps the display with `pmset`, macOS's own tool, which needs no password for that.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.ScreenLock.disabled -bool YES`.
public actor ScreenLockBridge: ScreenLocking {
    /// The shared instance.
    public static let shared = ScreenLockBridge()
    /// The bridge's kill switch (`SystemBridge.ScreenLock.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "ScreenLock")
    /// Where the framework's binary lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
    /// The call that locks.
    static let symbol = "SACLockScreenImmediate"
    /// `SACLockScreenImmediate()`: 0 on success.
    private typealias LockFunction = @convention(c) () -> Int32

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the framework and the call.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard let framework else { return .frameworkMissing(path: Self.frameworkPath) }
        // The call.
        guard framework.function(named: Self.symbol, as: LockFunction.self) != nil else {
            // Named.
            return .symbolMissing(name: Self.symbol)
        }
        // Ready.
        return .available
    }

    /// Locks the screen at once.
    public func lock() -> Bool {
        // Only when the call is there.
        guard availability().isAvailable,
            let lock = framework?.function(named: Self.symbol, as: LockFunction.self)
        else { return false }
        // Locked.
        return lock() == 0
    }

    /// Turns the display off.
    public func sleepDisplay() async -> Bool {
        // Off means off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return false }
        // macOS's tool.
        return await SystemTool.run("/usr/bin/pmset", ["displaysleepnow"])?.status == 0
    }
}

/// A lock that only counts, for tests.
public actor MemoryScreenLock: ScreenLocking {
    /// How often it was locked.
    public private(set) var locks = 0
    /// How often the display was put to sleep.
    public private(set) var sleeps = 0
    /// Whether locking works.
    private let works: Bool

    /// Creates a lock.
    /// - Parameter works: Whether locking works.
    public init(works: Bool = true) {
        // Kept.
        self.works = works
    }

    /// Counts a lock.
    public func lock() -> Bool {
        // Counted.
        locks += 1
        // The answer.
        return works
    }

    /// Counts a sleep.
    public func sleepDisplay() -> Bool {
        // Counted.
        sleeps += 1
        // The answer.
        return works
    }
}
