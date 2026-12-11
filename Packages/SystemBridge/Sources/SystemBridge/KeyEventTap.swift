// CoreGraphics provides event taps.
import CoreGraphics
// Foundation provides UUID.
import Foundation

/// One key press seen by the shared tap.
public struct KeyStroke: Sendable, Equatable {
    /// The characters the key produced with the current layout and modifiers (empty for arrows,
    /// function keys and the like).
    public var characters: String
    /// The hardware key code.
    public var keyCode: UInt16
    /// Modifier flags (`CGEventFlags` raw value).
    public var flags: UInt64

    /// Creates a key stroke.
    /// - Parameters:
    ///   - characters: The produced characters.
    ///   - keyCode: The key code.
    ///   - flags: The modifier flags.
    public init(characters: String, keyCode: UInt16, flags: UInt64) {
        // Store the characters.
        self.characters = characters
        // Store the key code.
        self.keyCode = keyCode
        // Store the flags.
        self.flags = flags
    }

    /// Whether ⌘, ⌃ or ⌥ was held (shortcuts, not typing).
    public var hasCommandModifiers: Bool {
        // The modifier bits.
        let mask = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskControl.rawValue
        // ⌘ or ⌃ means a shortcut; ⌥ alone still types characters.
        return flags & mask != 0
    }

    /// Key codes that move the caret or end a word without typing (arrows, return, tab, escape).
    public var movesCaret: Bool {
        // Return, tab, escape, arrows, home, end, page up and down, forward delete.
        [36, 48, 53, 76, 115, 116, 117, 119, 121, 123, 124, 125, 126].contains(keyCode)
    }

    /// The Delete (backspace) key.
    public var isDeleteBackward: Bool {
        // kVK_Delete.
        keyCode == 51
    }
}

/// The app's one keyboard event tap (PRD §6 rule 7): listen-only, and installed only while at
/// least one feature is subscribed. Text expansion (CLIP-10) uses it; other features that need
/// keystrokes should subscribe here instead of creating their own tap.
///
/// The tap's callback only copies the key into the subscribers' streams, so it costs next to
/// nothing on the main run loop, and listen-only taps never hold up the user's typing.
/// Needs Input Monitoring; without it `subscribe()` returns nil.
@MainActor
public final class KeyEventTap {
    /// The app-wide instance.
    public static let shared = KeyEventTap()

    /// Live subscribers.
    private var subscribers: [UUID: AsyncStream<KeyStroke>.Continuation] = [:]
    /// The tap, while installed.
    private var tap: CFMachPort?
    /// Its run-loop source, while installed.
    private var source: CFRunLoopSource?

    /// Creates the tap holder; nothing is installed until someone subscribes. Only `shared` exists,
    /// since the C callback delivers to it.
    private init() {}

    /// Whether Input Monitoring is granted (never prompts).
    public nonisolated static func hasListenAccess() -> Bool {
        // The system's preflight check.
        CGPreflightListenEventAccess()
    }

    /// Asks for Input Monitoring (shows the system prompt once; afterwards it opens nothing).
    public nonisolated static func requestListenAccess() {
        // Ask.
        _ = CGRequestListenEventAccess()
    }

    /// Whether the tap is installed.
    public var isInstalled: Bool {
        // A tap exists.
        tap != nil
    }

    /// How many features are listening.
    public var subscriberCount: Int {
        // Count them.
        subscribers.count
    }

    /// Starts receiving key presses. Installs the tap on the first subscriber.
    /// - Returns: A token for `unsubscribe` and the stream, or nil without Input Monitoring.
    public func subscribe() -> (id: UUID, strokes: AsyncStream<KeyStroke>)? {
        // Install on demand.
        if tap == nil, !install() { return nil }
        // A new stream; slow consumers drop old keys rather than buffer them.
        let (stream, continuation) = AsyncStream<KeyStroke>.makeStream(bufferingPolicy: .bufferingNewest(64))
        // Its token.
        let id = UUID()
        // Register.
        subscribers[id] = continuation
        // Hand back.
        return (id, stream)
    }

    /// Stops a subscription. Removes the tap with the last one.
    /// - Parameter id: The token from `subscribe()`.
    public func unsubscribe(_ id: UUID) {
        // Finish and forget the stream.
        subscribers.removeValue(forKey: id)?.finish()
        // Nobody left: remove the tap.
        if subscribers.isEmpty { uninstall() }
    }

    /// Creates the tap and adds it to the main run loop.
    private func install() -> Bool {
        // Key downs only.
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        // A listen-only session tap; nil without Input Monitoring.
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
                callback: keyEventTapCallback, userInfo: nil)
        else { return false }
        // Its run-loop source.
        guard let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            // Without a source the tap can't run.
            CFMachPortInvalidate(port)
            // Failed.
            return false
        }
        // Run it on the main run loop in every mode (menus track in their own mode).
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        // Turn it on.
        CGEvent.tapEnable(tap: port, enable: true)
        // Keep both.
        tap = port
        // The source.
        source = runLoopSource
        // Installed.
        return true
    }

    /// Removes the tap.
    private func uninstall() {
        // The source first.
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        // Then the port.
        if let tap {
            // Off.
            CGEvent.tapEnable(tap: tap, enable: false)
            // Gone.
            CFMachPortInvalidate(tap)
        }
        // Forget both.
        source = nil
        // The port.
        tap = nil
    }

    /// Reads a key press out of an event (on the tap's thread, before the hop to the main actor).
    /// - Parameter event: A key-down event.
    nonisolated static func stroke(from event: CGEvent) -> KeyStroke {
        // Up to 8 UTF-16 units.
        var length = 0
        // The buffer.
        var buffer = [UniChar](repeating: 0, count: 8)
        // The characters the key produced.
        event.keyboardGetUnicodeString(
            maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
        // The stroke.
        return KeyStroke(
            characters: String(utf16CodeUnits: buffer, count: length),
            keyCode: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
            flags: event.flags.rawValue)
    }

    /// Handles one event from the tap (on the main run loop).
    /// - Parameters:
    ///   - type: The event type.
    ///   - stroke: The key press, for key downs.
    fileprivate func handle(type: CGEventType, stroke: KeyStroke?) {
        // The system turns taps off after timeouts or user input bursts; turn it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Re-enable.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // Nothing to deliver.
            return
        }
        // Only key downs carry a stroke.
        guard let stroke else { return }
        // Fan out.
        for continuation in subscribers.values {
            // Deliver.
            continuation.yield(stroke)
        }
    }
}

/// The tap's C callback: hands the key press to the shared instance on the main thread.
private func keyEventTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // Read the key here so only Sendable values cross to the main actor.
    let stroke = type == .keyDown ? KeyEventTap.stroke(from: event) : nil
    // The tap runs on the main run loop, so this is the main thread.
    MainActor.assumeIsolated {
        // The one instance (taps are only ever installed by it).
        KeyEventTap.shared.handle(type: type, stroke: stroke)
    }
    // Listen-only: pass the event through unchanged.
    return Unmanaged.passUnretained(event)
}
