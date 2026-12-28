// AppKit provides windows.
import AppKit
// NotchUI provides the motion system.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the lock screen's test doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A clock that only moves when a test says so.
@MainActor
private final class MadeUpClock: LockClock {
    /// Somebody who waits.
    private struct Sleeper {
        /// Until when.
        let end: Duration
        /// Wakes them up, or tells them that they were cancelled.
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// The time.
    private(set) var now: Duration = .zero
    /// How much later than asked everybody wakes up, as on a busy Mac.
    var lateness: Duration = .zero
    /// Everybody who waits.
    private var sleepers: [UUID: Sleeper] = [:]

    /// Waits until the test gets there.
    /// - Parameter length: How long at least.
    func sleep(for length: Duration) async throws {
        // To find this one again.
        let id = UUID()
        // Until then.
        let end = now + length + lateness
        // Cancelling ends it.
        try await withTaskCancellationHandler {
            // Waits.
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                // Cancelled before it began.
                if Task.isCancelled { return continuation.resume(throwing: CancellationError()) }
                // Remembered.
                sleepers[id] = Sleeper(end: end, continuation: continuation)
            }
        } onCancel: {
            // Everything here is on the main actor.
            Task { @MainActor in
                self.sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
            }
        }
    }

    /// Lets everything run that doesn't wait for the clock. It's all on the main actor, one after another, so a fixed
    /// number of turns is enough however busy the Mac is.
    func rest() async {
        // More turns than any step needs.
        for _ in 0..<100 { await Task.yield() }
    }

    /// Moves on, and wakes up everybody on the way at their time.
    /// - Parameter length: How far.
    func run(for length: Duration) async {
        // The end.
        let end = now + length
        // Whatever begins now.
        await rest()
        // The next one who wakes up before that.
        while let next = sleepers.filter({ $0.value.end <= end }).min(by: { $0.value.end < $1.value.end }) {
            // Then.
            now = max(now, next.value.end)
            // Awake.
            sleepers.removeValue(forKey: next.key)?.continuation.resume()
            // Whatever they do.
            await rest()
        }
        // There.
        now = end
        // Whatever begins now.
        await rest()
    }
}

/// A window server whose desktop shrinks after a lock as measured on a real one (issue 134): 96 % after 0.12
/// seconds, 91 % after 0.32, and at rest again after 0.64. A window that's taken out of the desktop meanwhile keeps
/// the size it had then, for good.
@MainActor
private final class MadeUpDesktop: LockSpacing {
    /// The main display.
    static let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    /// The clock.
    private let clock: MadeUpClock
    /// When the desktop began to shrink.
    private var movesSince: Duration?
    /// How much slower than usual it moves.
    var slowness = 1.0
    /// Where each window belongs, by its number.
    var places: [Int: @MainActor () -> CGRect] = [:]
    /// The windows above the lock screen.
    private(set) var raised: Set<Int> = []
    /// Every window that was moved up, in order.
    private(set) var moves: [Int] = []
    /// How small a window was when it was moved up; stays, whatever happens to it.
    private(set) var scales: [Int: Double] = [:]
    /// Whether windows can be moved up at all.
    var works = true
    /// How many new windows get stuck, whenever they're moved.
    var stuckWindows = 0
    /// Whether the Mac's own window server knows a window, for tests with real ones.
    var isKnown: @MainActor (Int) -> Bool = { _ in true }
    /// The windows that it was asked about or was to move up before it knew them.
    private(set) var strangers: Set<Int> = []

    /// Creates it.
    /// - Parameter clock: The clock.
    init(clock: MadeUpClock) {
        // Kept.
        self.clock = clock
    }

    /// The Mac is locked now.
    func shrink() {
        // From now on.
        movesSince = clock.now
    }

    /// How large the desktop is drawn now.
    var scale: Double {
        // At rest.
        guard let movesSince else { return 1 }
        // Since the lock, in seconds of a Mac with nothing else to do.
        let time = (clock.now - movesSince).timeInterval / slowness
        // Down to 90 % in the first half, and back at the end.
        return time >= 0.64 ? 1 : 1 - 0.1 * min(1, time / 0.3)
    }

    /// Whether it works, as asked.
    func availability() async -> BridgeAvailability {
        // Or the kill switch is on.
        works ? .available : .killed
    }

    /// Moves windows up with the size they have now.
    /// - Parameter windows: Their numbers.
    @discardableResult
    func raise(_ windows: [Int]) async -> Bool {
        // Not on this macOS.
        guard works else { return false }
        // Each one.
        for window in windows where !raised.contains(window) {
            // It has to know them.
            if !isKnown(window) { strangers.insert(window) }
            // One of those that get stuck.
            if stuckWindows > 0 {
                // One fewer.
                stuckWindows -= 1
                // Small.
                scales[window] = 0.9
            } else if scales[window] == nil || scales[window] == 1 {
                // As it's drawn now. One that's stuck already stays so.
                scales[window] = scale
            }
            // Up.
            raised.insert(window)
            // Remembered.
            moves.append(window)
        }
        // Up.
        return true
    }

    /// Takes windows down.
    /// - Parameter windows: Their numbers.
    func lower(_ windows: [Int]) async {
        // Down.
        raised.subtract(windows)
    }

    /// Where a window is drawn: with the desktop, or stuck above it.
    /// - Parameter window: Its number.
    func drawnFrame(of window: Int) async -> CGRect? {
        // It has to know it.
        if !isKnown(window) { strangers.insert(window) }
        // Where it belongs.
        guard let place = places[window]?() else { return nil }
        // Its own size up there, the desktop's below.
        let scale = raised.contains(window) ? scales[window] ?? 1 : self.scale
        // Around the middle of the main display.
        let middle = CGPoint(x: Self.display.midX, y: Self.display.midY)
        // Smaller, and nearer to it.
        return CGRect(
            x: middle.x + (place.minX - middle.x) * scale, y: middle.y + (place.minY - middle.y) * scale,
            width: place.width * scale, height: place.height * scale)
    }
}

/// A window without a window.
@MainActor
private final class MadeUpWindow: LockLifting {
    /// The next number.
    private static var next = 1000

    /// The desktop it's on.
    private let desktop: MadeUpDesktop
    /// Its number.
    private(set) var liftNumber = 0
    /// Where it belongs: at the top, like the island.
    var liftFrame = CGRect(x: 820, y: 0, width: 280, height: 32)
    /// Whether it's on screen when it's asked for.
    var isShown = true
    /// Whether it can be seen, not clear.
    private(set) var isSeen = true
    /// How it was let be seen after it was clear: softly or not.
    private(set) var arrivals: [Bool] = []
    /// The numbers of the windows that were given up.
    private(set) var discarded: [Int] = []

    /// Creates it.
    /// - Parameter desktop: The desktop it's on.
    init(on desktop: MadeUpDesktop) {
        // Kept.
        self.desktop = desktop
        // The first window.
        renew()
    }

    /// Another window.
    private func renew() {
        // One more.
        Self.next += 1
        // Its number.
        liftNumber = Self.next
        // The window server knows where it belongs.
        desktop.places[liftNumber] = { [weak self] in self?.liftFrame ?? .zero }
    }

    /// Ready, if it's on screen.
    func prepareToRise(unseen: Bool) -> Bool {
        // Not now.
        guard isShown else { return false }
        // Clear.
        if unseen { isSeen = false }
        // Ready.
        return true
    }

    /// Seen.
    func reveal(softly: Bool) {
        // It is.
        guard !isSeen else { return }
        // From now on.
        isSeen = true
        // Remembered.
        arrivals.append(softly)
    }

    /// Another one.
    func replaceWindow() -> (number: Int, discard: @MainActor () -> Void) {
        // The old one.
        let old = liftNumber
        // The new one.
        renew()
        // Clear.
        isSeen = false
        // Given up later.
        return (old, { [weak self] in self?.discarded.append(old) })
    }
}

/// When windows go above the lock screen, and that they're drawn where they belong there. Nothing here locks the
/// screen or shows a window above it: the clock and the window server are made up.
@MainActor
@Suite("Windows going above the lock screen")
struct LockLiftTests {
    /// A lock with everything that belongs to it.
    @MainActor
    private struct Bench {
        /// The clock.
        let clock = MadeUpClock()
        /// The window server.
        let desktop: MadeUpDesktop
        /// The session.
        let session: MemoryLoginSession
        /// The lock.
        let lock: ScreenLock
        /// Hears the lock, or nothing would be known about it.
        let follower: ChangeSubscription
        /// A window.
        let window: MadeUpWindow
        /// Its way up.
        let lift: LockLift

        /// Creates it.
        /// - Parameters:
        ///   - isLocked: Whether the Mac is locked already.
        ///   - settleLength: How long windows wait.
        init(isLocked: Bool = false, settleLength: Duration = ScreenLock.settleLength) {
            // The window server.
            desktop = MadeUpDesktop(clock: clock)
            // The session.
            session = MemoryLoginSession(LoginSessionState(isLocked: isLocked))
            // The lock.
            lock = ScreenLock(
                session: session, space: desktop, listensToSystem: false, settleLength: settleLength, clock: clock)
            // From now on.
            follower = lock.follow { _ in }
            // The window.
            window = MadeUpWindow(on: desktop)
            // Its way up.
            lift = LockLift(lock: lock, owner: window)
        }

        /// The Mac is locked: the desktop shrinks, and the window is wanted above it.
        /// - Parameter raises: Whether the window is asked for right away.
        func lockMac(raises: Bool = true) {
            // The window server.
            desktop.shrink()
            // The session.
            session.set(LoginSessionState(isLocked: true))
            // The announcement.
            lock.receive(.locked)
            // Up.
            if raises { lift.raise() }
        }

        /// The Mac is unlocked. The window stays a little longer, as the island does.
        func unlockMac() {
            // The session.
            session.set(LoginSessionState(isLocked: false))
            // The announcement.
            lock.receive(.unlocked)
        }

        /// Whether the window is up, can be seen, and is drawn where it belongs.
        func isRight() async -> Bool {
            // Up.
            guard lift.stage == .up, window.isSeen, desktop.raised == [window.liftNumber],
                let drawn = await desktop.drawnFrame(of: window.liftNumber)
            else { return false }
            // In its place.
            return LockLift.fits(drawn, window.liftFrame)
        }
    }

    /// What the made-up window server does without any waiting is the bug: a window moved up at 0.12, 0.23, 0.32,
    /// 0.43 or 0.51 seconds is stuck, one moved at once or after 0.64 isn't.
    @Test func theDesktopShrinksAsMeasured() async throws {
        // The moments of the real test, in milliseconds, and whether the window was right.
        for (moment, isRight) in [
            (0, true), (120, false), (230, false), (320, false), (430, false), (510, false), (640, true), (850, true),
            (1050, true),
        ] {
            // A lock.
            let bench = Bench()
            // The desktop shrinks.
            bench.desktop.shrink()
            // Until then.
            await bench.clock.run(for: .milliseconds(moment))
            // Moved without asking.
            await bench.desktop.raise([bench.window.liftNumber])
            // Much later.
            await bench.clock.run(for: .seconds(5))
            // Where it's drawn.
            let drawn = try #require(await bench.desktop.drawnFrame(of: bench.window.liftNumber))
            // As measured.
            #expect(LockLift.fits(drawn, bench.window.liftFrame) == isRight, "\(moment) ms")
        }
    }

    /// The window waits a second after the lock, comes in softly, and is right.
    @Test func waitsForTheDesktop() async {
        // A lock.
        let bench = Bench()
        // Locked.
        bench.lockMac()
        // Just before the time.
        await bench.clock.run(for: .milliseconds(990))
        // Still below, and nothing changed about it: it goes with the desktop.
        #expect(bench.desktop.moves.isEmpty && bench.window.isSeen && bench.lift.stage == .rising)
        // The rest.
        await bench.clock.run(for: .milliseconds(20))
        // There, softly, with the window it had.
        #expect(await bench.isRight() && bench.window.arrivals == [true] && bench.desktop.moves.count == 1)
        // Long after.
        await bench.clock.run(for: .seconds(60))
        // The same window, moved once.
        #expect(await bench.isRight() && bench.desktop.moves.count == 1 && bench.window.discarded.isEmpty)
    }

    /// On a Mac that's already locked for a while a window goes up at once and without a movement, so Face Unlock's
    /// messages and its light are as quick as ever.
    @Test func goesAtOnceLater() async {
        // A lock.
        let bench = Bench()
        // Nothing asks for the island yet.
        bench.lockMac(raises: false)
        // Face Unlock looks after three seconds at the earliest.
        await bench.clock.run(for: .seconds(3))
        // No wait.
        #expect(bench.lock.timeToSettle == .zero)
        // Now it has something to say.
        bench.lift.raise()
        // Without a moment on the clock.
        await bench.clock.rest()
        // There, and never clear.
        #expect(await bench.isRight() && bench.window.arrivals.isEmpty)
    }

    /// The app can start on a locked Mac. Nobody knows since when it's locked, so it waits as well.
    @Test func startsOnALockedMac() async {
        // Locked before anybody followed.
        let bench = Bench(isLocked: true)
        // It may have been a moment ago.
        bench.desktop.shrink()
        // Wanted.
        bench.lift.raise()
        // In the middle.
        await bench.clock.run(for: .milliseconds(500))
        // Not yet.
        #expect(bench.desktop.moves.isEmpty)
        // Then.
        await bench.clock.run(for: .milliseconds(600))
        // There.
        #expect(await bench.isRight())
    }

    /// Unlocked before the window went up: it never does, and it can be seen on the desktop all the time.
    @Test func quickUnlock() async {
        // A lock.
        let bench = Bench()
        // Locked.
        bench.lockMac()
        // For a moment.
        await bench.clock.run(for: .milliseconds(400))
        // Unlocked.
        bench.unlockMac()
        // The time comes.
        await bench.clock.run(for: .seconds(1))
        // It stayed.
        #expect(bench.desktop.moves.isEmpty && bench.window.isSeen && bench.lift.stage == .down)
        // Whether it was told.
        var isDown = false
        // The island goes back to normal.
        bench.lift.lower { isDown = true }
        // At once.
        await bench.clock.rest()
        // Told.
        #expect(isDown && bench.desktop.raised.isEmpty && bench.window.arrivals.isEmpty)
    }

    /// Locked again within the wait, or after it but before the island was put back: the time counts from the new
    /// lock.
    @Test func locksAgain() async {
        // When the second lock comes, in milliseconds after the unlock at 300.
        for pause in [100, 1200] {
            // A lock.
            let bench = Bench()
            // Locked.
            bench.lockMac()
            // For a moment.
            await bench.clock.run(for: .milliseconds(300))
            // Unlocked.
            bench.unlockMac()
            // Not for long.
            await bench.clock.run(for: .milliseconds(pause))
            // Locked again.
            bench.lockMac()
            // The first lock's second is over in both cases, the second one's isn't.
            await bench.clock.run(for: .milliseconds(950))
            // Not yet.
            #expect(bench.desktop.moves.isEmpty, "\(pause) ms")
            // Now it is.
            await bench.clock.run(for: .milliseconds(100))
            // There.
            #expect(await bench.isRight() && bench.window.arrivals == [true], "\(pause) ms")
        }
    }

    /// Locked again while the island is still up after the unlock: it stays, seen all the time. It isn't part of the
    /// desktop, so nothing shrinks it.
    @Test func locksAgainWhileUp() async {
        // A lock.
        let bench = Bench()
        // Locked.
        bench.lockMac()
        // Long enough.
        await bench.clock.run(for: .seconds(10))
        // Unlocked.
        bench.unlockMac()
        // The padlock's last movement.
        await bench.clock.run(for: .milliseconds(500))
        // Locked again.
        bench.lockMac()
        // All the way through.
        for _ in 0..<30 {
            // A little further.
            await bench.clock.run(for: .milliseconds(100))
            // Right.
            #expect(await bench.isRight())
        }
        // The one window it had.
        #expect(bench.desktop.moves.count == 1 && bench.window.discarded.isEmpty)
    }

    /// Taken down at any moment, nothing stays up, nothing stays clear, and nothing goes up later.
    @Test func comesDownAnytime() async {
        // From the lock to long after it, with a window that gets stuck twice on the way.
        for moment in stride(from: 0, through: 3000, by: 100) {
            // A lock.
            let bench = Bench()
            // Made anew twice.
            bench.desktop.stuckWindows = 2
            // Locked.
            bench.lockMac()
            // Until then.
            await bench.clock.run(for: .milliseconds(moment))
            // Whether it was told.
            var isDown = false
            // Down.
            bench.lift.lower { isDown = true }
            // At once.
            await bench.clock.rest()
            // Down.
            #expect(isDown && bench.desktop.raised.isEmpty && bench.window.isSeen, "\(moment) ms")
            // How often something went up.
            let moves = bench.desktop.moves.count
            // Much later.
            await bench.clock.run(for: .seconds(10))
            // Nothing more.
            #expect(bench.desktop.moves.count == moves && bench.lift.stage == .down, "\(moment) ms")
        }
    }

    /// On a busy Mac the desktop can take twice as long. The window sees that it's still drawn too small and waits.
    @Test func waitsLongerForASlowDesktop() async {
        // A lock.
        let bench = Bench()
        // At rest after 1.6 seconds.
        bench.desktop.slowness = 2.5
        // Locked.
        bench.lockMac()
        // After the usual time.
        await bench.clock.run(for: .milliseconds(1500))
        // It still waits, clear, below.
        #expect(bench.desktop.moves.isEmpty && !bench.window.isSeen)
        // Then.
        await bench.clock.run(for: .milliseconds(300))
        // Right at the first try.
        #expect(await bench.isRight() && bench.window.discarded.isEmpty)
    }

    /// A Mac so busy that everything comes late still ends with a window in its place.
    @Test func everythingComesLate() async {
        // How late, in milliseconds, and how slow.
        for (lateness, slowness) in [(70, 1.0), (300, 1.0), (300, 3.0), (900, 5.0)] {
            // A lock.
            let bench = Bench()
            // Later than asked.
            bench.clock.lateness = .milliseconds(lateness)
            // Slower.
            bench.desktop.slowness = slowness
            // Locked.
            bench.lockMac()
            // Long enough.
            await bench.clock.run(for: .seconds(15))
            // Right.
            #expect(await bench.isRight(), "\(lateness) ms late, \(slowness) times slower")
        }
    }

    /// A window that's stuck all the same is made anew, and nobody sees it before it's right.
    @Test func makesStuckWindowsAnew() async {
        // A lock.
        let bench = Bench()
        // The first two get stuck.
        bench.desktop.stuckWindows = 2
        // The window it begins with.
        let first = bench.window.liftNumber
        // Locked.
        bench.lockMac()
        // All the way through.
        for _ in 0..<100 {
            // A little further.
            await bench.clock.run(for: .milliseconds(25))
            // Up there it's either clear or right.
            if bench.desktop.raised.contains(bench.window.liftNumber), bench.window.isSeen {
                // Right.
                #expect(await bench.isRight())
            }
        }
        // The third one is.
        #expect(await bench.isRight() && bench.desktop.moves.count == 3)
        // The others are gone, the first one first, and it came in once.
        #expect(bench.window.discarded.count == 2 && bench.window.discarded.first == first)
        // Softly.
        #expect(bench.window.arrivals == [true])
    }

    /// Without the wait the window gets stuck as in build 969, and the look at it repairs that alone.
    @Test func looksRepairWhatTheWaitMisses() async {
        // Without a wait.
        let bench = Bench(settleLength: .zero)
        // The lock is announced late.
        bench.lockMac(raises: false)
        // In the middle of it.
        await bench.clock.run(for: .milliseconds(370))
        // Up at once.
        bench.lift.raise()
        // Right then.
        await bench.clock.rest()
        // Stuck.
        #expect(await !bench.isRight() && bench.desktop.moves.count == 1)
        // A few seconds later.
        await bench.clock.run(for: .seconds(4))
        // Repaired.
        #expect(await bench.isRight() && !bench.window.discarded.isEmpty)
    }

    /// If no window is ever right, the last one stays: a small one is better than none, and it ends at some point.
    @Test func givesUpInTheEnd() async {
        // A lock.
        let bench = Bench()
        // All of them.
        bench.desktop.stuckWindows = 1000
        // Locked.
        bench.lockMac()
        // Long enough.
        await bench.clock.run(for: .seconds(30))
        // One is up and can be seen.
        #expect(bench.lift.stage == .up && bench.window.isSeen && bench.desktop.raised == [bench.window.liftNumber])
        // How many it took.
        let moves = bench.desktop.moves.count
        // The first, and three new ones for each of the two looks.
        #expect(moves == 1 + 2 * LockLift.mostReplacements)
        // Much later.
        await bench.clock.run(for: .seconds(600))
        // Nothing more happens by itself.
        #expect(bench.desktop.moves.count == moves)
        // The displays wake up, and windows aren't stuck any more.
        bench.desktop.stuckWindows = 0
        // It's looked at again.
        bench.lift.raise()
        // A moment later.
        await bench.clock.run(for: .seconds(3))
        // Repaired.
        #expect(await bench.isRight())
    }

    /// The display goes dark right after the lock. The window goes up meanwhile, without a movement that the dark
    /// display could hold up, and it's looked at again when the display wakes up.
    @Test func displayGoesDark() async {
        // A lock.
        let bench = Bench()
        // Locked.
        bench.lockMac()
        // Dark, as with a closed lid.
        bench.lock.receive(.displaysSlept)
        // Long enough.
        await bench.clock.run(for: .seconds(5))
        // Up, and seen at once.
        #expect(await bench.isRight() && bench.window.arrivals == [false])
        // The coordinator hears about it and asks again.
        bench.lock.receive(.displaysWoke)
        // The same as in `DisplayCoordinator.updateLock`.
        bench.lift.raise()
        // At once.
        await bench.clock.rest()
        // Still there, never clear.
        #expect(await bench.isRight() && bench.desktop.moves.count == 1)
    }

    /// The screen saver often comes right before the lock, so the wait begins with it and starts again with the lock.
    @Test func saverThenLock() async {
        // A Mac.
        let bench = Bench()
        // The screen saver.
        bench.lock.receive(.saverStarted)
        // The island is wanted there.
        bench.lift.raise()
        // A moment later.
        await bench.clock.run(for: .milliseconds(900))
        // Not yet.
        #expect(bench.desktop.moves.isEmpty)
        // It locks.
        bench.lockMac()
        // The saver's second is over.
        await bench.clock.run(for: .milliseconds(500))
        // Not yet.
        #expect(bench.desktop.moves.isEmpty)
        // The lock's too.
        await bench.clock.run(for: .milliseconds(600))
        // There.
        #expect(await bench.isRight())
        // A screen saver without a lock.
        let other = Bench()
        // It begins.
        other.lock.receive(.saverStarted)
        // Wanted.
        other.lift.raise()
        // Long enough.
        await other.clock.run(for: .milliseconds(1100))
        // There.
        #expect(await other.isRight())
    }

    /// Several displays: each has a window of its own, and one that comes while the Mac is locked goes up at once.
    @Test func severalDisplays() async throws {
        // A lock.
        let bench = Bench()
        // The second display is left of the main one.
        let second = MadeUpWindow(on: bench.desktop)
        // There.
        second.liftFrame = CGRect(x: -896, y: 98, width: 280, height: 38)
        // Its way up.
        let secondLift = LockLift(lock: bench.lock, owner: second)
        // Locked.
        bench.lockMac()
        // Both.
        secondLift.raise()
        // Long enough.
        await bench.clock.run(for: .milliseconds(1100))
        // A third display comes.
        let third = MadeUpWindow(on: bench.desktop)
        // Right of it.
        third.liftFrame = CGRect(x: 2700, y: 0, width: 280, height: 32)
        // Its way up.
        let thirdLift = LockLift(lock: bench.lock, owner: third)
        // Its island isn't on screen yet.
        third.isShown = false
        // Asked for.
        thirdLift.raise()
        // Nothing to show.
        await bench.clock.rest()
        // Not up.
        #expect(thirdLift.stage == .down && bench.desktop.raised.count == 2)
        // It comes on screen.
        third.isShown = true
        // Told.
        thirdLift.cameOnScreen()
        // At once.
        await bench.clock.rest()
        // All three.
        for (window, lift) in [(bench.window, bench.lift), (second, secondLift), (third, thirdLift)] {
            // Up and seen.
            #expect(lift.stage == .up && window.isSeen && bench.desktop.raised.contains(window.liftNumber))
            // In its place.
            let drawn = try #require(await bench.desktop.drawnFrame(of: window.liftNumber))
            // On its display.
            #expect(LockLift.fits(drawn, window.liftFrame))
        }
        // The second display goes.
        secondLift.lower()
        // At once.
        await bench.clock.rest()
        // The others stay.
        #expect(bench.desktop.raised == [bench.window.liftNumber, third.liftNumber])
    }

    /// An island that comes on screen in the middle of the way up is on the desktop again. It begins anew, and isn't
    /// left clear.
    @Test func comesOnScreenOnTheWay() async {
        // At moments around the end of the wait, with a window that gets stuck once.
        for moment in stride(from: 900, through: 1500, by: 25) {
            // A lock.
            let bench = Bench()
            // Made anew once.
            bench.desktop.stuckWindows = 1
            // Locked.
            bench.lockMac()
            // Until then.
            await bench.clock.run(for: .milliseconds(moment))
            // Off and on again.
            await bench.desktop.lower([bench.window.liftNumber])
            // Told.
            bench.lift.cameOnScreen()
            // Long enough.
            await bench.clock.run(for: .seconds(5))
            // Right.
            #expect(await bench.isRight(), "\(moment) ms")
        }
    }

    /// Another size while it's up: the window server may know it a moment later, and that isn't a stuck window.
    @Test func anotherSizeIsNotStuck() async {
        // A lock.
        let bench = Bench()
        // Locked.
        bench.lockMac()
        // Long enough.
        await bench.clock.run(for: .seconds(5))
        // Where the window server still has it.
        let old = bench.window.liftFrame
        // For now.
        bench.desktop.places[bench.window.liftNumber] = { old }
        // Room for a sentence.
        bench.window.liftFrame = CGRect(x: 780, y: 0, width: 360, height: 60)
        // Told, as in `frameWillChange`.
        bench.lift.raise()
        // The first look.
        await bench.clock.run(for: .milliseconds(50))
        // Now it knows.
        bench.desktop.places[bench.window.liftNumber] = { [window = bench.window] in window.liftFrame }
        // The second.
        await bench.clock.run(for: .seconds(2))
        // The same window, seen all the time.
        #expect(await bench.isRight() && bench.window.discarded.isEmpty && bench.window.arrivals == [true])
    }

    /// Where windows can't go above the lock screen, nothing stays clear and nothing is tried again and again.
    @Test func worksWithoutTheSpace() async {
        // A lock.
        let bench = Bench()
        // The kill switch.
        bench.desktop.works = false
        // Locked.
        bench.lockMac()
        // Long enough.
        await bench.clock.run(for: .seconds(10))
        // On the desktop, behind the lock screen, as before.
        #expect(bench.desktop.moves.isEmpty && bench.window.isSeen && bench.window.discarded.isEmpty)
    }

    /// A real window of the widgets isn't on screen before its time, and a stuck one is made anew with its content
    /// and everything that keeps it private.
    @Test func widgetWindowIsMadeAnew() async throws {
        // A lock.
        let bench = Bench()
        // Private settings: left out of captures.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // As the user wants it.
        settings[BehaviorSettings.capturePrivacy] = .hiddenFromCaptures
        // Far off every screen, so nobody sees it.
        let frame = CGRect(x: -9000, y: -9000, width: 200, height: 50)
        // A window without buttons.
        let window = LockScreenWindow(
            frame: frame, takesClicks: false, screenLock: bench.lock, settings: settings,
            content: AnyView(Color.clear))
        // The panel it begins with.
        let first = window.window
        // What's in it.
        let content = try #require(first.contentView)
        // The Mac is locked.
        bench.lockMac(raises: false)
        // The window is wanted.
        window.showAboveLock()
        // In the middle.
        await bench.clock.run(for: .milliseconds(500))
        // Not on screen yet.
        #expect(!first.isVisible && bench.desktop.moves.isEmpty)
        // The first one gets stuck.
        bench.desktop.stuckWindows = 1
        // The window server knows every window of this test.
        bench.desktop.places[first.windowNumber] = { frame }
        // Long enough.
        await bench.clock.run(for: .seconds(3))
        // Another panel.
        let second = window.window
        // With the same content, at the same place, and as private.
        #expect(second !== first && second.contentView === content && second.frame == frame)
        // No clicks, no captures, on every desktop.
        #expect(
            second.ignoresMouseEvents && second.sharingType == .none
                && second.collectionBehavior == first.collectionBehavior && !second.canBecomeKey)
        // On screen, and up alone.
        #expect(second.isVisible && bench.desktop.raised == [second.windowNumber])
        // The old one is empty and gone.
        #expect(!first.isVisible && first.contentView !== content)
        // Closed.
        window.close()
        // At once.
        await bench.clock.rest()
        // Nothing is left.
        #expect(bench.desktop.raised.isEmpty && !second.isVisible)
        // One that's closed before its time never comes.
        let early = LockScreenWindow(
            frame: frame, takesClicks: true, screenLock: bench.lock, settings: settings, content: AnyView(EmptyView()))
        // The next lock.
        bench.unlockMac()
        // Right away.
        bench.lockMac(raises: false)
        // Wanted.
        early.showAboveLock()
        // Not for long.
        await bench.clock.run(for: .milliseconds(300))
        // Closed.
        early.close()
        // Long enough.
        await bench.clock.run(for: .seconds(3))
        // Never seen.
        #expect(!early.window.isVisible && bench.desktop.raised.isEmpty)
    }

    /// A window that has just come on screen is known to the Mac's window server before anything is asked about it.
    /// Otherwise nobody could say whether the desktop is still small, and it would go up at once.
    @Test func newWindowsAreKnown() async throws {
        // A lock.
        let bench = Bench()
        // The real one is asked.
        bench.desktop.isKnown = { number in
            // An empty list is nil or has nothing in it.
            (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [Any])?.isEmpty == false
        }
        // A window far off every screen.
        let window = LockScreenWindow(
            frame: CGRect(x: -9000, y: -9000, width: 200, height: 50), takesClicks: false, screenLock: bench.lock,
            settings: SettingsStore(defaults: try makeTestDefaults()), content: AnyView(Color.clear))
        // The Mac is locked.
        bench.lockMac(raises: false)
        // The window is wanted.
        window.showAboveLock()
        // Long enough.
        await bench.clock.run(for: .seconds(3))
        // Up, and never a stranger.
        #expect(bench.desktop.raised == [window.window.windowNumber] && bench.desktop.strangers.isEmpty)
        // Closed.
        window.close()
        // At once.
        await bench.clock.rest()
        // Nothing is left.
        #expect(bench.desktop.raised.isEmpty)
        // Without a wait, as for Face Unlock's light.
        let late = LockScreenWindow(
            frame: CGRect(x: -9000, y: -9000, width: 200, height: 50), takesClicks: false, screenLock: bench.lock,
            settings: SettingsStore(defaults: try makeTestDefaults()), content: AnyView(Color.clear))
        // Wanted long after the lock.
        late.showAboveLock()
        // At once.
        await bench.clock.rest()
        // The same.
        #expect(bench.desktop.raised == [late.window.windowNumber] && bench.desktop.strangers.isEmpty)
        // Closed.
        late.close()
        // Before the test is over.
        await bench.clock.rest()
    }

    /// The island's own panel: private things are put away at once, the window goes up later, and a stuck one is made
    /// anew with the island in it.
    @Test func islandPanelIsMadeAnew() async throws {
        // A lock.
        let bench = Bench()
        // An island.
        let fixture = try IslandFixture()
        // Its window.
        let controller = NotchPanelController(
            island: fixture.island,
            services: IslandServices(
                settings: fixture.settings, motion: MotionSystem(readSystemReduceMotion: { false }),
                tabs: TabRegistry(), buttons: HeaderButtonRegistry(), status: StatusRegistry(),
                screenLock: bench.lock, actions: IslandActions(openSettings: { _ in })))
        // Left out of captures.
        controller.applyWindowOptions(capturePrivacy: .hiddenFromCaptures, hideInMissionControl: true)
        // The panel it begins with.
        let first = controller.panel
        // Far off every screen, so nobody sees it.
        first.setFrame(CGRect(x: -9000, y: -9000, width: 280, height: 32), display: false)
        // On screen, as far as the window server is concerned.
        first.orderFrontRegardless()
        // Where it belongs.
        let place = first.frame
        // What's in it.
        let content = try #require(first.contentView)
        // The window server knows it.
        bench.desktop.places[first.windowNumber] = { place }
        // It gets stuck.
        bench.desktop.stuckWindows = 1
        // The Mac is locked.
        bench.lockMac(raises: false)
        // The coordinator puts the island up.
        controller.setRaised(true)
        // Private things are away at once, and clicks go to the login window.
        #expect(controller.isRaised && fixture.island.isLocked && first.ignoresMouseEvents)
        // Before the time.
        await bench.clock.run(for: .milliseconds(900))
        // Still the old one, on the desktop.
        #expect(controller.panel === first && bench.desktop.moves.isEmpty)
        // Said again, as for every event.
        controller.setRaised(true)
        // Long enough.
        await bench.clock.run(for: .seconds(3))
        // Another panel.
        let second = controller.panel
        // With the island in it, at the same place.
        #expect(second !== first && second.contentView === content && second.frame == place)
        // No clicks, no captures, no keyboard.
        #expect(
            second.ignoresMouseEvents && second.sharingType == .none
                && second.collectionBehavior == first.collectionBehavior && !second.canBecomeKey)
        // On screen, and up alone.
        #expect(second.isVisible && bench.desktop.raised == [second.windowNumber] && !first.isVisible)
        // Unlocked.
        controller.setRaised(false)
        // At once.
        await bench.clock.rest()
        // Back on the desktop, and usable.
        #expect(bench.desktop.raised.isEmpty && !second.ignoresMouseEvents && !fixture.island.isLocked)
        // Seen, not clear.
        #expect(second.alphaValue == 1)
        // Typing in the new one keeps the island open, too.
        #expect(second.onKeyPress != nil && second.onBecomeKey != nil && second.onResignKey != nil)
        // Done.
        controller.tearDown()
    }
}
