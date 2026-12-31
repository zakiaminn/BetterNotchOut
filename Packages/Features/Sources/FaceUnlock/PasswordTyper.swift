// SystemBridge provides the keys and the state of the login session.
import SystemBridge
// os provides the lock.
import os

/// Lets one password be typed, until somebody takes the permission back. Typing happens away from the main
/// thread, so this is how it hears that the feature was turned off or that the display went dark.
final class TypingPermit: Sendable {
    /// Whether it still holds.
    private let state = OSAllocatedUnfairLock(initialState: true)

    /// Whether it still holds.
    var isValid: Bool {
        // Read safely.
        state.withLock { $0 }
    }

    /// Takes it back, for good.
    func revoke() {
        // Not any more.
        state.withLock { $0 = false }
    }
}

/// Types the password into the real lock screen and nowhere else.
struct PasswordTyper: Sendable {
    /// How typing ended.
    enum Result: Equatable, Sendable {
        /// Everything was typed, with Return.
        case typed
        /// Something was in the way, or came in between. Return wasn't pressed.
        case stopped(UnlockObstacle)
    }

    /// The most Delete presses before the password.
    static let mostDeletes = 40
    /// How long to wait before Return. Keys arrive a moment after they're sent, and by then a lock screen that
    /// was about to go away is gone.
    static let breath: Duration = .milliseconds(40)

    /// The keyboard.
    let keys: any LockScreenTyping
    /// Knows whether the lock screen's password field has the keyboard.
    let session: any LoginSessionReading

    /// Types a password and presses Return.
    ///
    /// Before every single event it asks the window server whether the Mac is locked, the login window is in
    /// front and has the keyboard to itself. If not, it stops.
    /// - Parameters:
    ///   - password: The password. It's wiped at the end, whatever happens.
    ///   - deletes: How many characters may be in the field already.
    ///   - permit: Ends it from outside.
    func type(_ password: SecretBytes, clearing deletes: Int, permit: TypingPermit) async -> Result {
        // Gone from memory afterwards.
        defer { password.wipe() }
        // Not allowed.
        guard keys.isAllowed() else { return .stopped(.forbidden) }
        // What's in the field already goes first.
        for _ in 0..<min(max(deletes, 0), Self.mostDeletes) {
            // Only there.
            if let reason = obstacle(permit) { return .stopped(reason) }
            // Not sent.
            guard keys.pressDelete() else { return .stopped(.forbidden) }
        }
        // What came in between, if anything did.
        var reason: UnlockObstacle?
        // The password, piece by piece.
        let isTyped = password.forEachPiece(limit: LockScreenKeys.pieceLimit) { piece in
            // Only there.
            reason = obstacle(permit)
            // Sent, if nothing is in the way.
            return reason == nil && keys.type(piece)
        }
        // Not needed any more, whatever comes next.
        password.wipe()
        // Stopped halfway.
        guard isTyped else { return .stopped(reason ?? .forbidden) }
        // The keys arrive.
        try? await Task.sleep(for: Self.breath)
        // Return, only there.
        if let reason = obstacle(permit) { return .stopped(reason) }
        // Not sent.
        guard keys.pressReturn() else { return .stopped(.forbidden) }
        // Done.
        return .typed
    }

    /// What keeps the next key from going to the lock screen, or from being wanted; nil when nothing does.
    /// - Parameter permit: Ends it from outside.
    private func obstacle(_ permit: TypingPermit) -> UnlockObstacle? {
        // Both, asked right now.
        session.state().obstacle ?? (permit.isValid ? nil : .calledOff)
    }
}

/// Tells a single key press, which asks for a scan, from somebody who's typing the password.
struct KeyPressRule {
    /// What the last look showed.
    enum Verdict: Equatable {
        /// Nothing new.
        case nothing
        /// Somebody pressed one key and waits.
        case scan
        /// The same, but so soon after the lock that nobody may look yet. It's kept, and `scan` follows.
        case later
        /// Somebody is typing.
        case typing
    }

    /// How long nothing may follow the one key, in seconds.
    static let pause: Double = 0.35
    /// How long somebody counts as typing after their last key, in seconds.
    static let typingLength: Double = 4

    /// The counts at the last look.
    private var last: (keys: UInt32, modifiers: UInt32)?
    /// When the one key was pressed.
    private var pressed: Double?
    /// When somebody last typed.
    private var typed: Double?
    /// Whether one key was pressed right after the lock and nobody has looked since.
    private var isKept = false

    /// Forgets a key from right after the lock, because somebody looks already.
    mutating func dropKept() {
        // One look is enough.
        isKept = false
    }

    /// Looks at the counts.
    /// - Parameters:
    ///   - keys: How many keys were pressed so far.
    ///   - modifiers: How often modifiers changed so far.
    ///   - time: When, in seconds.
    ///   - isQuiet: Whether the Mac was locked so recently that nobody may look yet.
    mutating func look(keys: UInt32, modifiers: UInt32, at time: Double, isQuiet: Bool = false) -> Verdict {
        // The first look has nothing to compare with.
        guard let before = last else {
            // Remembered.
            last = (keys, modifiers)
            // Nothing new.
            return .nothing
        }
        // Remembered for the next one.
        last = (keys, modifiers)
        // The counters may wrap around.
        let newKeys = keys &- before.keys
        // A modifier going down and up is one press.
        let hasModifier = modifiers != before.modifiers
        // Several keys, or another one soon after the first.
        if newKeys > 1 || (newKeys == 1 && (pressed != nil || isTyping(at: time))) {
            // Typing.
            typed = time
            // Not a single press.
            pressed = nil
            // Nor was the one before.
            isKept = false
            // Said.
            return .typing
        }
        // Control and Command are let go right after ⌃⌘Q, which counts as much as a press of Shift, and a Q that was held
        // down may have come once more. So here a modifier asks for nothing, and takes back what came before it.
        if isQuiet, hasModifier {
            // Neither the key that waits nor the one that's kept.
            (pressed, isKept) = (nil, false)
            // Still typing, or nothing.
            return isTyping(at: time) ? .typing : .nothing
        }
        // The first one.
        if newKeys == 1 || (hasModifier && pressed == nil && !isTyping(at: time)) {
            // Wait whether more follow.
            pressed = time
            // Not yet.
            return .nothing
        }
        // One key, and nothing since.
        if let pressed, time - pressed >= Self.pause {
            // Used up.
            self.pressed = nil
            // Unless it's too early.
            isKept = isQuiet
            // Go, now or later.
            return isQuiet ? .later : .scan
        }
        // One key right after the lock, nothing since, and now somebody may look.
        if isKept, pressed == nil, !isQuiet {
            // Used up.
            isKept = false
            // Go.
            return .scan
        }
        // Still typing, or nothing.
        return isTyping(at: time) ? .typing : .nothing
    }

    /// Whether somebody typed a moment ago.
    /// - Parameter time: The time, in seconds.
    private func isTyping(at time: Double) -> Bool {
        // Not long ago.
        typed.map { time - $0 < Self.typingLength } ?? false
    }
}
