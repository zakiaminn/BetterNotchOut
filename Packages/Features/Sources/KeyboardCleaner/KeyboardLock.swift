// CoreGraphics provides event types and flags.
import CoreGraphics
// NotchKit provides DeadlineAlarm and the event tap types.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// The keyboard lock's state (TIME-13): when it ends and whether the screens are black.
@MainActor
@Observable
final class KeyboardLock {
    /// When the lock ends, or nil when unlocked.
    private(set) var endsAt: ContinuousClock.Instant?
    /// Whether the screens are blacked out too.
    private(set) var blackout = false
    /// Ends the lock on time.
    @ObservationIgnored private let alarm = DeadlineAlarm()
    /// Called after every change (lock, unlock, blackout).
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// Creates an unlocked lock.
    init() {}

    /// Whether the keyboard is locked.
    var isLocked: Bool {
        // Locked while there's an end.
        endsAt != nil
    }

    /// Time left until it unlocks by itself.
    /// - Parameter now: The current instant.
    func remaining(at now: ContinuousClock.Instant = .now) -> Duration {
        // Zero when unlocked or past the end.
        guard let endsAt, endsAt > now else { return .zero }
        // The rest.
        return endsAt - now
    }

    /// Locks the keyboard, or extends a lock that's on (and blacks out if asked).
    /// - Parameters:
    ///   - duration: How long.
    ///   - blackout: Whether to black out the screens as well.
    ///   - now: The current instant.
    func lock(for duration: Duration, blackout: Bool, now: ContinuousClock.Instant = .now) {
        // The new end.
        let end = now + duration
        // Remember it.
        endsAt = end
        // A blackout stays on once asked for, until unlock.
        self.blackout = self.blackout || blackout
        // Unlock on time.
        alarm.arm(at: end) { [weak self] in self?.unlock() }
        // Tell the feature.
        onChange?()
    }

    /// Unlocks now.
    func unlock() {
        // Already unlocked: nothing to do.
        guard isLocked else { return }
        // No alarm.
        alarm.cancel()
        // No end.
        endsAt = nil
        // No blackout.
        blackout = false
        // Tell the feature.
        onChange?()
    }

    /// Whether an alarm is pending (tests).
    var isAlarmArmed: Bool {
        // The alarm's state.
        alarm.isArmed
    }
}

/// What the tap does while the keyboard is locked. Pure, so it's tested without a real tap.
enum KeyboardLockFilter {
    /// The `NX_SYSDEFINED` event type: media, brightness and volume keys.
    static let systemDefinedType: UInt32 = 14
    /// Every keyboard event, including media keys.
    static let mask = TapEventMask(rawValue: TapEventMask.allKeys.rawValue | (1 << UInt64(systemDefinedType)))
    /// The modifiers of the unlock shortcut, ⌃⌥⌘⎋.
    static let unlockModifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
    /// The Escape key's virtual key code.
    static let escapeKeyCode: Int64 = 53

    /// Whether an event is the unlock shortcut, ⌃⌥⌘⎋.
    /// - Parameter event: A keyboard event.
    static func isUnlockShortcut(_ event: TapEvent) -> Bool {
        // Escape pressed with Control, Option and Command held.
        event.type == .keyDown && event.keyCode == escapeKeyCode && event.flags.isSuperset(of: unlockModifiers)
    }
}
