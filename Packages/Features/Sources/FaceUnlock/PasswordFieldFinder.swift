// SystemBridge provides the click and the state of the login session.
import SystemBridge

/// Why nothing may be clicked or typed right now. The words are for the log, and none of them is a secret.
enum UnlockObstacle: String, Equatable, Sendable {
    /// The Mac was unlocked some other way, or never was locked.
    case unlocked = "the Mac isn't locked"
    /// Another user is at the display.
    case elsewhere = "another user is at the display"
    /// The user types the password by hand.
    case typing = "somebody typed"
    /// The display went dark, the screen saver came, or the feature was turned off.
    case calledOff = "it was called off"
    /// Touch ID, a permission or something else is missing by now.
    case notReady = "Face Unlock isn't ready any more"
    /// macOS doesn't let the app type.
    case forbidden = "macOS doesn't let the app type"
    /// What's stored can't be used.
    case unusable = "what's stored can't be used"
    /// Some app is in front of the lock screen.
    case notInFront = "the lock screen isn't in front"
    /// The lock screen's password field doesn't have the keyboard, and nobody else has it either.
    case fieldIsGone = "nobody has secure input"
    /// Another app has the keyboard to itself.
    case keyboardIsTaken = "another app has secure input"

    /// Whether it can go away by itself, or with a click on the lock screen.
    var canPass: Bool {
        // Only what has to do with the keyboard.
        self == .notInFront || self == .fieldIsGone || self == .keyboardIsTaken
    }
}

extension LoginSessionState {
    /// What keeps a password from being typed into the lock screen; nil when it may be.
    var obstacle: UnlockObstacle? {
        // The Mac first.
        if !isLocked { return .unlocked }
        // Then whose it is.
        if !isOnConsole { return .elsewhere }
        // Then what's in front.
        if !isLockScreenInFront { return .notInFront }
        // Then the keyboard.
        return switch keyboard {
        // Free, so keys could land anywhere.
        case .nobody: .fieldIsGone
        // Somebody else's.
        case .otherApp: .keyboardIsTaken
        // The password field has it. The last word belongs to the rule itself.
        case .lockScreen: takesPassword ? nil : .notReady
        }
    }
}

/// Waits for the lock screen's password field after a scan has passed, and brings it back if it's gone.
///
/// On macOS 26 the lock screen often loses the keyboard right after locking. Pressing Space doesn't help, but
/// a click on the lock screen does. So there's one click, a short wait, and then the user is asked to click.
/// Nothing is typed here.
@MainActor
struct PasswordFieldFinder {
    /// How it ended.
    enum Outcome: Equatable {
        /// The field has the keyboard.
        case found(Way)
        /// It doesn't, and this is why.
        case notFound(UnlockObstacle)
    }

    /// What brought the field back. The words are for the log.
    enum Way: String {
        /// It had never gone.
        case atOnce = "the password field was there"
        /// The app's click.
        case click = "the password field came back after our click"
        /// Later: a click by hand, or by itself.
        case later = "the password field came back later"
    }

    /// Clicks on the lock screen.
    let pointer: any LockScreenClicking
    /// How long it waits for things.
    let timing: FaceUnlockTiming
    /// What's in the way at this moment, if anything.
    let obstacle: @MainActor () -> UnlockObstacle?
    /// Asks the user for a click.
    let askForClick: @MainActor () -> Void
    /// Writes a line into the log.
    let note: @MainActor (String) -> Void

    /// Waits for the field, and clicks at most once.
    /// - Parameter deadline: When the scan is too long ago.
    func find(until deadline: ContinuousClock.Instant) async -> Outcome {
        // In about half of the locks it's there.
        guard let first = obstacle() else { return .found(.atOnce) }
        // Said, whatever comes of it.
        note("no password field after the scan: \(first.rawValue)")
        // Nothing that a click could change.
        guard first.canPass else { return .notFound(first) }
        // A click helps only when nobody has the keyboard and the lock screen is in front.
        if first == .fieldIsGone {
            // One, if it's still like that when the moment comes.
            let click = await pointer.click { obstacle() == .fieldIsGone }
            // Said.
            note("click on the lock screen: \(click.rawValue)")
            // The field needs a moment, but not longer than the scan counts.
            let end = min(.now + (click == .clicked ? timing.clickLength : .zero), deadline)
            // There it is, or something ended it.
            switch await wait(until: end) {
            // Back.
            case nil: return .found(.click)
            // Nobody can do anything about it.
            case .some(let reason) where !reason.canPass: return .notFound(reason)
            // Still gone.
            default: break
            }
        }
        // The user can do it. Any click on the lock screen helps, and it's the same one that macOS wants.
        askForClick()
        // Until the scan is too long ago.
        let reason = await wait(until: deadline)
        // There, or not in time.
        return reason.map { .notFound($0) } ?? .found(.later)
    }

    /// Waits until the field has had the keyboard for a moment.
    /// - Parameter end: When to give up. A field that just came back still gets its moment.
    /// - Returns: What's in the way; nil when the field is there.
    private func wait(until end: ContinuousClock.Instant) async -> UnlockObstacle? {
        // Since when it's there.
        var since: ContinuousClock.Instant?
        // Until one of them happens.
        while true {
            // At this moment.
            let reason = obstacle()
            // Now.
            let now = ContinuousClock.now
            // Something is in the way.
            if let reason {
                // From the beginning.
                since = nil
                // It won't change, or there's no time left.
                if !reason.canPass || now >= end { return reason }
            } else {
                // Since now, or since before.
                let start = since ?? now
                // Remembered.
                since = start
                // Long enough. The lock screen empties the field right after it comes back, and often loses
                // the keyboard again within a moment.
                if now - start >= timing.settleLength { return nil }
            }
            // A little later.
            try? await Task.sleep(for: timing.lookInterval)
        }
    }
}
