// SystemBridge provides the lock screen's test doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The screen saver on a locked Mac, with macOS's announcements in the order they really come in. Nothing here locks
/// the screen or starts a screen saver.
@MainActor
@Suite("Screen saver on a locked Mac")
struct ScreenSaverTests {
    /// A lock state with its doubles, and what a follower heard.
    @MainActor
    private final class Bench {
        /// The clock.
        let clock = MadeUpClock()
        /// The session.
        let session = MemoryLoginSession()
        /// The state.
        let lock: ScreenLock
        /// What was heard so far.
        private(set) var heard: [ScreenLockEvent] = []
        /// Keeps the follower.
        private var follower: ChangeSubscription?

        /// Creates it.
        init() {
            // On a clock that only moves when a test says so.
            lock = ScreenLock(session: session, space: MemoryLockSpace(), listensToSystem: false, clock: clock)
            // From now on.
            follower = lock.follow { [weak self] in self?.heard.append($0) }
        }

        /// Locks or unlocks the made-up Mac.
        /// - Parameter locked: Which of the two.
        func set(locked: Bool) {
            // The window server first.
            session.set(LoginSessionState(isLocked: locked))
            // Then the announcement.
            lock.receive(locked ? .locked : .unlocked)
        }

        /// The screen saver starts and locks the Mac, as macOS 26 does it.
        func lockBySaver() async {
            // The saver.
            lock.receive(.saverStarted)
            // A quarter of a second.
            await clock.run(for: .milliseconds(250))
            // The lock.
            set(locked: true)
            // It stays like that for a while.
            await clock.run(for: .seconds(300))
        }
    }

    /// The order in macOS 26's log: the saver, the lock, the password field after a key press, the field going at the
    /// unlock, the unlock, and only now the end of the saver. It can also end just before the unlock is announced.
    @Test(arguments: [false, true]) func fieldEndsTheSaver(endsFirst: Bool) async {
        // A Mac.
        let bench = Bench()
        // Locked by the saver.
        await bench.lockBySaver()
        // It covers the lock screen.
        #expect(bench.lock.isSaverOn && bench.lock.isLocked)
        // Somebody presses a key, and the field comes up.
        bench.lock.receive(fieldShown: true)
        // The saver is gone, and the Mac is as locked as before.
        #expect(!bench.lock.isSaverOn && bench.lock.isLocked && bench.lock.isCovered)
        // Said once more, as every announcement can be.
        bench.lock.receive(fieldShown: true)
        // The password.
        await bench.clock.run(for: .seconds(5))
        // The field goes first.
        bench.lock.receive(fieldShown: false)
        // The longest time that was measured in 72 unlocks.
        await bench.clock.run(for: .milliseconds(379))
        // The saver ends before the unlock is announced.
        if endsFirst { bench.lock.receive(.saverStopped) }
        // Unlocked.
        bench.set(locked: false)
        // Or after it.
        if !endsFirst { bench.lock.receive(.saverStopped) }
        // Much later.
        await bench.clock.run(for: .seconds(5))
        // Everything once, and the saver never came back in between.
        #expect(bench.heard == [.saverStarted, .locked, .saverStopped, .unlocked])
        // Nothing covers the desktop.
        #expect(!bench.lock.isCovered)
    }

    /// After half a minute without a password macOS puts the field away and goes back to the saver. It says nothing
    /// but that the field is gone.
    @Test func saverComesBack() async {
        // A Mac.
        let bench = Bench()
        // Locked by the saver.
        await bench.lockBySaver()
        // Twice.
        for _ in 0..<2 {
            // Somebody moves the pointer.
            bench.lock.receive(fieldShown: true)
            // And goes away.
            await bench.clock.run(for: .seconds(30))
            // The field goes.
            bench.lock.receive(fieldShown: false)
            // It may still be an unlock.
            #expect(!bench.lock.isSaverOn)
            // It isn't.
            await bench.clock.run(for: ScreenLock.returnLength)
            // The saver covers everything again, and nothing on the desktop moves for it.
            #expect(bench.lock.isSaverOn && bench.lock.timeToSettle == .zero)
        }
        // Each change once.
        #expect(
            bench.heard == [.saverStarted, .locked, .saverStopped, .saverStarted, .saverStopped, .saverStarted])
        // A finger on the sensor: the field was never there, but macOS says that it went.
        bench.lock.receive(fieldShown: false)
        // Unlocked.
        bench.set(locked: false)
        // The saver ends.
        bench.lock.receive(.saverStopped)
        // Nothing is left of it.
        #expect(!bench.lock.isCovered && bench.heard.suffix(2) == [.unlocked, .saverStopped])
    }

    /// A field that's back within the half second was never gone.
    @Test func fieldFlickers() async {
        // A Mac.
        let bench = Bench()
        // Locked by the saver.
        await bench.lockBySaver()
        // The field.
        bench.lock.receive(fieldShown: true)
        // Gone.
        bench.lock.receive(fieldShown: false)
        // A moment.
        await bench.clock.run(for: .milliseconds(400))
        // Back.
        bench.lock.receive(fieldShown: true)
        // Long after the half second.
        await bench.clock.run(for: .seconds(5))
        // Nothing happened in between.
        #expect(!bench.lock.isSaverOn && bench.heard == [.saverStarted, .locked, .saverStopped])
    }

    /// After ⌃⌘Q there's no saver, so the field coming and going changes nothing.
    @Test func fieldWithoutASaver() async {
        // A Mac.
        let bench = Bench()
        // Locked by hand.
        bench.set(locked: true)
        // The field is there right away.
        bench.lock.receive(fieldShown: true)
        // Half a minute without a key.
        await bench.clock.run(for: .seconds(30))
        // It goes.
        bench.lock.receive(fieldShown: false)
        // Long enough.
        await bench.clock.run(for: .seconds(5))
        // Only the lock was heard.
        #expect(bench.heard == [.locked] && !bench.lock.isSaverOn)
    }

    /// Any program can say that the field is there. On a Mac that isn't locked it means nothing, even if the same
    /// program says that the Mac is locked: the window server is asked.
    @Test func falseFieldsDontCount() async {
        // A Mac.
        let bench = Bench()
        // A saver that didn't lock it.
        bench.lock.receive(.saverStarted)
        // Some program says so.
        bench.lock.receive(fieldShown: true)
        // The saver still covers the desktop.
        #expect(bench.lock.isSaverOn && bench.lock.isCovered)
        // And that the Mac is locked.
        bench.lock.receive(.locked)
        // Both.
        bench.lock.receive(fieldShown: true)
        // Not believed.
        #expect(bench.lock.isSaverOn && bench.heard == [.saverStarted, .locked])
        // The field is gone, it says.
        bench.lock.receive(fieldShown: false)
        // The saver really ends.
        bench.lock.receive(.saverStopped)
        // Long enough for the saver to come back, if anybody believed that.
        await bench.clock.run(for: .seconds(5))
        // It doesn't.
        #expect(!bench.lock.isSaverOn)
    }

    /// Older versions of macOS may end the saver when somebody presses a key, and may say nothing about the field.
    @Test func otherOrders() async {
        // Without a word about the field.
        let silent = Bench()
        // Locked by the saver.
        await silent.lockBySaver()
        // A key.
        silent.lock.receive(.saverStopped)
        // Unlocked.
        silent.set(locked: false)
        // As it always was.
        #expect(silent.heard == [.saverStarted, .locked, .saverStopped, .unlocked])
        // With the field before or after the saver's end.
        for fieldFirst in [true, false] {
            // Another Mac.
            let bench = Bench()
            // Locked by the saver.
            await bench.lockBySaver()
            // The field.
            if fieldFirst { bench.lock.receive(fieldShown: true) }
            // The end.
            bench.lock.receive(.saverStopped)
            // Or now.
            if !fieldFirst { bench.lock.receive(fieldShown: true) }
            // Nobody comes, and the field goes.
            bench.lock.receive(fieldShown: false)
            // Long enough.
            await bench.clock.run(for: .seconds(5))
            // The saver has really ended, so it isn't back before macOS says so.
            #expect(bench.heard == [.saverStarted, .locked, .saverStopped], "field first \(fieldFirst)")
            // Now it does.
            bench.lock.receive(.saverStarted)
            // On.
            #expect(bench.lock.isSaverOn)
        }
    }

    /// Nobody listens any more: a saver that was about to come back doesn't.
    @Test func nobodyListens() async {
        // Its own clock.
        let clock = MadeUpClock()
        // Locked for real.
        let session = MemoryLoginSession(LoginSessionState(isLocked: true))
        // The state.
        let lock = ScreenLock(session: session, space: MemoryLockSpace(), listensToSystem: false, clock: clock)
        // Somebody follows.
        let follower = lock.follow { _ in }
        // The saver.
        lock.receive(.saverStarted)
        // The field.
        lock.receive(fieldShown: true)
        // Gone.
        lock.receive(fieldShown: false)
        // Nobody follows.
        follower.cancel()
        // Long enough.
        await clock.run(for: .seconds(5))
        // Nothing is known about it.
        #expect(!lock.isSaverOn)
    }
}
