// CoreGraphics lists windows with the places they're drawn at.
import CoreGraphics
// Foundation provides arrays the window server takes and user defaults.
import Foundation

/// Puts windows above the lock screen and takes them down again.
public protocol LockSpacing: Sendable {
    /// Whether windows can be raised on this Mac, and if not, why.
    func availability() async -> BridgeAvailability
    /// Shows windows above the lock screen.
    /// - Parameter windows: The windows' numbers.
    /// - Returns: False when this macOS can't.
    @discardableResult func raise(_ windows: [Int]) async -> Bool
    /// Puts raised windows back on the desktop; windows that weren't raised are left alone.
    /// - Parameter windows: The windows' numbers.
    func lower(_ windows: [Int]) async
    /// Where a window is drawn right now. That isn't always the frame its app gave it: macOS shrinks the
    /// desktop for a moment when the Mac locks, and a window taken out of it meanwhile stays small.
    /// - Parameter window: The window's number.
    /// - Returns: The place, from the top left of the main display; nil when nobody can say.
    func drawnFrame(of window: Int) async -> CGRect?
}

/// Shows windows above the lock screen with a window-server Space of our own (SkyLight).
///
/// The lock screen covers every ordinary window, whatever its level. A Space with a higher level than
/// the lock screen's isn't covered, so the windows that belong there move into one while the screen
/// is locked. The Space exists only while a window needs it.
///
/// Nothing here draws or decides what may be shown: whoever raises a window has to make sure it holds
/// nothing private and takes no clicks it shouldn't.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.LockSpace.disabled -bool YES`.
public actor LockSpaceBridge: LockSpacing {
    /// The shared instance; all raised windows share its Space.
    public static let shared = LockSpaceBridge()
    /// The bridge's kill switch (`SystemBridge.LockSpace.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "LockSpace")
    /// Above the lock screen (300) and below the system's own alerts there.
    static let level: Int32 = 400
    /// Which Spaces a window leaves when it moves: the current, the others and the user's (all bits).
    private static let allSpaces: Int32 = 7

    /// `SLSMainConnectionID()`.
    private typealias ConnectionFunction = @convention(c) () -> Int32
    /// `SLSSpaceCreate(connection, 1, options)`: the new Space's ID.
    private typealias CreateFunction = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    /// `SLSSpaceSetAbsoluteLevel(connection, space, level)`.
    private typealias LevelFunction = @convention(c) (Int32, UInt64, Int32) -> Int32
    /// `SLSShowSpaces(connection, spaces)`; `SLSHideSpaces` has the same shape.
    private typealias ShowFunction = @convention(c) (Int32, CFArray) -> Int32
    /// `SLSSpaceAddWindowsAndRemoveFromSpaces(connection, space, windows, which)`.
    private typealias AddFunction = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    /// `SLSRemoveWindowsFromSpaces(connection, windows, spaces)`.
    private typealias RemoveFunction = @convention(c) (Int32, CFArray, CFArray) -> Int32
    /// `SLSSpaceDestroy(connection, space)`.
    private typealias DestroyFunction = @convention(c) (Int32, UInt64) -> Int32

    /// Every call the bridge needs, looked up together: with one missing, none is used.
    private struct Calls {
        /// This process's connection.
        let connection: Int32
        /// Makes a Space.
        let create: CreateFunction
        /// Sets its level.
        let setLevel: LevelFunction
        /// Shows it.
        let show: ShowFunction
        /// Hides it.
        let hide: ShowFunction
        /// Moves windows in.
        let add: AddFunction
        /// Takes windows out.
        let remove: RemoveFunction
        /// Removes the Space.
        let destroy: DestroyFunction
    }

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The calls, once found.
    private var calls: Calls?
    /// The Space, while a window is in it.
    private var space: UInt64?
    /// The windows in it.
    private var raised: Set<Int> = []

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the framework and every call.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Everything was found before.
        if calls != nil { return .available }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: SkyLightBridge.frameworkPath) }
        // Missing framework.
        guard let framework else { return .frameworkMissing(path: SkyLightBridge.frameworkPath) }
        // The connection.
        guard let connection = framework.function(named: "SLSMainConnectionID", as: ConnectionFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSMainConnectionID")
        }
        // Making a Space.
        guard let create = framework.function(named: "SLSSpaceCreate", as: CreateFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSSpaceCreate")
        }
        // Its level.
        guard let setLevel = framework.function(named: "SLSSpaceSetAbsoluteLevel", as: LevelFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSSpaceSetAbsoluteLevel")
        }
        // Showing.
        guard let show = framework.function(named: "SLSShowSpaces", as: ShowFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSShowSpaces")
        }
        // Hiding.
        guard let hide = framework.function(named: "SLSHideSpaces", as: ShowFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSHideSpaces")
        }
        // Moving windows in.
        guard let add = framework.function(named: "SLSSpaceAddWindowsAndRemoveFromSpaces", as: AddFunction.self)
        else {
            // Named.
            return .symbolMissing(name: "SLSSpaceAddWindowsAndRemoveFromSpaces")
        }
        // Taking them out.
        guard let remove = framework.function(named: "SLSRemoveWindowsFromSpaces", as: RemoveFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSRemoveWindowsFromSpaces")
        }
        // Removing the Space.
        guard let destroy = framework.function(named: "SLSSpaceDestroy", as: DestroyFunction.self) else {
            // Named.
            return .symbolMissing(name: "SLSSpaceDestroy")
        }
        // Kept for next time.
        calls = Calls(
            connection: connection(), create: create, setLevel: setLevel, show: show, hide: hide, add: add,
            remove: remove, destroy: destroy)
        // Ready.
        return .available
    }

    /// Shows windows above the lock screen. The window server's answers don't say whether it worked, so
    /// only the checks before count.
    /// - Parameter windows: The windows' numbers.
    @discardableResult
    public func raise(_ windows: [Int]) -> Bool {
        // Only real windows (AppKit uses 0 and less for windows that aren't on screen).
        let numbers = windows.filter { $0 > 0 }
        // Nothing to raise, or this macOS can't.
        guard !numbers.isEmpty, availability().isAvailable, let calls, let space = openSpace(calls) else {
            // Not raised.
            return false
        }
        // Moved in, and out of the desktop's Spaces.
        _ = calls.add(calls.connection, space, Self.list(numbers), Self.allSpaces)
        // Remembered.
        raised.formUnion(numbers)
        // Raised.
        return true
    }

    /// Puts raised windows back; the Space goes with the last one. This works with the kill switch on,
    /// so switching the bridge off while something is raised leaves nothing behind.
    /// - Parameter windows: The windows' numbers.
    public func lower(_ windows: [Int]) {
        // Only the ones that are up.
        let numbers = raised.intersection(windows)
        // None.
        guard !numbers.isEmpty, let calls, let space else { return }
        // Taken out; the window server puts them back on the desktop.
        _ = calls.remove(calls.connection, Self.list(Array(numbers)), Self.list([space]))
        // Forgotten.
        raised.subtract(numbers)
        // Others still need the Space.
        guard raised.isEmpty else { return }
        // Hidden first.
        _ = calls.hide(calls.connection, Self.list([space]))
        // Then removed.
        _ = calls.destroy(calls.connection, space)
        // No Space.
        self.space = nil
    }

    /// Where the window server draws a window. This is public API and needs no permission for our own windows.
    /// - Parameter window: The window's number.
    public func drawnFrame(of window: Int) -> CGRect? {
        // Only real windows.
        guard let id = CGWindowID(exactly: window), id > 0 else { return nil }
        // What the window server knows about this one.
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        // Its bounds, as a dictionary.
        guard let bounds = list?.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        // As a rectangle.
        return CGRect(dictionaryRepresentation: bounds)
    }

    /// The Space, made on first use.
    /// - Parameter calls: The window server's calls.
    private func openSpace(_ calls: Calls) -> UInt64? {
        // Already there.
        if let space { return space }
        // A new one (1 is the only kind other processes may make).
        let created = calls.create(calls.connection, 1, nil)
        // Refused.
        guard created != 0 else { return nil }
        // Above the lock screen.
        _ = calls.setLevel(calls.connection, created, Self.level)
        // On screen.
        _ = calls.show(calls.connection, Self.list([created]))
        // Kept.
        space = created
        // Ready.
        return created
    }

    /// Numbers the way the window server takes them.
    /// - Parameter numbers: Window numbers or Space IDs.
    private static func list(_ numbers: [some BinaryInteger]) -> CFArray {
        // Boxed.
        numbers.map { NSNumber(value: UInt64($0)) } as CFArray
    }
}

/// A lock Space that only remembers, for tests.
public actor MemoryLockSpace: LockSpacing {
    /// The windows that are up.
    public private(set) var raised: Set<Int> = []
    /// How often windows were raised.
    public private(set) var raises = 0
    /// The fixed answer.
    private let answer: BridgeAvailability

    /// Creates the double.
    /// - Parameter availability: What it says about itself.
    public init(availability: BridgeAvailability = .available) {
        // Kept.
        answer = availability
    }

    /// The fixed answer.
    public func availability() -> BridgeAvailability {
        // As given.
        answer
    }

    /// Remembers windows.
    /// - Parameter windows: The windows' numbers.
    @discardableResult
    public func raise(_ windows: [Int]) -> Bool {
        // Refused like the real one.
        guard answer.isAvailable else { return false }
        // Counted.
        raises += 1
        // Up.
        raised.formUnion(windows)
        // Raised.
        return true
    }

    /// Forgets windows.
    /// - Parameter windows: The windows' numbers.
    public func lower(_ windows: [Int]) {
        // Down.
        raised.subtract(windows)
    }

    /// Nothing is drawn here, so it can't say.
    /// - Parameter window: The window's number.
    public func drawnFrame(of window: Int) -> CGRect? {
        // Nobody knows.
        nil
    }
}
