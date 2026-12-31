// AppKit provides the workspace's display notifications.
import AppKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge reads the login session.
import SystemBridge

/// Something that happened to the screen.
public enum ScreenLockEvent: Sendable, Equatable, CaseIterable {
    /// The screen was locked.
    case locked
    /// The screen was unlocked.
    case unlocked
    /// The screen saver began.
    case saverStarted
    /// The screen saver ended.
    case saverStopped
    /// The displays went to sleep.
    case displaysSlept
    /// The displays woke up.
    case displaysWoke
}

/// Whether the screen is locked, shows the screen saver or is asleep.
///
/// One object for the whole app, so the island and the features agree. The system announces all of it;
/// nothing is polled. Any program can post those announcements, so an "unlocked" one counts only once
/// the window server says the same: until then everything that's careful on a locked screen stays careful.
@MainActor
@Observable
public final class ScreenLock {
    /// How often the window server is asked whether it agrees with an announcement.
    private static let checks = 20
    /// How long after a lock no window goes above the lock screen. macOS shrinks the desktop to 90 % when the Mac
    /// locks and lets go after about 0.6 seconds; a window that's taken out of it meanwhile stays small for good.
    public static let settleLength: Duration = .seconds(1)
    /// How long after the password field went the screen saver counts as back. The field goes first at an unlock, too,
    /// and in 72 of them macOS said 0.03 to 0.38 seconds later that the Mac is unlocked.
    public static let returnLength: Duration = .milliseconds(500)

    /// Whether the screen is locked.
    public private(set) var isLocked = false
    /// Whether the screen saver covers the screen. Behind the password field it doesn't, though macOS 26 counts it as
    /// running until the Mac is unlocked.
    public private(set) var isSaverOn = false
    /// Whether the displays are asleep.
    public private(set) var isDisplayAsleep = false
    /// Whether some feature wants the island on the lock screen right now.
    public private(set) var wantsIsland = false

    /// Whether ordinary windows are covered by the lock screen or the screen saver.
    public var isCovered: Bool {
        // Either one covers them.
        isLocked || isSaverOn
    }

    /// Who follows, in the order they came. The islands come first: they have to be safe to show before a
    /// feature puts anything on them.
    @ObservationIgnored private var followers: [(id: UUID, onEvent: @MainActor (ScreenLockEvent) -> Void)] = []
    /// Who wants the island on the lock screen.
    @ObservationIgnored private var islandRequests: Set<UUID> = []
    /// Tells the display coordinator that `wantsIsland` changed.
    @ObservationIgnored var onIslandRequest: (@MainActor () -> Void)?
    /// Reads the login session.
    @ObservationIgnored private let session: any LoginSessionReading
    /// Shows windows above the lock screen.
    @ObservationIgnored private let space: any LockSpacing
    /// The window moves so far; the next one waits for them, so a window never ends up where the move
    /// before the last one put it.
    @ObservationIgnored private var moves: Task<Void, Never>?
    /// Tells how long ago the Mac was locked.
    @ObservationIgnored private let clock: any LockClock
    /// How long no window goes up after a lock.
    @ObservationIgnored private let settleLength: Duration
    /// When the desktop is at rest again, on that clock; nil before the first lock.
    @ObservationIgnored private var settlesAt: Duration?
    /// Whether macOS counts the screen saver as running, behind the password field as well.
    @ObservationIgnored private var isSaverRunning = false
    /// Waits, once the password field went, whether that was an unlock or the screen saver is back.
    @ObservationIgnored private var saverReturn: Task<Void, Never>?
    /// How long it waits.
    @ObservationIgnored private let returnLength: Duration
    /// The time between two checks.
    @ObservationIgnored private let checkInterval: Duration
    /// Hears the system's announcements, while someone follows.
    @ObservationIgnored private var listener: ScreenLockListener?
    /// Whether the real announcements are heard; tests send their own.
    @ObservationIgnored private let listensToSystem: Bool
    /// Whether the displays are asleep, asked when the listening begins.
    @ObservationIgnored private let isAsleep: @MainActor () -> Bool
    /// Asks the window server whether an announcement was true.
    @ObservationIgnored private var check: Task<Void, Never>?

    /// Creates a state.
    /// - Parameters:
    ///   - session: Reads the login session.
    ///   - space: Shows windows above the lock screen.
    ///   - listensToSystem: Whether the system's announcements are heard.
    ///   - checkInterval: The time between two checks.
    ///   - settleLength: How long no window goes above the lock screen after a lock.
    ///   - returnLength: How long after the password field went the screen saver counts as back.
    ///   - clock: Tells how long ago that was; nil takes the Mac's.
    ///   - isAsleep: Whether the displays are asleep; nil asks the real ones, if the system is heard at all.
    public init(
        session: any LoginSessionReading = LoginSessionBridge(), space: any LockSpacing = LockSpaceBridge.shared,
        listensToSystem: Bool = true, checkInterval: Duration = .milliseconds(100),
        settleLength: Duration = ScreenLock.settleLength, returnLength: Duration = ScreenLock.returnLength,
        clock: (any LockClock)? = nil, isAsleep: (@MainActor () -> Bool)? = nil
    ) {
        // The session.
        self.session = session
        // The windows.
        self.space = space
        // The announcements.
        self.listensToSystem = listensToSystem
        // The pace.
        self.checkInterval = checkInterval
        // The wait.
        self.settleLength = settleLength
        // The other wait.
        self.returnLength = returnLength
        // The time.
        self.clock = clock ?? SystemLockClock()
        // The displays: the one with the menu bar stands for all of them.
        self.isAsleep = isAsleep ?? { listensToSystem && CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    }

    /// A state that knows nothing of the real screen, for tests and for features that run without the app.
    public static func inert() -> ScreenLock {
        // An unlocked session, no window server, no announcements and nothing to wait for.
        ScreenLock(
            session: MemoryLoginSession(), space: MemoryLockSpace(), listensToSystem: false, settleLength: .zero)
    }

    /// Hears everything that happens to the screen until the subscription is cancelled.
    /// - Parameter onEvent: Called after the state changed.
    /// - Returns: The subscription; own it in the feature's ledger.
    public func follow(_ onEvent: @escaping @MainActor (ScreenLockEvent) -> Void) -> ChangeSubscription {
        // A unique ID for this follower.
        let id = UUID()
        // The first one starts the listener.
        if followers.isEmpty { listen() }
        // Remember it.
        followers.append((id, onEvent))
        // Cancelling removes exactly this one.
        return ChangeSubscription { [weak self] in
            // Gone.
            self?.followers.removeAll { $0.id == id }
            // The last one stops the listener.
            if self?.followers.isEmpty == true { self?.stopListening() }
        }
    }

    /// Asks for the island on the lock screen (and over the screen saver) until the subscription is
    /// cancelled. It shows only what's meant for a locked screen there, and takes no clicks.
    /// - Returns: The subscription; own it in the feature's ledger.
    public func requestIsland() -> ChangeSubscription {
        // A unique ID for this request.
        let id = UUID()
        // Remembered.
        islandRequests.insert(id)
        // Told.
        updateRequest()
        // Cancelling removes exactly this one.
        return ChangeSubscription { [weak self] in
            // Gone.
            self?.islandRequests.remove(id)
            // Told.
            self?.updateRequest()
        }
    }

    /// Whether windows can be shown above the lock screen on this Mac, and if not, why.
    public func spaceAvailability() async -> BridgeAvailability {
        // As the bridge says.
        await space.availability()
    }

    /// How long it takes until windows go above the lock screen; zero when they go at once. What moves in one of
    /// them waits for as long, or nobody sees it.
    public var timeToSettle: Duration {
        // Not locked since the app started, or long ago.
        max(.zero, (settlesAt ?? .zero) - clock.now)
    }

    /// Waits until the desktop is at rest. A lock in the meantime starts the wait again.
    /// - Returns: False when whoever waits was cancelled.
    func settle() async -> Bool {
        // As long as there's something to wait for.
        while timeToSettle > .zero {
            // The rest of it; a cancelled wait ends at once.
            do { try await clock.sleep(for: timeToSettle) } catch { return false }
        }
        // Nobody changed their mind.
        return !Task.isCancelled
    }

    /// Waits a moment, on the same clock.
    /// - Parameter length: How long.
    /// - Returns: False when whoever waits was cancelled.
    func pause(for length: Duration) async -> Bool {
        // A cancelled wait ends at once.
        do { try await clock.sleep(for: length) } catch { return false }
        // Nobody changed their mind.
        return !Task.isCancelled
    }

    /// Moves a window above the lock screen now. Only `LockLift` calls this: it knows when a window may go. Moves
    /// happen in the order they're asked for.
    /// - Parameter window: The window's number.
    /// - Returns: False when this macOS can't.
    func raise(window: Int) async -> Bool {
        // Behind the ones before.
        let before = moves
        // One after another.
        let move = Task { @MainActor [space] in
            // The ones before.
            await before?.value
            // Up.
            return await space.raise([window])
        }
        // The next one waits for this one.
        moves = Task { _ = await move.value }
        // Done.
        return await move.value
    }

    /// Puts a window back on the desktop, after every move that was asked for before.
    /// - Parameters:
    ///   - window: The window's number.
    ///   - done: Called when it's done.
    func lower(window: Int, then done: (@MainActor () -> Void)? = nil) {
        // Behind the ones before.
        let before = moves
        // One after another.
        moves = Task { @MainActor [space] in
            // The ones before.
            await before?.value
            // Down.
            await space.lower([window])
            // Done.
            done?()
        }
    }

    /// Where a window is drawn right now, from the top left of the main display.
    /// - Parameter window: The window's number.
    /// - Returns: Nil when nobody can say.
    func drawnFrame(of window: Int) async -> CGRect? {
        // The window server knows.
        await space.drawnFrame(of: window)
    }

    /// Waits until every window is where it was last asked to go.
    public func finishMoves() async {
        // The last one waits for all others.
        await moves?.value
    }

    /// Whether the window server says the real lock screen has the keyboard, asked right now.
    public func takesPasswordNow() -> Bool {
        // Never remembered: it can change at any moment.
        session.state().takesPassword
    }

    /// Takes in an announcement.
    /// - Parameter event: What happened.
    public func receive(_ event: ScreenLockEvent) {
        // Each one changes one thing.
        switch event {
        case .locked:
            // Said twice. A check that's running goes on: somebody who repeats an untrue announcement all the
            // time must not keep it from ending.
            guard !isLocked else { return }
            // Careful at once.
            setLocked(true)
            // An announcement that wasn't true is taken back.
            confirm(locked: true)
        case .unlocked:
            // The window server agrees.
            if !session.state().isLocked { return setLocked(false) }
            // Not yet, or not true.
            confirm(locked: false)
        case .saverStarted, .saverStopped:
            // On or off.
            let isOn = event == .saverStarted
            // What the password field's coming and going is measured by.
            isSaverRunning = isOn
            // Nothing to wait for: this says it.
            saverReturn?.cancel()
            // A lock often comes right after its start, and with it the shrinking desktop.
            setSaver(isOn, movesDesktop: isOn)
        case .displaysSlept, .displaysWoke:
            // Asleep or awake.
            let isAsleep = event == .displaysSlept
            // Said twice.
            guard isAsleep != isDisplayAsleep else { return }
            // Kept.
            isDisplayAsleep = isAsleep
            // Told.
            tellFollowers(event)
        }
    }

    /// Takes in that the lock screen's password field came or went.
    ///
    /// On macOS 26 that's the only sign that somebody woke a locked Mac from its screen saver, because the saver is
    /// said to end only at the unlock. If nobody types for half a minute, the field goes and the saver covers the
    /// screen again; macOS's log shows nothing else that says so. Without a saver, as after ⌃⌘Q, the field changes
    /// nothing here.
    /// - Parameter isShown: Whether it's there.
    public func receive(fieldShown isShown: Bool) {
        // Only the newest word counts.
        saverReturn?.cancel()
        // It's about a saver on a locked Mac. Any program can send this, so the window server has to say so too.
        guard isSaverRunning, isLocked, session.state().isLocked else { return }
        // Somebody is there.
        if isShown {
            // Noted, for the next test on a real lock.
            if isSaverOn { Log.displays.notice("the password field is over the screen saver") }
            // It covers nothing any more.
            return setSaver(false)
        }
        // It was never away.
        guard !isSaverOn else { return }
        // An unlock is announced in a moment. If it isn't, the saver is back.
        saverReturn = Task { @MainActor [weak self, clock, returnLength] in
            // Until then, unless something newer happens.
            do { try await clock.sleep(for: returnLength) } catch { return }
            // Still the same saver, on a Mac that's still locked.
            guard let self, !Task.isCancelled, isSaverRunning, isLocked, session.state().isLocked else { return }
            // Noted, as well.
            Log.displays.notice("the screen saver is back")
            // No lock follows, so no window has to wait for one.
            setSaver(true)
        }
    }

    /// Changes the screen saver and tells everybody.
    /// - Parameters:
    ///   - isOn: Whether it covers the screen.
    ///   - movesDesktop: Whether the desktop may move from now on.
    private func setSaver(_ isOn: Bool, movesDesktop: Bool = false) {
        // Said twice, or known from the password field.
        guard isOn != isSaverOn else { return }
        // Kept.
        isSaverOn = isOn
        // Whoever is told next has to know.
        if movesDesktop { unsettle() }
        // Told.
        tellFollowers(isOn ? .saverStarted : .saverStopped)
    }

    /// Changes the lock and tells everybody.
    /// - Parameter locked: Whether the screen is locked.
    private func setLocked(_ locked: Bool) {
        // No open question.
        check?.cancel()
        // Nor about the saver: that one was asked before this lock or unlock.
        saverReturn?.cancel()
        // Said twice.
        guard locked != isLocked else { return }
        // Kept.
        isLocked = locked
        // The desktop shrinks now. Whoever is told next has to know.
        if locked { unsettle() }
        // Told.
        tellFollowers(locked ? .locked : .unlocked)
    }

    /// The desktop moves from now on, so no window may leave it for a while.
    private func unsettle() {
        // Counted from now.
        settlesAt = clock.now + settleLength
        // Noted, to compare with when the windows went up.
        Log.displays.notice("lock windows wait for the desktop, locked \(self.isLocked), saver \(self.isSaverOn)")
    }

    /// Asks the window server until it agrees with an announcement, for a moment. What it says in the
    /// end counts.
    /// - Parameter locked: What was announced.
    private func confirm(locked: Bool) {
        // Only the newest question.
        check?.cancel()
        // Without holding the state.
        check = Task { @MainActor [weak self, session, checkInterval] in
            // A few times.
            for _ in 0..<Self.checks {
                // It agrees.
                if session.state().isLocked == locked { break }
                // A moment later.
                try? await Task.sleep(for: checkInterval)
                // Something newer happened.
                guard !Task.isCancelled else { return }
            }
            // The window server's word.
            let answer = session.state().isLocked
            // Taken over.
            if self?.isLocked != answer { self?.setLocked(answer) }
        }
    }

    /// Tells every follower.
    /// - Parameter event: What happened.
    private func tellFollowers(_ event: ScreenLockEvent) {
        // One by one.
        for follower in followers { follower.onEvent(event) }
    }

    /// Updates `wantsIsland` when it changed.
    private func updateRequest() {
        // Anybody at all.
        let wanted = !islandRequests.isEmpty
        // The same as before.
        guard wanted != wantsIsland else { return }
        // Kept.
        wantsIsland = wanted
        // Told.
        onIslandRequest?()
    }

    /// Starts hearing the system, from how things stand now.
    private func listen() {
        // How it is.
        isLocked = session.state().isLocked
        // Nobody knows since when, and it may have been a moment ago.
        if isLocked { unsettle() }
        // Hear it from now on; tests send their own events.
        if listensToSystem {
            // Both kinds.
            listener = ScreenLockListener(
                onEvent: { [weak self] in self?.receive($0) },
                onField: { [weak self] in self?.receive(fieldShown: $0) })
        }
        // The app can start in the dark, after an update for one. Asked last, so the waking up isn't missed.
        if isAsleep() { isDisplayAsleep = true }
    }

    /// Stops hearing the system.
    private func stopListening() {
        // No open question.
        check?.cancel()
        // Forget it.
        check = nil
        // Not hearing.
        listener?.stop()
        // Forget it.
        listener = nil
        // The same for the saver.
        saverReturn?.cancel()
        // Forget it.
        saverReturn = nil
        // Nobody would hear the ends of these.
        (isSaverOn, isSaverRunning) = (false, false)
        // Awake as far as we know.
        isDisplayAsleep = false
    }
}

/// Hears the system's announcements about the screen.
///
/// The lock and the screen saver are announced to every program (distributed notifications), and those
/// are normally held back while an app isn't in front. This app never is, so it asks for them at once,
/// which only the older selector-based call can do.
@MainActor
private final class ScreenLockListener: NSObject {
    /// The announcements and what they mean.
    private static let announcements: [String: ScreenLockEvent] = [
        // The lock.
        "com.apple.screenIsLocked": .locked, "com.apple.screenIsUnlocked": .unlocked,
        // The screen saver.
        "com.apple.screensaver.didstart": .saverStarted, "com.apple.screensaver.didstop": .saverStopped,
    ]
    /// The lock screen's password field, and whether it's there.
    private static let field: [String: Bool] = [
        // It came, or it went. With a screen saver it comes only once somebody presses a key or moves the pointer.
        "com.apple.screenLockUIIsShown": true, "com.apple.screenLockUIIsHidden": false,
    ]
    /// The displays' sleep, and what it means.
    private static let displays: [Notification.Name: ScreenLockEvent] = [
        // Down and up.
        NSWorkspace.screensDidSleepNotification: .displaysSlept,
        NSWorkspace.screensDidWakeNotification: .displaysWoke,
    ]
    /// Takes what was heard.
    private let onEvent: @MainActor (ScreenLockEvent) -> Void
    /// Takes whether the password field is there.
    private let onField: @MainActor (Bool) -> Void

    /// Starts hearing.
    /// - Parameters:
    ///   - onEvent: Takes what was heard.
    ///   - onField: Takes whether the password field is there.
    init(
        onEvent: @escaping @MainActor (ScreenLockEvent) -> Void, onField: @escaping @MainActor (Bool) -> Void
    ) {
        // Kept.
        self.onEvent = onEvent
        // Kept.
        self.onField = onField
        // Ready to be an observer.
        super.init()
        // Every announcement.
        for name in Array(Self.announcements.keys) + Array(Self.field.keys) {
            // Even while the app isn't in front.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(heard(_:)), name: Notification.Name(name), object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        // The displays.
        for name in Self.displays.keys {
            // From the workspace.
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(heard(_:)), name: name, object: nil)
        }
    }

    /// Stops hearing.
    func stop() {
        // The announcements.
        DistributedNotificationCenter.default().removeObserver(self)
        // The displays.
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// Hears one; both centers call on the main thread.
    /// - Parameter notification: The announcement.
    @objc private func heard(_ notification: Notification) {
        // The password field.
        if let isShown = Self.field[notification.name.rawValue] { return onField(isShown) }
        // What it means.
        guard let event = Self.announcements[notification.name.rawValue] ?? Self.displays[notification.name] else {
            // Not ours.
            return
        }
        // Taken in.
        onEvent(event)
    }
}
