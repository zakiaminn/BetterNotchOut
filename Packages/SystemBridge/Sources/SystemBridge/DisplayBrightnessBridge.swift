// CoreGraphics provides CGDirectDisplayID.
import CoreGraphics
// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation
// os provides the lock around the list of listeners.
import os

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
    /// Listens for macOS's own message that a display's brightness changed, whoever changed it.
    ///
    /// The message can stay away although this worked, so look at the brightness now and then too.
    /// - Parameters:
    ///   - displays: The displays.
    ///   - handler: Runs on any thread, once or more for each change. It isn't told the new brightness.
    /// - Returns: Cancel it to stop listening. Nil when macOS doesn't offer the message.
    func observe(
        _ displays: [CGDirectDisplayID], handler: @escaping @Sendable () -> Void
    ) async -> DisplayBrightnessObservation?
}

/// Somebody listening for brightness changes; cancel it to stop.
@MainActor
public final class DisplayBrightnessObservation {
    /// Stops listening.
    private var cancelAction: (@MainActor () -> Void)?

    /// Creates it.
    /// - Parameter cancel: Stops listening.
    public init(cancel: @escaping @MainActor () -> Void) {
        // Kept until then.
        cancelAction = cancel
    }

    /// Stops listening; safe to call more than once.
    public func cancel() {
        // Once.
        cancelAction?()
        // Forgotten.
        cancelAction = nil
    }
}

/// Who listens for brightness changes. macOS calls a plain C function for all of them and only hands back the
/// number it was given, so the number finds the listener here. One that came too late finds nobody.
enum BrightnessListeners {
    /// The function macOS calls, in the form of `CFNotificationCallback`. Only the number is looked at.
    typealias Callback =
        @convention(c) (
            CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?
        ) -> Void

    /// The listeners and the last number given away.
    private static let state = OSAllocatedUnfairLock(
        initialState: (last: UInt(0), handlers: [UInt: @Sendable () -> Void]()))

    /// Finds the listener, on whichever thread macOS calls.
    static let callback: Callback = { _, number, _, _, _ in
        // As the number it was.
        let number = UInt(bitPattern: number)
        // Whose it is, without holding the lock while it runs.
        let handler = state.withLock { $0.handlers[number] }
        // Told.
        handler?()
    }

    /// Adds a listener.
    /// - Parameter handler: What to run.
    /// - Returns: Its number, never 0 and never used again.
    static func add(_ handler: @escaping @Sendable () -> Void) -> UInt {
        // One at a time.
        state.withLock { state in
            // The next number.
            state.last += 1
            // Kept.
            state.handlers[state.last] = handler
            // Given away.
            return state.last
        }
    }

    /// Removes a listener.
    /// - Parameter number: Its number.
    static func remove(_ number: UInt) {
        // Forgotten.
        state.withLock { $0.handlers[number] = nil }
    }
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
    /// `DisplayServicesRegisterForBrightnessChangeNotifications(display, observer, callback)`: 0 on success, but also
    /// for a display that doesn't exist. Not documented by Apple; SketchyBar, Lunar and others declare it like this.
    private typealias RegisterFunction =
        @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, BrightnessListeners.Callback) -> Int32
    /// `DisplayServicesUnregisterForBrightnessChangeNotifications(display, observer)`: 0 on success.
    private typealias UnregisterFunction = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32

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
    /// Starts macOS's messages (optional: without them the brightness is looked at instead).
    private var registerFunction: RegisterFunction?
    /// Ends them.
    private var unregisterFunction: UnregisterFunction?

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
            // The messages.
            registerFunction = framework.function(
                named: "DisplayServicesRegisterForBrightnessChangeNotifications", as: RegisterFunction.self)
            // Their end.
            unregisterFunction = framework.function(
                named: "DisplayServicesUnregisterForBrightnessChangeNotifications", as: UnregisterFunction.self)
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

    /// Listens for macOS's own message that a display's brightness changed.
    /// - Parameters:
    ///   - displays: The displays.
    ///   - handler: Runs on any thread, once or more for each change.
    /// - Returns: Cancel it to stop listening. Nil when macOS doesn't offer the message.
    public func observe(
        _ displays: [CGDirectDisplayID], handler: @escaping @Sendable () -> Void
    ) async -> DisplayBrightnessObservation? {
        // Never one without the other: what's started has to end again.
        guard !displays.isEmpty, availability().isAvailable, let registerFunction, let unregisterFunction else {
            return nil
        }
        // On the main thread, which always lives and waits for messages. Threads of an actor come and go.
        return await MainActor.run {
            // A number to be known by.
            let number = BrightnessListeners.add(handler)
            // As macOS keeps it: it never looks behind it.
            let observer = UnsafeRawPointer(bitPattern: number)
            // Each display, as long as macOS agrees.
            let accepted = displays.prefix { registerFunction($0, observer, BrightnessListeners.callback) == 0 }
            // Takes all of it back.
            let observation = DisplayBrightnessObservation {
                // Each display.
                for display in accepted { _ = unregisterFunction(display, observer) }
                // Nobody any more.
                BrightnessListeners.remove(number)
            }
            // Listening to all of them.
            if accepted.count == displays.count { return observation }
            // Or to none.
            observation.cancel()
            // Not offered.
            return nil
        }
    }
}

/// Display brightness held in memory, for tests.
public actor MemoryDisplayBrightness: DisplayBrightnessControlling {
    /// How the message that the brightness changed behaves.
    public enum Messages: Sendable {
        /// macOS doesn't offer it.
        case missing
        /// Listening works, but nothing ever comes.
        case silent
        /// Each change is told.
        case working
    }

    /// Brightness by display; a display missing here can't be changed.
    public private(set) var levels: [CGDirectDisplayID: Float]
    /// How often a brightness was asked for.
    public private(set) var readings = 0
    /// Who is listening, and for which displays.
    public private(set) var listeners: [UUID: (displays: [CGDirectDisplayID], handler: @Sendable () -> Void)] = [:]
    /// How often somebody started to listen.
    public private(set) var registrations = 0
    /// How the message behaves.
    private var messages: Messages
    /// What the bridge reports.
    private let state: BridgeAvailability

    /// Creates displays with brightness levels.
    /// - Parameters:
    ///   - levels: Brightness by display.
    ///   - availability: What the bridge reports.
    ///   - messages: How the message that the brightness changed behaves.
    public init(
        levels: [CGDirectDisplayID: Float], availability: BridgeAvailability = .available,
        messages: Messages = .working
    ) {
        // The levels.
        self.levels = levels
        // The availability.
        self.state = availability
        // The message.
        self.messages = messages
    }

    /// Changes how the message behaves from now on.
    /// - Parameter messages: How.
    public func setMessages(_ messages: Messages) {
        // Kept.
        self.messages = messages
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
        // Counted.
        readings += 1
        // Only when available.
        return state.isAvailable ? levels[display] : nil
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
        // Whoever listens hears of it, whoever changed it.
        if case .working = messages {
            // Each one that wants this display.
            for listener in listeners.values where listener.displays.contains(display) { listener.handler() }
        }
        // Done.
        return true
    }

    /// Listens for changes.
    /// - Parameters:
    ///   - displays: The displays.
    ///   - handler: Runs for each change.
    /// - Returns: Cancel it to stop listening. Nil when the message is missing.
    public func observe(
        _ displays: [CGDirectDisplayID], handler: @escaping @Sendable () -> Void
    ) async -> DisplayBrightnessObservation? {
        // Not offered.
        if case .missing = messages { return nil }
        // Known by this.
        let id = UUID()
        // Kept.
        listeners[id] = (displays, handler)
        // Counted.
        registrations += 1
        // Until it's cancelled.
        return await DisplayBrightnessObservation { Task { await self.forget(id) } }
    }

    /// Removes a listener.
    /// - Parameter id: Which one.
    private func forget(_ id: UUID) {
        // Gone.
        listeners[id] = nil
    }
}
