// AppKit provides windows.
import AppKit

/// What has a window that goes above the lock screen: an island's panel, or a `LockScreenWindow`.
@MainActor
protocol LockLifting: AnyObject {
    /// The window's number. Another one after `replaceWindow()`.
    var liftNumber: Int { get }
    /// Where the window belongs, from the top left of the main display, as the window server measures.
    var liftFrame: CGRect { get }
    /// Gets the window ready to go up.
    /// - Parameter unseen: Whether it's clear until `reveal`.
    /// - Returns: False when it isn't on screen and has no business there now.
    func prepareToRise(unseen: Bool) -> Bool
    /// Lets a clear window be seen; does nothing to one that is.
    /// - Parameter softly: Whether it fades in.
    func reveal(softly: Bool)
    /// Puts everything into a new window at the same place, clear until `reveal`, and takes the old one off the
    /// screen.
    /// - Returns: The old window's number, and what gets rid of it once it's back from the lock screen.
    func replaceWindow() -> (number: Int, discard: @MainActor () -> Void)
}

/// Takes one window above the lock screen at the right moment, and makes sure that it's drawn where it belongs.
///
/// macOS shrinks the desktop to 90 % when the Mac locks and lets go after about 0.6 seconds. A window that's taken
/// out of the desktop's Space in that time keeps the size and the place it had right then, and nothing repairs it:
/// neither another frame nor taking it down and up again. So the window waits (`ScreenLock.settle`), waits longer if
/// it's still drawn too small, and is made anew if it got stuck all the same. After a wait it comes in softly.
///
/// Every decision is in here, with the time from `LockClock` and the places from `LockSpacing`, so tests can go
/// through a lock without one.
@MainActor
final class LockLift {
    /// How far a window is.
    enum Stage {
        /// On the desktop, or nowhere.
        case down
        /// On its way. Only `lower` may interrupt it, because it may be clear.
        case rising
        /// Above the lock screen, and seen.
        case up
    }

    /// From one look at a window to the next.
    static let lookInterval: Duration = .milliseconds(100)
    /// How often it waits for a desktop that's still moving after the usual time, as on a busy Mac.
    static let mostWaits = 15
    /// How often a window is made anew in one go.
    static let mostReplacements = 3
    /// When it's looked at once more, for whatever moves late.
    static let lastLook: Duration = .seconds(1)
    /// How far off a window may be drawn. The window server rounds to whole points.
    static let tolerance: CGFloat = 2

    /// How far the window is.
    private(set) var stage = Stage.down
    /// The way onto the lock screen.
    private let lock: ScreenLock
    /// Whose window it is.
    private weak var owner: (any LockLifting)?
    /// What's being done about it.
    private var job: Task<Void, Never>?

    /// Creates a lift.
    /// - Parameters:
    ///   - lock: The way onto the lock screen.
    ///   - owner: Whose window it is.
    init(lock: ScreenLock, owner: any LockLifting) {
        // Kept.
        self.lock = lock
        // Kept, but not alive.
        self.owner = owner
    }

    /// Takes the window up as soon as that's safe. For one that's up already it only looks whether it's still in its
    /// place, so this can be called whenever something changed: another lock, displays that woke up, another size.
    func raise() {
        // It's on its way, and asks for the time itself.
        guard stage != .rising else { return }
        // A look that's still going on is started again.
        job?.cancel()
        // Whether it can be seen up there.
        let isUp = stage == .up
        // On its way.
        if !isUp { stage = .rising }
        // Without holding anybody up.
        job = Task { @MainActor [weak self] in await self?.run(isUp: isUp) }
    }

    /// The window came on screen anew. Then it's on the desktop, wherever it was before or was going.
    func cameOnScreen() {
        // That way is over.
        job?.cancel()
        // It may have been clear.
        owner?.reveal(softly: false)
        // From the beginning.
        stage = .down
        // Up.
        raise()
    }

    /// Takes the window back to the desktop, or leaves it there if it wasn't up yet.
    /// - Parameter done: Called when it's there.
    func lower(then done: (@MainActor () -> Void)? = nil) {
        // Whatever was going on.
        job?.cancel()
        // Forgotten.
        job = nil
        // Down.
        stage = .down
        // Nobody left.
        guard let owner else { return }
        // It may have been clear.
        owner.reveal(softly: false)
        // Behind every move before; one that never went up is left alone.
        lock.lower(window: owner.liftNumber, then: done)
    }

    /// The whole way up.
    /// - Parameter isUp: Whether it's up already and only has to be looked at.
    private func run(isUp: Bool) async {
        // Whether the desktop may still be moving.
        let hasToWait = lock.timeToSettle > .zero
        // Until it's at rest.
        guard await lock.settle() else { return }
        // Unlocked in the meantime. If the Mac is locked again, it's asked for again.
        guard lock.isCovered else {
            // Still on the desktop.
            if !isUp { stage = .down }
            // Nothing to do.
            return
        }
        // One that's up is seen all the time.
        if !isUp {
            // On screen, and clear if it comes late.
            guard owner?.prepareToRise(unseen: hasToWait) == true else {
                // It isn't shown now. Once it comes on screen, it's asked for again.
                stage = .down
                // Nothing to do.
                return
            }
            // The window server hears of a new window now, not at the end of this turn. Until then it can't say where
            // the window is drawn, and that would count as right.
            CATransaction.flush()
            // A busy Mac takes longer. Without a wait the last lock is long over, and nothing is held up.
            if hasToWait { await waitForDesktop() }
            // Not wanted any more.
            guard !Task.isCancelled else { return }
        }
        // Up; not at all on this macOS, or not wanted any more.
        guard let number = owner?.liftNumber, await lock.raise(window: number), !Task.isCancelled else {
            // What's clear has to be seen all the same, unless somebody else sees to it now.
            if !Task.isCancelled { arrive(softly: false) }
            // Nothing to look at.
            return
        }
        // In its place, too.
        await place(softly: hasToWait && !isUp)
        // Once more, for whatever moves late.
        guard !Task.isCancelled, await lock.pause(for: Self.lastLook) else { return }
        // Nearly always there's nothing to do.
        await place(softly: false)
    }

    /// Waits while the desktop is still drawn smaller, but not forever.
    private func waitForDesktop() async {
        // How often.
        var waits = 0
        // At rest, or long enough.
        while waits < Self.mostWaits, await misplaced() != nil {
            // Counted.
            waits += 1
            // A moment, unless somebody changed their mind.
            guard await lock.pause(for: Self.lookInterval) else { return }
        }
        // It should never happen, so it's noted.
        if waits > 0 { Log.displays.notice("lock window waited \(waits) times more for the desktop") }
    }

    /// Makes a window that's up anew until it's drawn where it belongs, and lets it be seen.
    /// - Parameter softly: Whether it fades in.
    private func place(softly: Bool) async {
        // How many new windows it took.
        var replacements = 0
        // As long as it's wrong.
        while let drawn = await stuck(), let owner {
            // What's wrong.
            Log.displays.notice(
                "lock window is stuck at \(Self.text(drawn), privacy: .public) instead of \(Self.text(owner.liftFrame), privacy: .public), made anew \(replacements) times"
            )
            // It stays like this: a small one is better than none.
            guard replacements < Self.mostReplacements else { break }
            // Counted.
            replacements += 1
            // Clear from now on, so nothing may interrupt this.
            stage = .rising
            // Another one.
            let old = owner.replaceWindow()
            // The old one lives until the window server took it back.
            lock.lower(window: old.number, then: old.discard)
            // Longer each time, for whatever is still moving.
            guard await lock.pause(for: Self.lookInterval * replacements) else { return }
            // Up, if that's still possible at all.
            guard await lock.raise(window: owner.liftNumber) else { break }
        }
        // Not wanted any more; whoever changed their mind let it be seen.
        guard !Task.isCancelled else { return }
        // A new one has to come in as well.
        arrive(softly: softly || replacements > 0)
    }

    /// The window is up and may be seen.
    /// - Parameter softly: Whether it fades in.
    private func arrive(softly: Bool) {
        // Noted once, for the next test on a real lock.
        if stage == .rising { Log.displays.notice("lock window is up, softly \(softly)") }
        // A dark display has no use for the movement, and may hold it up.
        owner?.reveal(softly: softly && !lock.isDisplayAsleep)
        // There.
        stage = .up
    }

    /// Where the window is drawn, if that's wrong in two looks. One isn't enough: the window may just have another
    /// size that the window server doesn't know yet.
    private func stuck() async -> CGRect? {
        // Right, as nearly always.
        guard await misplaced() != nil else { return nil }
        // A moment later.
        guard await lock.pause(for: Self.lookInterval) else { return nil }
        // Still.
        return await misplaced()
    }

    /// Where the window is drawn, if that isn't where it belongs.
    private func misplaced() async -> CGRect? {
        // Its number and its place at the same moment.
        guard let owner else { return nil }
        // Where it belongs.
        let wanted = owner.liftFrame
        // Nobody can say, so nothing is wrong.
        guard let drawn = await lock.drawnFrame(of: owner.liftNumber) else { return nil }
        // Within a point or two.
        return Self.fits(drawn, wanted) ? nil : drawn
    }

    /// Whether a window is drawn where it belongs.
    /// - Parameters:
    ///   - drawn: Where it's drawn.
    ///   - wanted: Where it belongs.
    static func fits(_ drawn: CGRect, _ wanted: CGRect) -> Bool {
        // All four edges.
        abs(drawn.minX - wanted.minX) <= tolerance && abs(drawn.minY - wanted.minY) <= tolerance
            && abs(drawn.maxX - wanted.maxX) <= tolerance && abs(drawn.maxY - wanted.maxY) <= tolerance
    }

    /// A place in whole points, for the log.
    /// - Parameter frame: The place.
    private static func text(_ frame: CGRect) -> String {
        // Left, top, width and height.
        [frame.minX, frame.minY, frame.width, frame.height].map { "\(Int($0.rounded()))" }.joined(separator: " ")
    }
}

extension NSWindow {
    /// How long a window takes to come in softly.
    static let softly: TimeInterval = 0.25

    /// The window's frame, measured as the window server does.
    var liftFrame: CGRect {
        // From the top left of the main display.
        ScreenMap.flip(frame, primaryHeight: ScreenMap.primaryHeight)
    }

    /// Makes the window clear, before anything else happens to it.
    func conceal() {
        // Nothing of it can be seen.
        alphaValue = 0
        // On its way to the window server now, not at the end of this turn.
        CATransaction.flush()
    }

    /// Lets a clear window be seen; does nothing to one that is.
    /// - Parameter softly: Whether it fades in.
    func reveal(softly: Bool) {
        // It is.
        guard alphaValue < 1 else { return }
        // This ends a fade that's under way, too.
        NSAnimationContext.runAnimationGroup { context in
            // A moment, or at once.
            context.duration = softly ? Self.softly : 0
            // All of it.
            animator().alphaValue = 1
        }
    }
}
