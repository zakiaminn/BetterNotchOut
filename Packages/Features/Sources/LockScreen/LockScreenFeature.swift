// NotchKit provides the feature protocol, activities and the lock state.
import NotchKit

/// Settings for the island on the lock screen.
enum LockScreenSettings {
    /// Show the pill while the Mac is locked and over the screen saver (LOCK-01).
    static let pill = SettingKey<Bool>("lockScreen.pill", default: true)
    /// Show the padlock when locking and unlocking (LOCK-02).
    static let padlock = SettingKey<Bool>("lockScreen.padlock", default: true)
    /// The sound for locking.
    static let lockSound = SettingKey<LockSound>("lockScreen.lockSound", default: .latch)
    /// The sound for unlocking.
    static let unlockSound = SettingKey<UnlockSound>("lockScreen.unlockSound", default: .release)
    /// How loud both are.
    static let volume = SettingKey<Double>("lockScreen.volume", default: 0.5)
}

/// The island on the lock screen: the pill stays while the Mac is locked, and a padlock closes and opens
/// in it with a sound (LOCK-01, LOCK-02).
@MainActor
final class LockScreenFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "lockScreen"
    /// Its place in Settings.
    static let group: FeatureGroup = .lockScreen
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Lock Screen", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Keeps the island on the lock screen and the screen saver, with a padlock and sounds.",
            bundle: .texts)
    }
    /// The padlock's activity.
    static let activityID = "lockScreen.padlock"
    /// How long the closed padlock stands out before music and timers take its place.
    static let lockedMoment: Duration = .milliseconds(2200)
    /// How long the open padlock stays.
    static let unlockedMoment: Duration = .milliseconds(1300)
    /// Below everything else once its moment is over.
    static let restingPriority = ActivityPriority(rawValue: 50)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Plays the sounds.
    private let player: any LockSoundPlaying
    /// The padlock.
    let padlock = PadlockModel()
    /// Ends the padlock's moment.
    private let alarm = DeadlineAlarm()
    /// Keeps the island on the lock screen, while the pill is wanted.
    private var pillToken: ResourceLedger.Token?
    /// Keeps it there for the padlock alone.
    private var momentToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real sound output.
        self.init(context: context, player: SystemLockSoundPlayer())
    }

    /// Creates the feature with its sound output (tests pass one that only remembers).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - player: Plays the sounds.
    init(context: FeatureContext, player: any LockSoundPlaying) {
        // Kept.
        self.context = context
        // Kept.
        self.player = player
    }

    /// Follows the lock screen.
    func start() async throws {
        // The pill, as set.
        updatePill()
        // And when that changes.
        context.onSettingChange(LockScreenSettings.pill) { [weak self] _ in self?.updatePill() }
        // Locking and unlocking.
        context.resources.own(
            context.screenLock.follow { [weak self] event in
                // Only those two.
                switch event {
                // Shut.
                case .locked: self?.close()
                // Open.
                case .unlocked: self?.open()
                // The pill needs nothing more.
                default: break
                }
            })
        // To see it without locking the Mac.
        context.addCommands { [weak self] in
            // One command.
            [
                IslandCommand(
                    id: "lockScreen.preview", title: String(localized: "Preview Lock Animation", bundle: .texts),
                    systemImage: "lock", keywords: ["lock", "padlock", "sound"]
                ) { self?.preview() }
            ]
        }
        // Locked already, as after a restart of the app.
        if context.screenLock.isLocked { restIfWanted() }
        // Note the start.
        context.logger.info("lock screen started")
    }

    /// Takes the island off the lock screen and falls silent.
    func stop() async {
        // No moment to end.
        alarm.cancel()
        // Everything.
        context.resources.releaseAll()
        // Released with it.
        pillToken = nil
        // Released with it.
        momentToken = nil
        // Silence.
        player.stop()
        // Note the stop.
        context.logger.info("lock screen stopped")
    }

    /// Asks for the island on the lock screen, or stops asking.
    private func updatePill() {
        // As set.
        let isWanted = context.settings[LockScreenSettings.pill]
        // Asked for the first time.
        if isWanted, pillToken == nil { pillToken = context.resources.own(context.screenLock.requestIsland()) }
        // Not any more.
        if !isWanted, let pillToken {
            // Taken back.
            context.resources.release(pillToken)
            // Forgotten.
            self.pillToken = nil
        }
    }

    /// Shows the shut padlock without a sound or a movement, unless the user doesn't want it.
    private func restIfWanted() {
        // A setting.
        if context.settings[LockScreenSettings.padlock] { rest() }
    }

    /// The Mac was locked: the padlock snaps shut.
    private func close() {
        // Asleep: nobody would see or hear it (the lid was closed). The shut padlock is there on waking up.
        guard !context.screenLock.isDisplayAsleep else { return restIfWanted() }
        // Heard.
        player.play(
            LockSoundSynth.notes(for: context.settings[LockScreenSettings.lockSound]),
            volume: context.settings[LockScreenSettings.volume])
        // Seen, if wanted.
        guard context.settings[LockScreenSettings.padlock] else { return }
        // It starts open.
        show(isOpen: true, priority: .faceUnlock)
        // The island comes above the lock screen a little later, and nobody sees the padlock before.
        let wait = context.screenLock.timeToSettle
        // And shuts, for a moment. That ends when it always did, because Face Unlock may need the island then.
        turn(isOpen: false, after: wait, for: Self.lockedMoment - wait) { [weak self] in
            // Then music and timers matter more, or it goes when there's no pill.
            self?.rest()
        }
    }

    /// The Mac was unlocked: the padlock springs open.
    private func open() {
        // Heard.
        player.play(
            LockSoundSynth.notes(for: context.settings[LockScreenSettings.unlockSound]),
            volume: context.settings[LockScreenSettings.volume])
        // Seen, if wanted.
        guard context.settings[LockScreenSettings.padlock] else { return hide() }
        // It starts shut, in front of everything.
        show(isOpen: false, priority: .faceUnlock)
        // And opens, for a moment.
        turn(isOpen: true, for: Self.unlockedMoment) { [weak self] in
            // Then it's gone.
            self?.hide()
        }
    }

    /// Shuts and opens the padlock on the unlocked Mac, with the sounds.
    private func preview() {
        // Only where it doesn't get in the way of the real thing.
        guard !context.screenLock.isLocked else { return }
        // Heard.
        player.play(
            LockSoundSynth.notes(for: context.settings[LockScreenSettings.lockSound]),
            volume: context.settings[LockScreenSettings.volume])
        // It starts open.
        show(isOpen: true, priority: .faceUnlock)
        // Shuts for a moment, then opens as if the Mac was unlocked.
        turn(isOpen: false, for: Self.lockedMoment) { [weak self] in self?.open() }
    }

    /// Turns the padlock a moment after it appeared, so the turn is seen, and ends the moment later.
    /// - Parameters:
    ///   - isOpen: Open or shut.
    ///   - wait: How long it takes until the island can be seen.
    ///   - moment: How long it stands out.
    ///   - done: What happens then.
    private func turn(
        isOpen: Bool, after wait: Duration = .zero, for moment: Duration, then done: @escaping @MainActor () -> Void
    ) {
        // The island needs a moment to grow.
        alarm.arm(at: .now + wait + .milliseconds(180)) { [weak self] in
            // Turned.
            self?.padlock.isOpen = isOpen
            // Then the rest.
            self?.alarm.arm(at: .now + moment, fire: done)
        }
    }

    /// The closed padlock stays behind everything else while the pill does, and goes otherwise.
    private func rest() {
        // No pill to stay in.
        guard pillToken != nil, context.screenLock.isLocked else { return hide() }
        // Behind music and timers.
        show(isOpen: false, priority: Self.restingPriority)
        // The pill keeps the island there.
        releaseMoment()
    }

    /// Takes the padlock away.
    private func hide() {
        // Nothing more to come.
        alarm.cancel()
        // Out of the island.
        context.hideActivity(id: Self.activityID)
        // The island can leave the lock screen.
        releaseMoment()
    }

    /// Puts the padlock into the island.
    /// - Parameters:
    ///   - isOpen: Open or shut.
    ///   - priority: How much it matters now.
    private func show(isOpen: Bool, priority: ActivityPriority) {
        // The app's own Reduce Motion counts too.
        padlock.isAnimated = !context.settings[AppearanceSettings.reduceMotion]
        // As asked.
        if padlock.isOpen != isOpen { padlock.isOpen = isOpen }
        // The island has to be there even without the pill.
        if momentToken == nil, context.screenLock.isCovered || pillToken == nil {
            // For this moment.
            momentToken = context.resources.own(context.screenLock.requestIsland())
        }
        // Padlock and word, or just the padlock beside something else.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: priority, wingWidth: 58,
                leading: { [padlock] in PadlockView(model: padlock) },
                trailing: { [padlock] in PadlockWord(model: padlock) },
                minimal: { [padlock] in PadlockView(model: padlock) }, showsWhenLocked: true))
    }

    /// Lets the island leave the lock screen as far as the padlock is concerned.
    private func releaseMoment() {
        // Not asked for.
        guard let momentToken else { return }
        // Taken back.
        context.resources.release(momentToken)
        // Forgotten.
        self.momentToken = nil
    }
}
