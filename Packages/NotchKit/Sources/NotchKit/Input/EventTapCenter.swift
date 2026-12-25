// ApplicationServices provides AXIsProcessTrusted.
import ApplicationServices
// CoreGraphics provides event taps.
import CoreGraphics
// Foundation provides Thread and UUID.
import Foundation
// Observation provides the @Observable macro.
import Observation
// os provides the unfair lock shared with the tap's thread.
import os

/// One input event, copied out of the `CGEvent` on the tap's thread so it can travel anywhere.
public struct TapEvent: Sendable, Equatable {
    /// The event's kind (key down, mouse moved…).
    public let type: CGEventType
    /// The key's virtual key code, for keyboard events.
    public let keyCode: Int64
    /// Whether a key event is an auto-repeat.
    public let isRepeat: Bool
    /// Modifier flags.
    public let flags: CGEventFlags
    /// Pointer movement since the last event, in points, for mouse events.
    public let deltaX: Double
    /// Vertical pointer movement since the last event, in points.
    public let deltaY: Double
    /// The process the event is headed to (0 when unknown).
    public let targetProcessID: pid_t
    /// A system-defined event's subtype (8 for the volume, brightness and media keys); 0 otherwise.
    public let subtype: Int
    /// A special key's first data word (which key, and whether it went down); 0 otherwise.
    public let data1: Int
    /// Where the pointer was, in global points with the origin at the top left of the main display.
    public let location: CGPoint
    /// A scroll's vertical movement in lines (fractional for wheels), signed as the system reports it.
    public let scrollLines: Double
    /// A scroll's horizontal movement in lines.
    public let scrollLinesX: Double
    /// A scroll's vertical movement in points.
    public let scrollPoints: Double
    /// A scroll's horizontal movement in points.
    public let scrollPointsX: Double
    /// Whether a scroll is continuous (trackpads, Magic Mouse, smoothed scrolls) rather than wheel clicks.
    public let isContinuous: Bool
    /// The tag a process put on an event it posted (0 for real input), so a feature can skip its own.
    public let userData: Int64

    /// Creates an event by hand (tests; the tap builds them from `CGEvent`s).
    /// - Parameters:
    ///   - type: The kind.
    ///   - keyCode: The virtual key code.
    ///   - isRepeat: Whether it's an auto-repeat.
    ///   - flags: Modifier flags.
    ///   - deltaX: Horizontal movement.
    ///   - deltaY: Vertical movement.
    ///   - targetProcessID: The receiving process.
    ///   - subtype: A system-defined event's subtype.
    ///   - data1: A system-defined event's first data word.
    ///   - location: The pointer's place in global top-left points.
    ///   - scrollLines: Vertical scroll in lines.
    ///   - scrollLinesX: Horizontal scroll in lines.
    ///   - scrollPoints: Vertical scroll in points.
    ///   - scrollPointsX: Horizontal scroll in points.
    ///   - isContinuous: Whether the scroll is continuous.
    ///   - userData: The posting process's tag.
    public init(
        type: CGEventType, keyCode: Int64 = 0, isRepeat: Bool = false, flags: CGEventFlags = [],
        deltaX: Double = 0, deltaY: Double = 0, targetProcessID: pid_t = 0, subtype: Int = 0, data1: Int = 0,
        location: CGPoint = .zero, scrollLines: Double = 0, scrollLinesX: Double = 0, scrollPoints: Double = 0,
        scrollPointsX: Double = 0, isContinuous: Bool = false, userData: Int64 = 0
    ) {
        // Store each field.
        self.type = type
        // The key.
        self.keyCode = keyCode
        // Repeat or not.
        self.isRepeat = isRepeat
        // Modifiers.
        self.flags = flags
        // Movement.
        self.deltaX = deltaX
        // Movement.
        self.deltaY = deltaY
        // Receiver.
        self.targetProcessID = targetProcessID
        // System-defined subtype.
        self.subtype = subtype
        // System-defined data.
        self.data1 = data1
        // Pointer.
        self.location = location
        // Vertical lines.
        self.scrollLines = scrollLines
        // Horizontal lines.
        self.scrollLinesX = scrollLinesX
        // Vertical points.
        self.scrollPoints = scrollPoints
        // Horizontal points.
        self.scrollPointsX = scrollPointsX
        // Continuous or not.
        self.isContinuous = isContinuous
        // The poster's tag.
        self.userData = userData
    }

    /// Copies what features need out of a `CGEvent`. Runs on the tap's thread, so nothing in here may
    /// need the main one (no `NSEvent`, no input sources).
    /// - Parameters:
    ///   - event: The event.
    ///   - type: Its kind, as the tap reported it.
    init(_ event: CGEvent, type: CGEventType) {
        // Keyboard events carry a key code and a repeat flag.
        let isKey = type == .keyDown || type == .keyUp || type == .flagsChanged
        // System-defined events carry the special keys in a subtype and a data word.
        let isSystem = type.rawValue == TapEventMask.systemDefinedType
        // Read without AppKit, which insists on the main thread for some of them (only for system-defined events).
        let system = isSystem ? SystemEventWords(event) : nil
        // Mouse events carry movement.
        let isMouse = !isKey && !isSystem && type != .null
        // Scroll events carry their own deltas.
        let isScroll = type == .scrollWheel
        // Build from the fields.
        self.init(
            type: type,
            keyCode: isKey ? event.getIntegerValueField(.keyboardEventKeycode) : 0,
            isRepeat: isKey && event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            flags: event.flags,
            deltaX: isMouse ? event.getDoubleValueField(.mouseEventDeltaX) : 0,
            deltaY: isMouse ? event.getDoubleValueField(.mouseEventDeltaY) : 0,
            targetProcessID: pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID)),
            subtype: system?.subtype ?? 0,
            data1: system?.data1 ?? 0,
            location: isMouse ? event.location : .zero,
            scrollLines: isScroll ? event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) : 0,
            scrollLinesX: isScroll ? event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) : 0,
            scrollPoints: isScroll ? Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) : 0,
            scrollPointsX: isScroll ? Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)) : 0,
            isContinuous: isScroll && event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            userData: event.getIntegerValueField(.eventSourceUserData))
    }
}

/// What a filtering subscriber decides about an event.
public enum TapDecision: Sendable {
    /// Let it through.
    case pass
    /// Drop it (only filtering subscribers can).
    case swallow
    /// Let it through with these modifiers held too (only filtering subscribers can).
    case addFlags(CGEventFlags)
}

/// A decision can be compared in tests and when several subscribers answer.
extension TapDecision: Equatable {}

/// How a subscriber uses the tap.
public enum TapMode: Sendable {
    /// Only watches (counts, sounds). The tap stays listen-only (one shared, listen-only tap), which needs
    /// Input Monitoring for keys.
    case listen
    /// May swallow events (the keyboard cleaner). Makes the tap an active one, which needs
    /// Accessibility.
    case filter
}

/// The event kinds a subscriber wants, as a `CGEventMask`.
public struct TapEventMask: OptionSet, Sendable, Hashable {
    /// One bit per `CGEventType` raw value.
    public let rawValue: UInt64

    /// Creates a mask from raw bits.
    /// - Parameter rawValue: The bits.
    public init(rawValue: UInt64) {
        // Store them.
        self.rawValue = rawValue
    }

    /// A mask of event kinds.
    /// - Parameter types: The kinds.
    public init(_ types: [CGEventType]) {
        // One bit per kind.
        self.init(rawValue: types.reduce(0) { $0 | (1 << UInt64($1.rawValue)) })
    }

    /// Whether the mask includes a kind.
    /// - Parameter type: The kind.
    public func contains(_ type: CGEventType) -> Bool {
        // Kinds past 63 (tap-disabled notices) are never in a mask.
        guard type.rawValue < 64 else { return false }
        // Test the bit.
        return rawValue & (1 << UInt64(type.rawValue)) != 0
    }

    /// Key presses and releases.
    public static let keys = TapEventMask([.keyDown, .keyUp])
    /// Key presses, releases and modifier changes.
    public static let allKeys = TapEventMask([.keyDown, .keyUp, .flagsChanged])
    /// Mouse and trackpad clicks.
    public static let clicks = TapEventMask([.leftMouseDown, .rightMouseDown, .otherMouseDown])
    /// Pointer movement, including drags.
    public static let movement = TapEventMask([.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged])
    /// Presses, drags and releases of the left and right buttons (moving and snapping windows).
    public static let drags = TapEventMask([
        .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
    ])
    /// Scroll wheel and trackpad scrolls.
    public static let scroll = TapEventMask([.scrollWheel])
    /// The raw event type of system-defined events (NX_SYSDEFINED), which has no `CGEventType` name.
    public static let systemDefinedType: UInt32 = 14
    /// System-defined events: the volume, brightness, keyboard backlight and media keys.
    public static let systemDefined = TapEventMask(rawValue: 1 << UInt64(systemDefinedType))
    /// Whether any keyboard kind is included (those need Input Monitoring).
    public var includesKeyboard: Bool {
        // Any of the three keyboard kinds.
        !intersection(.allKeys).isEmpty
    }
}

/// The tap the subscribers need: which events, and whether any may swallow.
public struct TapConfiguration: Equatable, Sendable {
    /// Every event kind any subscriber wants.
    public let mask: TapEventMask
    /// Whether any subscriber filters (the tap must be active, not listen-only).
    public let filters: Bool
}

/// Hands events to subscribers on the tap's thread. Shared between the main actor (which adds
/// and removes subscribers) and the tap's thread (which dispatches), behind a lock.
final class TapDispatcher: Sendable {
    /// One subscriber.
    struct Subscriber: Sendable {
        /// The kinds it wants.
        let mask: TapEventMask
        /// Whether it may swallow.
        let mode: TapMode
        /// Called on the tap's thread for each wanted event.
        let handler: @Sendable (TapEvent) -> TapDecision
    }

    /// Subscribers by ID.
    private let subscribers = OSAllocatedUnfairLock<[UUID: Subscriber]>(initialState: [:])

    /// Adds a subscriber.
    /// - Parameters:
    ///   - id: Its key.
    ///   - subscriber: The subscriber.
    func add(_ id: UUID, _ subscriber: Subscriber) {
        // Insert under the lock.
        subscribers.withLock { $0[id] = subscriber }
    }

    /// Removes a subscriber.
    /// - Parameter id: Its key.
    func remove(_ id: UUID) {
        // Remove under the lock.
        subscribers.withLock { $0[id] = nil }
    }

    /// The tap the current subscribers need, or nil for none.
    var configuration: TapConfiguration? {
        // Snapshot under the lock.
        let current = subscribers.withLock { Array($0.values) }
        // None: no tap.
        guard !current.isEmpty else { return nil }
        // The union of their masks, and whether any filters.
        return TapConfiguration(
            mask: current.reduce(TapEventMask()) { $0.union($1.mask) },
            filters: current.contains { $0.mode == .filter })
    }

    /// Gives an event to every subscriber that wants it. Swallowed if any filtering subscriber
    /// says so, else given every modifier they add; listeners can't do either.
    /// - Parameter event: The event.
    func dispatch(_ event: TapEvent) -> TapDecision {
        // Snapshot under the lock, then call handlers outside it.
        let current = subscribers.withLock { Array($0.values) }
        // Pass unless told otherwise.
        var decision = TapDecision.pass
        // Each interested subscriber.
        for subscriber in current where subscriber.mask.contains(event.type) {
            // Ask it.
            let answer = subscriber.handler(event)
            // Only filters may change anything.
            guard subscriber.mode == .filter else { continue }
            // Combine it with the answers so far.
            decision = Self.combine(decision, answer)
        }
        // The verdict.
        return decision
    }

    /// Combines two filters' answers: dropping wins over modifiers, and modifiers add up.
    /// - Parameters:
    ///   - first: One answer.
    ///   - second: The other.
    static func combine(_ first: TapDecision, _ second: TapDecision) -> TapDecision {
        // Every pair.
        switch (first, second) {
        // Either one drops it.
        case (.swallow, _), (_, .swallow): .swallow
        // Both add modifiers.
        case (.addFlags(let one), .addFlags(let two)): .addFlags(one.union(two))
        // Only the first adds some.
        case (.addFlags, .pass): first
        // The second's answer stands.
        case (.pass, _): second
        }
    }
}

/// What the tap's C callback reaches through its user-info pointer. Lives only on the tap's
/// thread.
private final class TapContext {
    /// The dispatcher.
    let dispatcher: TapDispatcher
    /// The tap's port, to re-enable it if macOS disables it.
    var port: CFMachPort?

    /// Creates the context.
    /// - Parameter dispatcher: The dispatcher.
    init(dispatcher: TapDispatcher) {
        // Keep it.
        self.dispatcher = dispatcher
    }
}

/// The tap's callback: copies the event out and asks the dispatcher. It runs on the tap's own thread and
/// has to stay quick, because macOS turns a slow tap off.
private func eventTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // No context: let it through.
    guard let refcon else { return Unmanaged.passUnretained(event) }
    // The context the tap was created with.
    let context = Unmanaged<TapContext>.fromOpaque(refcon).takeUnretainedValue()
    // macOS disables slow taps; turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        // Re-enable.
        if let port = context.port { CGEvent.tapEnable(tap: port, enable: true) }
        // Pass the notice along.
        return Unmanaged.passUnretained(event)
    }
    // Ask the subscribers.
    let decision = context.dispatcher.dispatch(TapEvent(event, type: type))
    // Act on the verdict.
    switch decision {
    // Dropped.
    case .swallow: return nil
    // Passed on with more modifiers held.
    case .addFlags(let flags): event.flags = event.flags.union(flags)
    // Unchanged.
    case .pass: break
    }
    // On to the apps.
    return Unmanaged.passUnretained(event)
}

/// Stops the run loop of whichever thread it's performed on. Stateless, so it can be shared.
private final class RunLoopStopper: NSObject, Sendable {
    /// Stops the current thread's run loop; performed on the tap's thread.
    @objc func stopCurrentRunLoop() {
        // The tap thread's run loop returns from its run call.
        CFRunLoopStop(CFRunLoopGetCurrent())
    }
}

/// One running tap on its own thread, so a busy main thread never delays input.
@MainActor
final class TapThread {
    /// The thread running the tap.
    private let thread: Thread
    /// Set when the tap should go away; read by the tap's thread.
    private let stopRequested: OSAllocatedUnfairLock<Bool>
    /// Stops the run loop on the tap's thread.
    private let stopper = RunLoopStopper()

    /// Starts the tap on a new thread.
    /// - Parameters:
    ///   - configuration: Which events and whether it filters.
    ///   - dispatcher: Who gets the events.
    ///   - onReady: Called on the tap's thread with whether the tap was created.
    init(_ configuration: TapConfiguration, dispatcher: TapDispatcher, onReady: @escaping @Sendable (Bool) -> Void) {
        // The stop flag, shared with the thread.
        let stopRequested = OSAllocatedUnfairLock(initialState: false)
        // Keep it.
        self.stopRequested = stopRequested
        // The thread runs the tap until stopped.
        thread = Thread {
            // Create, run and clean up the tap.
            Self.run(configuration, dispatcher: dispatcher, stopRequested: stopRequested, onReady: onReady)
        }
        // A name for debuggers and Instruments.
        thread.name = "BetterNotchOut event tap"
        // Input is latency-sensitive.
        thread.qualityOfService = .userInteractive
        // Go.
        thread.start()
    }

    /// Asks the tap to stop and its thread to end.
    func stop() {
        // Flag it first, so a run loop that hasn't started yet exits at once.
        stopRequested.withLock { $0 = true }
        // Interrupt the run loop on the tap's own thread (a finished thread ignores this).
        stopper.perform(#selector(RunLoopStopper.stopCurrentRunLoop), on: thread, with: nil, waitUntilDone: false)
    }

    /// The thread's body.
    /// - Parameters:
    ///   - configuration: Which events and whether it filters.
    ///   - dispatcher: Who gets the events.
    ///   - stopRequested: Set when the tap should go away.
    ///   - onReady: Reports whether the tap was created.
    nonisolated private static func run(
        _ configuration: TapConfiguration, dispatcher: TapDispatcher, stopRequested: OSAllocatedUnfairLock<Bool>,
        onReady: @escaping @Sendable (Bool) -> Void
    ) {
        // The context, owned by this thread.
        let context = TapContext(dispatcher: dispatcher)
        // Retained while the tap exists.
        let refcon = Unmanaged.passRetained(context).toOpaque()
        // Create the tap at the session level, first in line.
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap,
                options: configuration.filters ? .defaultTap : .listenOnly,
                eventsOfInterest: configuration.mask.rawValue, callback: eventTapCallback, userInfo: refcon)
        else {
            // Refused (usually a missing permission): drop the context and report.
            Unmanaged<TapContext>.fromOpaque(refcon).release()
            // Report the failure.
            onReady(false)
            // End the thread.
            return
        }
        // Let the callback re-enable it.
        context.port = port
        // The port's run-loop source.
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        // This thread's run loop.
        let loop = CFRunLoopGetCurrent()
        // Deliver events here.
        CFRunLoopAddSource(loop, source, .commonModes)
        // Turn it on.
        CGEvent.tapEnable(tap: port, enable: true)
        // Report success.
        onReady(true)
        // Run until stopped (the stopper makes the run call return).
        while !stopRequested.withLock({ $0 }) {
            // Run for a long while; stop() interrupts it.
            _ = CFRunLoopRunInMode(.defaultMode, 3600, false)
        }
        // Turn the tap off.
        CGEvent.tapEnable(tap: port, enable: false)
        // Remove the source.
        CFRunLoopRemoveSource(loop, source, .commonModes)
        // Invalidate the port.
        CFMachPortInvalidate(port)
        // Drop the context.
        Unmanaged<TapContext>.fromOpaque(refcon).release()
    }
}

/// The one shared event tap: installed only while a feature needs it, listen-only unless one filters.
///
/// Features subscribe through `FeatureContext.listen(to:mode:handler:)`. The tap is installed only
/// while at least one subscriber exists, stays listen-only unless a subscriber must swallow events,
/// and runs on its own thread. Handlers run on that thread: keep them short, and hop to the main
/// actor only when the UI needs to change.
@MainActor
@Observable
public final class EventTapCenter {
    /// The tap every feature shares.
    public static let shared = EventTapCenter()

    /// Whether a tap is installed right now.
    public private(set) var isInstalled = false
    /// The tap the subscribers need, or nil when none do.
    public private(set) var wanted: TapConfiguration?
    /// Why the last install failed, or nil.
    public private(set) var failure: TapFailure?

    /// Why the tap couldn't be installed.
    public enum TapFailure: Equatable, Sendable {
        /// Keyboard events need Input Monitoring.
        case needsInputMonitoring
        /// A filtering tap needs Accessibility.
        case needsAccessibility
        /// macOS refused for another reason.
        case refused
    }

    /// Subscribers, shared with the tap's thread.
    @ObservationIgnored private let dispatcher = TapDispatcher()
    /// The running tap, if any.
    @ObservationIgnored private var thread: TapThread?
    /// Identifies the current tap, so a late report from a replaced one is ignored.
    @ObservationIgnored private var threadToken: UUID?
    /// The configuration of the running tap.
    @ObservationIgnored private var running: TapConfiguration?
    /// Checks the permissions a configuration needs; replaced in tests.
    @ObservationIgnored var permissionCheck: @MainActor (TapConfiguration) -> TapFailure? = EventTapCenter
        .checkPermissions
    /// Whether to really install taps (off in tests).
    @ObservationIgnored var installsTaps = true

    /// Creates a center; the app uses `shared`, tests make their own.
    public init() {}

    /// A center that never installs a real tap or checks permissions, for feature tests; feed it
    /// events with `deliver(_:)`.
    /// - Parameter failing: A failure to report for every tap, to test a missing permission.
    public static func detached(failing: TapFailure? = nil) -> EventTapCenter {
        // A fresh center.
        let center = EventTapCenter()
        // Never a real tap.
        center.installsTaps = false
        // The given failure, or none.
        center.permissionCheck = { _ in failing }
        // Ready.
        return center
    }

    /// Hands an event to the subscribers just as the tap's thread would (feature tests use it with
    /// a detached center).
    /// - Parameter event: The event.
    /// - Returns: Whether a filtering subscriber swallowed it.
    @discardableResult
    public func deliver(_ event: TapEvent) -> TapDecision {
        // The same path as real events.
        dispatcher.dispatch(event)
    }

    /// Subscribes to input events until the subscription is cancelled.
    /// - Parameters:
    ///   - mask: The event kinds wanted.
    ///   - mode: Listen only, or filter (may swallow).
    ///   - handler: Runs on the tap's thread for each event; its answer matters only when filtering.
    public func subscribe(
        _ mask: TapEventMask, mode: TapMode = .listen,
        handler: @escaping @Sendable (TapEvent) -> TapDecision
    ) -> ChangeSubscription {
        // A key for this subscriber.
        let id = UUID()
        // Add it.
        dispatcher.add(id, TapDispatcher.Subscriber(mask: mask, mode: mode, handler: handler))
        // Install or widen the tap.
        reconcile()
        // Cancelling removes it and shrinks or removes the tap.
        return ChangeSubscription { [weak self] in
            // Remove the subscriber.
            self?.dispatcher.remove(id)
            // Shrink or remove the tap.
            self?.reconcile()
        }
    }

    /// Tries again to install the tap (after a permission was granted).
    public func retry() {
        // Forget the running configuration so reconcile rebuilds.
        if thread == nil { running = nil }
        // Rebuild.
        reconcile()
    }

    /// The permission a configuration lacks, if any.
    /// - Parameter configuration: The tap wanted.
    static func checkPermissions(_ configuration: TapConfiguration) -> TapFailure? {
        // A filtering (active) tap needs Accessibility, which also covers the keys it sees.
        if configuration.filters { return AXIsProcessTrusted() ? nil : .needsAccessibility }
        // A listen-only tap on keys needs Input Monitoring (checked without prompting).
        if configuration.mask.includesKeyboard && !CGPreflightListenEventAccess() { return .needsInputMonitoring }
        // Nothing missing.
        return nil
    }

    /// Makes the installed tap match what the subscribers need.
    private func reconcile() {
        // What's needed now.
        let needed = dispatcher.configuration
        // Publish it.
        wanted = needed
        // Already right: nothing to do.
        guard needed != running || (needed != nil && thread == nil) else { return }
        // Remove the old tap.
        thread?.stop()
        // Forget it.
        thread = nil
        // And its key, so its late report is ignored.
        threadToken = nil
        // Not installed.
        isInstalled = false
        // Remember the target.
        running = needed
        // Nobody needs a tap: done.
        guard let needed else {
            // No failure without a tap.
            failure = nil
            // Done.
            return
        }
        // A missing permission: report it instead of prompting.
        if let missing = permissionCheck(needed) {
            // Say why.
            failure = missing
            // Done.
            return
        }
        // Tests stop here.
        guard installsTaps else { return }
        // A key so the callback can tell whether its tap is still the current one.
        let token = UUID()
        // Remember which tap is current.
        threadToken = token
        // Start a new tap; the result hops back to the main actor.
        thread = TapThread(needed, dispatcher: dispatcher) { [weak self] created in
            // Back on the main actor.
            Task { @MainActor [weak self] in
                // Ignore a tap that was replaced meanwhile.
                guard let self, self.threadToken == token else { return }
                // Record the outcome.
                self.isInstalled = created
                // And any failure.
                self.failure = created ? nil : .refused
                // A refused tap leaves no thread.
                if !created { self.thread = nil }
            }
        }
    }
}

/// Event-tap subscriptions that the feature's ledger releases.
extension FeatureContext {
    /// Subscribes to the shared event tap until the feature stops.
    /// - Parameters:
    ///   - mask: The event kinds wanted.
    ///   - mode: Listen only, or filter (may swallow).
    ///   - center: The tap center (the shared one by default).
    ///   - handler: Runs on the tap's thread for each event.
    /// - Returns: A ledger token, to unsubscribe early.
    @discardableResult
    public func listen(
        to mask: TapEventMask, mode: TapMode = .listen, center: EventTapCenter = .shared,
        handler: @escaping @Sendable (TapEvent) -> TapDecision
    ) -> ResourceLedger.Token {
        // Subscribe.
        let subscription = center.subscribe(mask, mode: mode, handler: handler)
        // Cancelling is the release; it counts as an event tap.
        return resources.track(.eventTap) {
            // Unsubscribe (the tap goes away with its last subscriber).
            subscription.cancel()
        }
    }
}
