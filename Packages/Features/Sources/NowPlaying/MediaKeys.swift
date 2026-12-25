// CoreGraphics provides event taps.
import CoreGraphics
// Foundation provides the run loop the tap is on.
import Foundation
// NotchKit provides SystemEventWords, which reads the key out of the event.
import NotchKit

/// A media key on the keyboard or Touch Bar (MUS-12).
enum MediaKey: Equatable, Sendable {
    /// Play/pause.
    case playPause
    /// Next track (fast-forward on some keyboards).
    case next
    /// Previous track (rewind on some keyboards).
    case previous

    /// One media key press as the event carries it.
    struct Press: Equatable, Sendable {
        /// Which key.
        let key: MediaKey
        /// Pressed (true) or released (false).
        let isDown: Bool
        /// A key-repeat while held.
        let isRepeat: Bool
    }

    /// The system-defined event subtype that carries auxiliary key presses.
    static let auxiliaryKeySubtype = 8

    /// Reads a media key press from a system-defined event's subtype and `data1`, following the
    /// public layout in IOKit's `ev_keymap.h`: the key type in the high 16 bits, then the state
    /// (0xA down, 0xB up) and a repeat bit in the low 16.
    /// - Parameters:
    ///   - subtype: The event's subtype.
    ///   - data1: The event's first data word.
    /// - Returns: The press, or nil for anything that isn't play, next or previous.
    static func decode(subtype: Int, data1: Int) -> Press? {
        // Only auxiliary key events.
        guard subtype == auxiliaryKeySubtype else { return nil }
        // NX_KEYTYPE_* in the high half.
        let keyType = (data1 & 0xFFFF_0000) >> 16
        // Flags in the low half.
        let flags = data1 & 0xFFFF
        // 0xA pressed, 0xB released.
        let state = (flags & 0xFF00) >> 8
        // Which key.
        let key: MediaKey
        // NX_KEYTYPE_PLAY 16, NX_KEYTYPE_NEXT 17, NX_KEYTYPE_PREVIOUS 18, NX_KEYTYPE_FAST 19,
        // NX_KEYTYPE_REWIND 20.
        switch keyType {
        // Play/pause.
        case 16: key = .playPause
        // Next or fast-forward.
        case 17, 19: key = .next
        // Previous or rewind.
        case 18, 20: key = .previous
        // Volume, brightness and the rest stay with the system.
        default: return nil
        }
        // Only presses and releases.
        guard state == 0xA || state == 0xB else { return nil }
        // Put together.
        return Press(key: key, isDown: state == 0xA, isRepeat: flags & 0x1 != 0)
    }
}

/// Catches the play, next and previous keys before the system does, so they drive the app
/// BetterNotchOut shows instead of bringing up the system's Now Playing (MUS-12). Needs
/// Accessibility; without it `start` fails and the keys keep working as usual.
@MainActor final class MediaKeyTap {
    /// Decides what happens to a press: true to keep it from the system.
    private let handler: @MainActor (MediaKey.Press) -> Bool
    /// The tap, while running.
    private var tap: CFMachPort?
    /// Its run loop source.
    private var source: CFRunLoopSource?

    /// Creates a stopped tap.
    /// - Parameter handler: Gets each media key press; returns true to swallow it.
    init(handler: @escaping @MainActor (MediaKey.Press) -> Bool) {
        // Keep it.
        self.handler = handler
    }

    /// Whether the tap is running.
    var isRunning: Bool {
        // A port means a tap.
        tap != nil
    }

    /// Starts the tap on the main run loop.
    /// - Returns: False when the system refused (no Accessibility).
    @discardableResult
    func start() -> Bool {
        // Already running.
        if tap != nil { return true }
        // System-defined events only (NX_SYSDEFINED is 14).
        let mask = CGEventMask(1) << 14
        // Create an active tap, so presses can be swallowed.
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                callback: mediaKeyCallback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        // Its source.
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        // Run it on the main run loop, so the callback is on the main thread.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        // Turn it on.
        CGEvent.tapEnable(tap: port, enable: true)
        // Keep both.
        tap = port
        // Keep the source.
        self.source = source
        // Running.
        return true
    }

    /// Stops the tap.
    func stop() {
        // Off the run loop.
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        // Close the port.
        if let tap { CFMachPortInvalidate(tap) }
        // Forget the source.
        source = nil
        // Forget the port.
        tap = nil
    }

    /// Turns the tap back on after the system turned it off for being slow.
    fileprivate func reenable() {
        // Back on.
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Asks the handler about a press.
    /// - Parameter press: The press.
    /// - Returns: True to swallow it.
    fileprivate func shouldSwallow(_ press: MediaKey.Press) -> Bool {
        // The handler decides.
        handler(press)
    }

    /// Reads a media key press from a tapped event.
    /// - Parameter event: The event.
    nonisolated static func press(from event: CGEvent) -> MediaKey.Press? {
        // Only system-defined events. Read like in the shared tap, so it doesn't matter which thread this is on.
        guard let words = SystemEventWords(event) else { return nil }
        // Decode the key.
        return MediaKey.decode(subtype: words.subtype, data1: words.data1)
    }
}

/// The C callback the tap calls on the main thread; forwards to the tap object.
private func mediaKeyCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // No object: pass the event on.
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    // The tap object, which outlives its port.
    let tap = Unmanaged<MediaKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
    // The system turns slow taps off; turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        // The source runs on the main run loop.
        MainActor.assumeIsolated { tap.reenable() }
        // Pass it on.
        return Unmanaged.passUnretained(event)
    }
    // Only media keys.
    guard let press = MediaKeyTap.press(from: event) else { return Unmanaged.passUnretained(event) }
    // The source runs on the main run loop, so the handler can be asked directly.
    let swallow = MainActor.assumeIsolated { tap.shouldSwallow(press) }
    // Swallowed, or passed on.
    return swallow ? nil : Unmanaged.passUnretained(event)
}
