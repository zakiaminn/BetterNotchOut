// SystemBridge provides the doubles for the lock screen.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import FaceUnlock

/// Bringing the lock screen's password field back after a scan has passed. The clicks are only counted, and
/// no test touches a real lock screen.
@MainActor
@Suite("Password field")
struct PasswordFieldFinderTests {
    /// Everything a test needs.
    @MainActor
    private final class Bench {
        /// The lock screen: locked, in front, and nobody has the keyboard.
        let session = MemoryLoginSession(LoginSessionState(isLocked: true))
        /// Counts the clicks.
        let pointer = MemoryLockScreenPointer()
        /// Whether the user types.
        var isTyping = false
        /// Runs when the user is asked for a click.
        var onAsk: @MainActor () -> Void = {}
        /// How often they were asked.
        private(set) var asks = 0
        /// What went into the log.
        private(set) var notes: [String] = []
        /// How long it waits for things.
        var timing = FaceUnlockTiming()

        /// Fast, unless a test says otherwise.
        init() {
            // The click helps at once or not at all.
            timing.clickLength = .milliseconds(10)
            // A few looks.
            timing.settleLength = .milliseconds(5)
            // Often.
            timing.lookInterval = .milliseconds(1)
        }

        /// Gives the keyboard to somebody.
        /// - Parameter keyboard: To whom.
        func give(_ keyboard: LoginSessionState.Keyboard) {
            // The rest stays.
            session.set(LoginSessionState(isLocked: true, keyboard: keyboard))
        }

        /// Looks for the field.
        /// - Parameter length: How long the scan counts.
        func find(for length: Duration = .milliseconds(30)) async -> PasswordFieldFinder.Outcome {
            // With everything above.
            await PasswordFieldFinder(
                pointer: pointer, timing: timing,
                obstacle: { [self] in isTyping ? .typing : session.state().obstacle },
                askForClick: { [self] in
                    // Counted.
                    asks += 1
                    // The user may react.
                    onAsk()
                }, note: { [self] in notes.append($0) }
            ).find(until: .now + length)
        }
    }

    /// The field is there: no click, no wait and nothing to say.
    @Test func fieldIsThere() async {
        // Everything.
        let bench = Bench()
        // It would take forever if it waited for the field to settle.
        bench.timing.settleLength = .seconds(600)
        // The field has the keyboard.
        bench.give(.lockScreen)
        // Found.
        #expect(await bench.find() == .found(.atOnce))
        // Nothing was clicked.
        #expect(bench.pointer.clicks == 0 && bench.asks == 0 && bench.notes.isEmpty)
    }

    /// The field is gone and comes back after one click, without bothering the user.
    @Test func clickBringsItBack() async {
        // Everything.
        let bench = Bench()
        // The click helps.
        bench.pointer.onClick = { bench.give(.lockScreen) }
        // Found.
        #expect(await bench.find() == .found(.click))
        // One click, and nobody was asked.
        #expect(bench.pointer.clicks == 1 && bench.asks == 0)
        // The log says why there was one, and how it went.
        #expect(
            bench.notes == [
                "no password field after the scan: nobody has secure input", "click on the lock screen: clicked",
            ])
    }

    /// The app's click doesn't help, but the user's does.
    @Test func handBringsItBack() async {
        // Everything.
        let bench = Bench()
        // The user clicks when they're asked to.
        bench.onAsk = { bench.give(.lockScreen) }
        // Found.
        #expect(await bench.find(for: .seconds(600)) == .found(.later))
        // One click of ours, not a second one.
        #expect(bench.pointer.clicks == 1 && bench.asks == 1)
    }

    /// The field never comes back: it ends after a while, with the reason and a single click.
    @Test func fieldNeverComesBack() async {
        // Everything.
        let bench = Bench()
        // Not found.
        #expect(await bench.find() == .notFound(.fieldIsGone))
        // One click, and the user was asked once.
        #expect(bench.pointer.clicks == 1 && bench.asks == 1)
    }

    /// A field that comes back for a moment only, as after locking, doesn't count.
    @Test func momentIsNotEnough() async {
        // Everything.
        let bench = Bench()
        // Longer than any test.
        bench.timing.settleLength = .seconds(600)
        // The click brings it back.
        bench.pointer.onClick = {
            // At once.
            bench.give(.lockScreen)
            // And it goes again.
            Task {
                // After a few looks.
                try? await Task.sleep(for: .milliseconds(20))
                // Gone.
                bench.give(.nobody)
            }
        }
        // Not found.
        #expect(await bench.find() == .notFound(.fieldIsGone))
        // The user was asked after it was gone.
        #expect(bench.pointer.clicks == 1 && bench.asks == 1)
    }

    /// Nothing is clicked while another app has the keyboard or is in front of the lock screen. The user can
    /// still do it.
    @Test func neverClicksIntoOtherApps() async {
        // Both.
        let states: [(LoginSessionState, UnlockObstacle)] = [
            // A password field of some other app.
            (LoginSessionState(isLocked: true, keyboard: .otherApp), .keyboardIsTaken),
            // Something in front of the lock screen, and nobody has the keyboard.
            (LoginSessionState(isLocked: true, isLockScreenInFront: false), .notInFront),
            // The same, though the lock screen has the keyboard.
            (LoginSessionState(isLocked: true, keyboard: .lockScreen, isLockScreenInFront: false), .notInFront),
        ]
        // Each of them.
        for (state, reason) in states {
            // Everything.
            let bench = Bench()
            // Like that.
            bench.session.set(state)
            // Not found, and why.
            #expect(await bench.find() == .notFound(reason))
            // Not clicked, but asked.
            #expect(bench.pointer.clicks == 0 && bench.asks == 1)
        }
    }

    /// When there's no reason to go on, it ends at once, without a click and without asking.
    @Test func endsAtOnce() async {
        // Both.
        let states: [(LoginSessionState, UnlockObstacle)] = [
            // Unlocked.
            (LoginSessionState(isLocked: false), .unlocked),
            // Another user's session is on the display.
            (LoginSessionState(isLocked: true, isOnConsole: false, keyboard: .lockScreen), .elsewhere),
        ]
        // Each of them.
        for (state, reason) in states {
            // Everything.
            let bench = Bench()
            // Like that.
            bench.session.set(state)
            // Not found, and it didn't wait.
            #expect(await bench.find(for: .seconds(600)) == .notFound(reason))
            // Nothing happened.
            #expect(bench.pointer.clicks == 0 && bench.asks == 0)
        }
    }

    /// The Mac is unlocked another way, or the user types, while it waits: it ends at once.
    @Test func endsInTheMiddle() async {
        // Everything.
        let bench = Bench()
        // A finger on the sensor, right after the click.
        bench.pointer.onClick = { bench.session.set(LoginSessionState(isLocked: false)) }
        // Not found, and it didn't wait.
        #expect(await bench.find(for: .seconds(600)) == .notFound(.unlocked))
        // Nobody was asked.
        #expect(bench.asks == 0)
        // Another one.
        let typing = Bench()
        // The user types instead of clicking.
        typing.onAsk = { typing.isTyping = true }
        // Not found, and it didn't wait.
        #expect(await typing.find(for: .seconds(600)) == .notFound(.typing))
    }

    /// Without a place for the click, or without permission, the user is asked right away.
    @Test func asksWhenItCantClick() async {
        // Each reason.
        for answer in [LockScreenClick.noFreePlace, .notAllowed, .buttonHeld, .notWanted] {
            // Everything.
            let bench = Bench()
            // It would take forever if it waited for a click that wasn't sent.
            (bench.timing.clickLength, bench.pointer.answer) = (.seconds(600), answer)
            // The user clicks when they're asked to.
            bench.onAsk = { bench.give(.lockScreen) }
            // Found.
            #expect(await bench.find(for: .seconds(600)) == .found(.later))
            // By hand.
            #expect(bench.pointer.clicks == 0 && bench.asks == 1)
            // The log has the reason.
            #expect(bench.notes.last == "click on the lock screen: \(answer.rawValue)")
        }
    }

    /// Every reason has words of its own for the log, and only the ones about the keyboard can pass.
    @Test func reasons() {
        // All that a session can have.
        let locked = LoginSessionState(isLocked: true, keyboard: .lockScreen)
        // Nothing in the way, and the rule for typing says the same.
        #expect(locked.obstacle == nil && locked.takesPassword)
        // The ones that a click can change.
        #expect([UnlockObstacle.notInFront, .fieldIsGone, .keyboardIsTaken].allSatisfy { $0.canPass })
        // The ones that it can't.
        let final: [UnlockObstacle] = [.unlocked, .elsewhere, .typing, .calledOff, .notReady, .forbidden, .unusable]
        // None of them.
        #expect(!final.contains { $0.canPass })
        // Every combination.
        for isLocked in [true, false] {
            // Here or not.
            for isOnConsole in [true, false] {
                // In front or not.
                for isInFront in [true, false] {
                    // Whoever has the keyboard.
                    for keyboard in [LoginSessionState.Keyboard.nobody, .lockScreen, .otherApp] {
                        // One of them.
                        let state = LoginSessionState(
                            isLocked: isLocked, isOnConsole: isOnConsole, keyboard: keyboard,
                            isLockScreenInFront: isInFront)
                        // There's a reason exactly when nothing may be typed.
                        #expect((state.obstacle == nil) == state.takesPassword)
                    }
                }
            }
        }
    }
}
