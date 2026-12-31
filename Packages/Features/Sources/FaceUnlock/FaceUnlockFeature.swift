// AppKit provides screens.
import AppKit
// NotchKit provides the feature protocol, the lock and the island.
import NotchKit
// Observation publishes the state to Settings.
import Observation
// SwiftUI provides the views in the island.
import SwiftUI
// SystemBridge provides the lock screen's keys and the login session.
import SystemBridge

/// What Face Unlock can do right now.
enum FaceUnlockState: Equatable {
    /// Nothing is stored.
    case notSetUp
    /// This Mac has no Secure Enclave, or this macOS can't describe faces.
    case unsupported
    /// What's stored can't be read, or isn't what the setup stored.
    case needsSetup
    /// The re-authorization window is closed.
    case needsConfirmation
    /// It isn't certain that the stored password still works.
    case needsPassword
    /// macOS describes faces differently since an update.
    case needsFace
    /// The camera or typing isn't allowed.
    case needsPermission
    /// It works at the next lock.
    case ready
}

/// What Settings and the island show about Face Unlock.
@MainActor
@Observable
final class FaceUnlockModel {
    /// What a scan looks like in the island.
    enum Phase: Equatable {
        /// The camera is on.
        case looking
        /// The user was recognized, and the Mac is still locked.
        case unlocking
        /// The same, and the user has to click the lock screen.
        case needsClick
        /// The Mac is unlocked. The only one that looks like success.
        case unlocked
        /// The user was recognized, but the Mac stays locked.
        case stillLocked
        /// Somebody else, or nobody, or a picture.
        case unsure
    }

    /// What it can do.
    var state = FaceUnlockState.notSetUp
    /// Whether the Keychain holds something although nothing is set up, as after the app's settings were
    /// deleted. Then it can still be removed.
    var hasLeftovers = false
    /// Whether this Mac and this macOS can do it at all. Looked up when Settings shows it.
    var isSupported = true
    /// The scan, while there is one.
    var phase = Phase.looking
}

/// Where the light for a dark room is needed.
enum FaceLightPlace: Equatable {
    /// Over the lock screen, during a scan.
    case lockScreen
    /// Over the desktop, during the setup.
    case desktop
}

/// Whether the user still has to hear, for this start of the app, that Touch ID is needed. The feature is made
/// anew whenever it's switched on or a permission comes back, so it can't remember that itself.
@MainActor
final class FaceUnlockStartNote {
    /// The one that lives as long as the app.
    static let shared = FaceUnlockStartNote()
    /// Whether nobody has said it yet.
    private(set) var isDue = true

    /// It was on screen, or there's no need any more.
    func settle() {
        // Not again before the next start.
        isDue = false
    }
}

/// The time since the lock and between two keys. Tests bring one that only moves when they say so.
struct FaceUnlockClock {
    /// For the time since the lock. It goes on while the Mac sleeps.
    var now: @MainActor () -> ContinuousClock.Instant = { .now }
    /// For the time between two keys, in seconds. It stands still while the Mac sleeps.
    var uptime: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
}

/// The parts of Face Unlock that touch the system. Tests bring their own.
@MainActor
struct FaceUnlockParts {
    /// Keeps the password and the face.
    var vault: any FaceVault
    /// Asks the system whether a password is right.
    var passwords: any PasswordChecking
    /// Asks for Touch ID.
    var owner: any OwnerConfirming
    /// Looks at faces.
    var camera: any FaceCamera
    /// Types into the lock screen.
    var keys: any LockScreenTyping & KeyPressCounting
    /// Clicks on the lock screen, to bring its password field back.
    var pointer: any LockScreenClicking
    /// Knows whether the lock screen's password field has the keyboard.
    var session: any LoginSessionReading
    /// Whether macOS can compute the numbers that describe a face.
    var printing: @MainActor () -> BridgeAvailability
    /// Tells how long ago the Mac was locked and a key was pressed.
    var clock = FaceUnlockClock()
    /// Whether the message for this start of the app is still due.
    var startNote = FaceUnlockStartNote()
    /// Brings the light on screen.
    var lighting: @MainActor (LockScreenWindow, FaceLightPlace) -> Void = { window, place in
        // Where it's needed.
        switch place {
        // Above the lock screen.
        case .lockScreen: window.showAboveLock()
        // Above everything on the desktop.
        case .desktop: window.showPreview()
        }
    }
    /// Brings the setup window on screen.
    var opening: @MainActor (FaceSetupWindow, FaceSetupModel.Purpose) -> Void = { window, _ in window.show() }

    /// Whether this Mac can keep a password safely and this macOS can describe faces.
    var isSupported: Bool {
        // Both.
        vault.isSupported && printing().isAvailable
    }

    /// The real ones. Making them does nothing yet.
    static func system() -> FaceUnlockParts {
        // The Keychain, OpenDirectory, Touch ID, the camera and the keyboard.
        FaceUnlockParts(
            vault: KeychainVault(), passwords: DirectoryPasswordCheck(), owner: TouchIDConfirmation(),
            camera: SystemFaceCamera(), keys: LockScreenKeys(), pointer: LockScreenPointer(),
            session: LoginSessionBridge(),
            printing: { FacePrintBridge.availability() }, startNote: .shared)
    }
}

/// How long Face Unlock waits for things. Tests are faster.
struct FaceUnlockTiming {
    /// From the display waking up to the camera, so the lock screen is there.
    var wakeDelay: Duration = .milliseconds(700)
    /// After locking, nothing is scanned for a while: whoever locks the Mac doesn't want it to unlock.
    var quietAfterLock: Duration = .seconds(3)
    /// From the typed password to the unlocked Mac.
    var unlockLength: Duration = .seconds(4)
    /// How long typing may take on top of that.
    var typingLength: Duration = .seconds(1)
    /// Until our own keys have arrived and been counted.
    var keyDelay: Duration = .milliseconds(150)
    /// How long the island says that it wasn't sure.
    var messageLength: Duration = .milliseconds(1400)
    /// How long it says what the user can do instead.
    var hintLength: Duration = .seconds(4)
    /// How long a scan that passed counts while the password field is missing. After that it takes a new one.
    var passLength: Duration = .seconds(6)
    /// How long the field may take to come back after our click. By hand it took 0.2 seconds.
    var clickLength: Duration = .seconds(1)
    /// How long the field has to be there before the first key, if it was gone. macOS 26 empties it 15
    /// milliseconds after it comes back and refreshes it once more after 440.
    var settleLength: Duration = .milliseconds(500)
    /// From one look at the keyboard to the next while waiting.
    var lookInterval: Duration = .milliseconds(25)
}

/// FACE-01 to FACE-03: unlocks the Mac when the camera sees its user.
///
/// It's a convenience and not a security feature, and says so before it's set up. The rules it keeps are
/// written down with their reasons in `docs/adr/0009-face-unlock.md`.
@MainActor
final class FaceUnlockFeature: Feature {
    /// The identifier. `OnlyFeature` stores it too.
    static let id: FeatureID = "faceUnlock"
    /// Its place in Settings.
    static let group: FeatureGroup = .lockScreen
    /// The name.
    static var displayName: String {
        // Localized.
        String(localized: "Face Unlock", bundle: .texts)
    }
    /// What it does, in a sentence.
    static var summary: String {
        // Localized. It names the limit right away.
        String(
            localized:
                "Unlocks your Mac when the camera recognizes you. A convenience, not security: a good photo or video might pass.",
            bundle: .texts)
    }
    /// The camera, and typing the password.
    static var requiredPermissions: Set<Permission> {
        // Both.
        [.camera, .accessibility]
    }
    /// How to check and ask for the camera. The core knows only Accessibility.
    static var permissionDescriptors: [PermissionDescriptor] {
        // The same one as the mirror's.
        [.camera]
    }

    /// The island's activity.
    static let activityID = "faceUnlock.scan"
    /// How often the key counters are looked at while the Mac is locked and its display is on.
    static let keyInterval: TimeInterval = 0.2
    /// How many scans that saw somebody else, a picture or no sign of life end it for this lock.
    static let mostRefusals = 3
    /// How many scans there are at most for one lock, whatever they saw.
    static let mostScans = 12
    /// How dark a picture has to be for the screen to light up.
    static let dark = 0.22
    /// How many seconds the message with the button stays, so there's time to see it and to reach it. It stays
    /// longer while the pointer is on it.
    static let askLength: TimeInterval = 20

    /// What the app lends us.
    let context: FeatureContext
    /// Everything that touches the system.
    let parts: FaceUnlockParts
    /// How long it waits for things.
    private let timing: FaceUnlockTiming
    /// What's shown.
    let model = FaceUnlockModel()
    /// How long it may be used.
    private(set) var authorization = AuthorizationWindow()
    /// When the Mac was locked.
    private var lockedAt: ContinuousClock.Instant?
    /// How many scans there were since.
    private var scans = 0
    /// How many of them saw somebody who isn't the user.
    private var refusals = 0
    /// Whether the password was typed since the Mac was locked. It's typed once.
    private(set) var hasTyped = false
    /// Lets the password be typed, from the scan that passed until everything is over; taken back when
    /// something ends it.
    private var permit: TypingPermit?
    /// What will show whether the typed password worked, from the first key until the Mac is unlocked.
    private var proof: Proof?
    /// How many keys had been pressed when the Mac was locked.
    private var keysAtLock: UInt32 = 0
    /// How many had been pressed when the scan began.
    private var keysAtScan: UInt32 = 0
    /// How many more don't count as typing during this scan.
    private var keySlack: UInt32 = 0
    /// Whether the running scan compared a face.
    private var hasSeenSomebody = false
    /// What the user was told after an unlock that's missing. Once is enough, until something else is missing or
    /// nothing was.
    private var reminded: FaceUnlockNeed?
    /// The message with the button, until it's answered or not needed any more: what it asks for, and whether it's
    /// the one after an unlock.
    private var ask: (id: UUID, need: FaceUnlockNeed, isReminder: Bool)?
    /// The running scan.
    private var scanToken: ResourceLedger.Token?
    /// Watches for a key press.
    private var keyToken: ResourceLedger.Token?
    /// Tells a single press from typing.
    private var keyRule = KeyPressRule()
    /// Keeps the island on the lock screen during a scan.
    private var islandToken: ResourceLedger.Token?
    /// The light on the screen.
    private var lightToken: ResourceLedger.Token?
    /// Starts a scan after a wake.
    private let alarm = DeadlineAlarm()
    /// Takes the island's message away. Not the same alarm: what ends a scan mustn't leave a message there.
    private let messageAlarm = DeadlineAlarm()
    /// Notices that typing didn't unlock the Mac.
    private let unlockAlarm = DeadlineAlarm()
    /// What was wrong with the things that are stored, the last time they were used.
    private var trouble: Trouble?
    /// The setup window.
    private var setupToken: ResourceLedger.Token?

    /// What can be wrong with the things that are stored.
    private enum Trouble {
        /// The face was computed in a way this macOS doesn't use any more.
        case face
        /// Nothing can be read, or somebody changed it.
        case everything
    }

    /// Shows whether the typed password is what unlocked the Mac.
    private struct Proof {
        /// When the scan had passed.
        let passed: ContinuousClock.Instant
        /// When typing began.
        let began: ContinuousClock.Instant
        /// How many keys had been pressed shortly after Return; nil until then.
        var keys: UInt32?
    }

    /// Creates the feature with the real camera and Keychain.
    /// - Parameter context: What the app lends us.
    convenience init(context: FeatureContext) {
        // The real parts.
        self.init(context: context, parts: .system())
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: What the app lends us.
    ///   - parts: Everything that touches the system.
    ///   - timing: How long it waits for things.
    init(context: FeatureContext, parts: FaceUnlockParts, timing: FaceUnlockTiming = FaceUnlockTiming()) {
        // Kept.
        self.timing = timing
        // Kept.
        self.context = context
        // Kept.
        self.parts = parts
    }

    /// Follows the lock. Neither the camera nor the Keychain is touched here.
    func start() async throws {
        // Locked, unlocked, asleep, awake.
        context.resources.own(context.screenLock.follow { [weak self] event in self?.lockChanged(event) })
        // A permission came or went.
        context.resources.own(
            context.permissions.onChange { [weak self] in
                // What it can do now.
                self?.updateState()
                // Perhaps only Touch ID is missing now.
                self?.askAtStart()
            })
        // Stopping takes these with it.
        context.resources.track(.timer) { [alarm, messageAlarm, unlockAlarm] in
            // No scan any more.
            alarm.cancel()
            // Nor a message.
            messageAlarm.cancel()
            // Nor its result.
            unlockAlarm.cancel()
        }
        // Whatever happens, the camera goes off.
        context.resources.track(.registration) { [camera = parts.camera] in camera.stop() }
        // For the palette. It asks for a finger and unlocks nothing.
        context.addCommands { [weak self] in
            // One.
            [
                IslandCommand(
                    id: "faceUnlock.confirm", title: String(localized: "Confirm Face Unlock", bundle: .texts),
                    systemImage: "touchid", keywords: ["face", "unlock", "touch id"]
                ) { Task { await self?.confirm() } }
            ]
        }
        // What it can do.
        updateState()
        // Said now, while the user is here, and not only after the first lock without Face Unlock.
        askAtStart()
        // Note the start.
        context.logger.info("face unlock started")
    }

    /// Turns everything off. What's in the Keychain stays until the user removes it.
    func stop() async {
        // The window closes with the feature.
        authorization.close()
        // Nothing to ask for.
        stopAsking()
        // Not one more key.
        permit?.revoke()
        // The camera, the light, the watchers and the setup.
        context.resources.releaseAll()
        // The island.
        context.hideActivity(id: Self.activityID)
        // Forgotten.
        (scanToken, keyToken, islandToken, lightToken, setupToken) = (nil, nil, nil, nil, nil)
        // Note the stop.
        context.logger.info("face unlock stopped")
    }

    // MARK: What it can do

    /// Works out what Face Unlock can do.
    func updateState() {
        // The settings.
        let settings = context.settings
        // A shorter window counts at once.
        authorization.limit(to: settings[FaceUnlockSettings.authorizationDays])
        // Whether the window is open.
        let isOpen = authorization.isOpen(at: .now)
        // Both permissions.
        let isAllowed = context.permissions.state(of: .camera) == .granted && parts.keys.isAllowed()
        // The first thing that's missing.
        let state: FaceUnlockState =
            if !settings[FaceUnlockSettings.isSetUp] {
                // Everything.
                .notSetUp
            } else if !parts.isSupported {
                // Another Mac, or another macOS.
                .unsupported
            } else if trouble == .everything {
                // Everything, again.
                .needsSetup
            } else if settings[FaceUnlockSettings.needsPassword] {
                // The right password.
                .needsPassword
            } else if trouble == .face {
                // A new scan.
                .needsFace
            } else if !isAllowed {
                // Being allowed.
                .needsPermission
            } else if !isOpen {
                // Touch ID.
                .needsConfirmation
            } else {
                // Nothing.
                .ready
            }
        // Only changes are published.
        if model.state != state { model.state = state }
        // What the message asks for isn't what's missing, or not any more.
        if let ask, ask.need != FaceUnlockNeed(state) { stopAsking() }
        // Nothing is missing, so whatever is next is news again.
        if state == .ready { reminded = nil }
    }

    /// Asks for Touch ID and opens the window.
    /// - Returns: Whether it's open.
    @discardableResult
    func confirm() async -> Bool {
        // Something to open it for, and somebody who's there.
        guard context.settings[FaceUnlockSettings.isSetUp], !context.screenLock.isLocked else { return false }
        // The message on the island is answered, wherever this was asked for. One that asks for something else isn't.
        if ask?.need == .touchID { stopAsking() }
        // Nor does it have to come any more, whatever the user says to macOS.
        parts.startNote.settle()
        // Asked by the system.
        let isConfirmed = await parts.owner.confirm(
            reason: String(localized: "keep using Face Unlock on this Mac", bundle: .texts))
        // Only a yes counts, and only if the Mac wasn't locked meanwhile.
        guard isConfirmed, !context.screenLock.isLocked else { return false }
        // The user is here for a question from macOS as well. A no there is a no.
        guard await takeOver(), !context.screenLock.isLocked else { return false }
        // Open.
        openWindow()
        // It is.
        return true
    }

    /// Takes over what a version of the app from before the keeper stored. Only right after Touch ID, since macOS
    /// asks the user for the keychain's password then. That happens once, and never while the Mac is locked.
    /// - Returns: False when the user said no to macOS. Nothing is lost then, and the next Touch ID asks again.
    func takeOver() async -> Bool {
        // The Keychain may take a moment.
        let vault = parts.vault
        // Away from the main thread, which would stand still as long as macOS asks.
        return await Task.detached { vault.takeOver() }.value
    }

    /// Opens the re-authorization window. The user has just confirmed with Touch ID.
    func openWindow() {
        // As long as the settings say.
        authorization.open(days: context.settings[FaceUnlockSettings.authorizationDays], at: .now)
        // Nothing has to be said about the start of the app any more.
        parts.startNote.settle()
        // What couldn't be read is tried again.
        if trouble == .everything { trouble = nil }
        // Ready, perhaps.
        updateState()
    }

    /// Removes the password and the face from the Keychain.
    /// - Returns: Whether nothing is left.
    @discardableResult
    func remove() async -> Bool {
        // No scan uses them any more.
        endScan()
        // Nor later.
        authorization.close()
        // The Keychain, and what the settings say about it.
        let isGone = await Self.removeStored(from: parts.vault, settings: context.settings)
        // Nothing there, or still something.
        model.hasLeftovers = !isGone
        // Nothing to be wrong.
        trouble = nil
        // Not set up.
        updateState()
        // Noted, without what it was.
        context.logger.notice("face unlock removed, keychain clean \(isGone)")
        // Whether it worked.
        return isGone
    }

    /// Removes what's stored. This works while Face Unlock is off, too.
    /// - Parameters:
    ///   - vault: Where it's stored.
    ///   - settings: The settings.
    /// - Returns: Whether nothing is left.
    static func removeStored(from vault: any FaceVault, settings: SettingsStore) async -> Bool {
        // The Keychain may take a moment.
        let isGone = await Task.detached { vault.wipe() }.value
        // As at the beginning.
        settings[FaceUnlockSettings.isSetUp] = false
        // Nothing to check.
        settings[FaceUnlockSettings.needsPassword] = false
        // The other features come back.
        if OnlyFeature.id(in: settings) == id { settings.reset(OnlyFeature.key) }
        // Whether it worked.
        return isGone
    }

    /// Looks whether something is left in the Keychain that nobody knows about, and whether this Mac can do
    /// it at all. Nothing is read.
    func lookForLeftovers() async {
        // The chip and Vision.
        model.isSupported = parts.isSupported
        // The Keychain may take a moment.
        let vault = parts.vault
        // Only whether there's something.
        let hasItems = await Task.detached { vault.hasItems() }.value
        // Only without a setup.
        model.hasLeftovers = hasItems && !context.settings[FaceUnlockSettings.isSetUp]
    }

    // MARK: The lock

    /// The Mac was locked, unlocked, or its display went off or on.
    /// - Parameter event: Which.
    private func lockChanged(_ event: ScreenLockEvent) {
        // Each of them.
        switch event {
        // Locked: a fresh start.
        case .locked:
            // When.
            lockedAt = parts.clock.now()
            // Nothing tried yet.
            (scans, refusals, hasTyped) = (0, 0, false)
            // What's typed from now on is in the password field.
            keysAtLock = parts.keys.keys()
            // Nothing left from the last unlock says that it worked.
            hideActivity()
            // The setup has no business on a locked Mac.
            closeSetup()
            // Nor has the message with the button. It comes back after the unlock.
            stopAsking()
            // Ready for a key press.
            watchKeys()
        // Unlocked, by whomever.
        case .unlocked:
            // It worked, if it was us.
            let isOurs = settleProof()
            // Nothing to look for.
            endScan()
            // Now it's true, so now the island says so.
            if isOurs { say(.unlocked, for: timing.messageLength) }
            // Nor to wait for.
            stopWatchingKeys()
            // Not locked.
            lockedAt = nil
            // The window may have closed.
            updateState()
            // Said once per unlock.
            remind()
        // Somebody woke the Mac: the display, or the password field came up over the screen saver.
        case .displaysWoke, .saverStopped:
            // A key press may follow.
            watchKeys()
            // Look, once the lock screen is there.
            if context.screenLock.isLocked, context.settings[FaceUnlockSettings.scansOnWake] {
                // Soon.
                alarm.arm(at: .now + timing.wakeDelay) { [weak self] in self?.scan() }
            }
            // Nobody saw a message before, if the app was opened in the dark.
            askAtStart()
        // Nobody can be seen, or nobody is looking.
        case .displaysSlept, .saverStarted:
            // The camera goes off.
            endScan()
            // And nothing runs.
            stopWatchingKeys()
        }
    }

    /// Whether the Mac was locked so recently that nothing is scanned yet.
    private var isQuiet: Bool {
        // Counted from the lock, if there was one.
        lockedAt.map { parts.clock.now() - $0 < timing.quietAfterLock } ?? false
    }

    /// Whether a scan may start now.
    private func canScan() -> Bool {
        // The window, the permissions and what this macOS can do, as they are now.
        updateState()
        // Everything has to be in order.
        guard model.state == .ready, context.screenLock.isLocked, !context.screenLock.isDisplayAsleep,
            !context.screenLock.isSaverOn, !hasTyped, !isUnlocking, scanToken == nil, scans < Self.mostScans,
            refusals < Self.mostRefusals, lockedAt != nil, !isQuiet
        else { return false }
        // Any program can announce a lock, so the window server is asked as well.
        return parts.session.state().isLocked
    }

    // MARK: Key presses

    /// Looks for a single key press while the Mac is locked with its display on. Only the number of
    /// presses is read, never which key it was.
    private func watchKeys() {
        // Once, and only when it could lead to something.
        guard keyToken == nil, context.screenLock.isLocked, !context.screenLock.isDisplayAsleep,
            context.settings[FaceUnlockSettings.scansOnKey], model.state == .ready, !hasTyped
        else { return }
        // From nothing.
        keyRule = KeyPressRule()
        // A few times a second.
        keyToken = context.resources.repeating(every: Self.keyInterval) { [weak self] in self?.lookAtKeys() }
    }

    /// Stops looking for key presses.
    private func stopWatchingKeys() {
        // The timer goes.
        if let keyToken { context.resources.release(keyToken) }
        // Forgotten.
        keyToken = nil
        // And a scan that was about to start.
        alarm.cancel()
    }

    /// Looks at the key counters once. The timer calls this, and tests with a clock of their own.
    func lookAtKeys() {
        // Only while they're watched.
        guard keyToken != nil else { return }
        // What they say.
        let verdict = keyRule.look(
            keys: parts.keys.keys(), modifiers: parts.keys.modifiers(), at: parts.clock.uptime(), isQuiet: isQuiet)
        // Each of them.
        switch verdict {
        // One key: look. If it's the first letter of the password, the second one ends it.
        case .scan: scan(slack: 1)
        // One key right after the lock. The rule keeps it and says so again when a scan may start; noted, so that a wait
        // isn't a riddle.
        case .later: context.logger.notice("a key right after the lock, so the face scan waits")
        // The user types the password: get out of the way.
        case .typing: endScan()
        // Nothing.
        case .nothing: break
        }
        // Nothing can come of it any more.
        if hasTyped || refusals >= Self.mostRefusals || scans >= Self.mostScans { stopWatchingKeys() }
    }

    // MARK: Scanning

    /// Turns the camera on and looks for the user.
    /// - Parameter slack: How many keys may still come without being taken for typing. After a key press
    ///   somebody may press it once more.
    func scan(slack: UInt32 = 0) {
        // Only when everything is in order.
        guard canScan() else {
            // Noted, unless one is running: a lock without any scan should have a reason too.
            if scanToken == nil, !isUnlocking {
                // What it depends on.
                context.logger.notice(
                    "face scan not started: \(String(describing: self.model.state), privacy: .public), \(self.scans) scans and \(self.refusals) refusals before, typed \(self.hasTyped), saver \(self.context.screenLock.isSaverOn)"
                )
            }
            // No scan.
            return
        }
        // Counted.
        scans += 1
        // One look is enough: a key from right after the lock doesn't ask for another one.
        keyRule.dropKept()
        // Nor does the display or the password field that came up a moment ago.
        alarm.cancel()
        // Keys that come after this are somebody typing.
        (keysAtScan, keySlack) = (parts.keys.keys(), slack)
        // Nobody yet.
        hasSeenSomebody = false
        // Shown on the lock screen.
        say(.looking)
        // How sure to be.
        let threshold = FaceStrictness.threshold(context.settings[FaceUnlockSettings.strictness])
        // Runs until it's sure, or until the time is up.
        scanToken = context.resources.task { [weak self] in await self?.runScan(threshold: threshold) }
    }

    /// One scan from beginning to end.
    /// - Parameter threshold: The similarity a frame needs.
    private func runScan(threshold: Double) async {
        // The Keychain may take a moment.
        let vault = parts.vault
        // The user's face. It's in memory during the scan only.
        let template = await Task.detached { vault.face() }.value
        // Ended meanwhile.
        guard !Task.isCancelled else { return }
        // Nothing to compare with.
        guard let template else {
            // Settings says so, and everything has to be set up again.
            trouble = .everything
            // Over.
            return finishScan(.failed(.outdated), face: nil)
        }
        // The camera from the setup, or the Mac's own.
        let samples = await parts.camera.start(.scan(template.camera), ratesQuality: false)
        // Ended meanwhile.
        guard !Task.isCancelled else { return parts.camera.stop() }
        // No camera.
        guard let samples else { return finishScan(.failed(.nobody), face: nil) }
        // From nothing.
        var scan = FaceScan(template: template, threshold: threshold)
        // A camera that never sends a frame ends too.
        let deadline = DeadlineAlarm()
        // A little after the scan's own end.
        deadline.arm(at: .now + .seconds(FaceScan.length + 3)) { [camera = parts.camera] in camera.stop() }
        // Not needed after this.
        defer { deadline.cancel() }
        // Frame by frame.
        for await sample in samples {
            // Ended meanwhile.
            guard !Task.isCancelled else { return }
            // The user types the password: get out of the way.
            guard !isTyping() else { return endScan() }
            // Light, if it's dark.
            if sample.brightness < Self.dark { light(on: .lockScreen) }
            // Looked at.
            let step = scan.take(sample)
            // Somebody is there.
            hasSeenSomebody = scan.sawFace
            // Sure, one way or the other.
            if step != .looking, step != .matched { break }
        }
        // The camera was turned off by somebody else.
        guard !Task.isCancelled else { return }
        // Too few frames.
        scan.end()
        // What came out.
        finishScan(scan.step, face: template)
    }

    /// Whether somebody types while the camera looks.
    private func isTyping() -> Bool {
        // More than what doesn't count.
        parts.keys.keys() &- keysAtScan > keySlack
    }

    /// Ends a scan with its result.
    /// - Parameters:
    ///   - step: The result.
    ///   - face: The face it was compared with; nil if there was none.
    private func finishScan(_ step: FaceScan.Step, face: FaceTemplate?) {
        // The camera and the light go off first.
        parts.camera.stop()
        // The light would be in the way.
        endLight()
        // Noted, without how similar the face was. macOS keeps notices, so they can be read hours later.
        context.logger.notice("face scan ended: \(String(describing: step), privacy: .public)")
        // It was the user.
        if step == .passed, let face {
            // Until somebody takes it back.
            let permit = TypingPermit()
            // So that it can be.
            self.permit = permit
            // When, since this doesn't count for long.
            let passed = ContinuousClock.now
            // Said. It isn't success yet: the Mac is still locked.
            say(.unlocking)
            // And unlocked; the task goes on.
            context.resources.task { [weak self] in await self?.unlock(with: face, passed: passed, permit: permit) }
        } else {
            // Somebody was there who isn't the user, or didn't look alive.
            if step != .failed(.nobody) { refusals += 1 }
            // Nothing to compare with, now or later.
            if step == .failed(.outdated), trouble == nil { trouble = .face }
            // Settings says so.
            updateState()
            // The island's message stays for a moment.
            say(.unsure, for: timing.messageLength)
        }
        // The scan is over.
        if let scanToken { context.resources.release(scanToken) }
        // Forgotten.
        scanToken = nil
    }

    /// Ends a running scan without a result, and typing as well.
    private func endScan() {
        // And one that was about to start.
        alarm.cancel()
        // Not one more key.
        permit?.revoke()
        // Whoever was looked at had a try. Otherwise nobody would run out of them.
        if scanToken != nil, hasSeenSomebody { refusals += 1 }
        // Noted, so a lock with a scan and no result isn't a riddle.
        if scanToken != nil { context.logger.notice("face scan broken off, typing \(self.isTyping())") }
        // The task.
        if let scanToken { context.resources.release(scanToken) }
        // Forgotten.
        scanToken = nil
        // Off.
        parts.camera.stop()
        // Dark again.
        endLight()
        // Gone from the island.
        hideActivity()
    }

    // MARK: Unlocking

    /// Whether a scan has passed and what follows from it isn't over yet.
    private var isUnlocking: Bool { permit?.isValid ?? false }

    /// What keeps the password from being read and typed right now, or the lock screen from being clicked;
    /// nil when the window is open, nobody types, and the lock screen has the keyboard.
    /// - Parameter permit: Ends it from outside.
    private func obstacle(_ permit: TypingPermit) -> UnlockObstacle? {
        // The window as it is now.
        updateState()
        // Unlocked, by a finger for example.
        guard context.screenLock.isLocked else { return .unlocked }
        // By hand.
        guard !isTyping() else { return .typing }
        // The display, the screen saver, or the feature.
        guard permit.isValid, !Task.isCancelled else { return .calledOff }
        // The window or a permission.
        guard model.state == .ready else { return .notReady }
        // The rest is up to the window server.
        return parts.session.state().obstacle
    }

    /// Says why no password was typed after a scan that passed.
    /// - Parameters:
    ///   - reason: What was in the way.
    ///   - permit: What let it be typed.
    private func giveUp(_ reason: UnlockObstacle, _ permit: TypingPermit) {
        // Noted.
        context.logger.notice("face unlock typed nothing, or not all of it: \(reason.rawValue, privacy: .public)")
        // Another scan has passed meanwhile, and the island is about that one.
        guard self.permit === permit else { return }
        // What the user can do about it.
        switch reason {
        // The Mac is unlocked, somebody types already, or nobody is looking.
        case .unlocked, .elsewhere, .typing, .calledOff: hideActivity()
        // The password by hand.
        default: say(.stillLocked, for: timing.hintLength)
        }
    }

    /// Reads the password and types it into the lock screen, once.
    /// - Parameters:
    ///   - face: The face that was recognized. The password has to belong to it.
    ///   - passed: When it was recognized.
    ///   - permit: Lets it be typed, until somebody takes it back.
    private func unlock(with face: FaceTemplate, passed: ContinuousClock.Instant, permit: TypingPermit) async {
        // Whatever comes of it, a new scan has to pass after this one.
        defer { permit.revoke() }
        // The password field, which macOS may have taken the keyboard from.
        let finder = PasswordFieldFinder(
            pointer: parts.pointer, timing: timing, obstacle: { [self] in obstacle(permit) },
            askForClick: { [self] in say(.needsClick) },
            note: { [context] in context.logger.notice("face unlock: \($0, privacy: .public)") })
        // There, or not in the time that a scan counts.
        switch await finder.find(until: passed + timing.passLength) {
        // Not.
        case .notFound(let reason): return giveUp(reason, permit)
        // There.
        case .found(let way):
            // Noted, with how long it took.
            context.logger.notice(
                "face unlock: \(way.rawValue, privacy: .public), \(Self.milliseconds(since: passed)) ms after the scan")
        }
        // Said again, if a click was asked for.
        say(.unlocking)
        // Never again for this lock, whatever happens now.
        hasTyped = true
        // No key press starts anything.
        stopWatchingKeys()
        // What may be in the field: everything typed since the lock, and one for the key that shows it.
        let deletes = Int(min(parts.keys.keys() &- keysAtLock, UInt32(PasswordTyper.mostDeletes))) + 1
        // The Keychain and the keyboard are used away from the main thread.
        let vault = parts.vault
        // Read right before it's typed, and only if it still belongs to this face.
        let password = await Task.detached(priority: .userInitiated) { vault.password(for: face) }.value
        // It's gone, or somebody changed what's stored.
        guard let password else {
            // Settings says so.
            trouble = .everything
            // Also after a restart: nothing is typed before the password was checked and the face scanned.
            context.settings[FaceUnlockSettings.needsPassword] = true
            // Shown there.
            updateState()
            // Noted.
            context.logger.notice("face unlock paused: what's stored can't be used")
            // Nothing to wait for.
            return giveUp(.unusable, permit)
        }
        // The Keychain took a moment, so everything is looked at again.
        if let reason = obstacle(permit) {
            // Not needed.
            password.wipe()
            // Nothing to wait for.
            return giveUp(reason, permit)
        }
        // Until it's shown to work, it counts as wrong, also if the app or the Mac goes down now.
        context.settings[FaceUnlockSettings.needsPassword] = true
        // What will show it.
        proof = Proof(passed: passed, began: .now)
        // Types only into the lock screen.
        let typer = PasswordTyper(keys: parts.keys, session: parts.session)
        // Typed and wiped.
        let result = await Task.detached(priority: .userInitiated) {
            // Away from the main thread.
            await typer.type(password, clearing: deletes, permit: permit)
        }.value
        // Return wasn't pressed, so nothing was tried.
        if case .stopped(let reason) = result {
            // Nothing to show.
            proof = nil
            // As before.
            context.settings[FaceUnlockSettings.needsPassword] = false
            // Shown in Settings.
            updateState()
            // Nothing to wait for.
            return giveUp(reason, permit)
        }
        // Noted, without how long it was.
        context.logger.notice(
            "face unlock: typed, with Return, \(Self.milliseconds(since: passed)) ms after the scan")
        // The Mac should be unlocked in a moment. It may be already.
        guard proof != nil else { return }
        // If not, it was wrong.
        unlockAlarm.arm(at: .now + timing.unlockLength) { [weak self] in self?.passwordFailed() }
        // Until our own keys have arrived.
        try? await Task.sleep(for: timing.keyDelay)
        // Any key after this is the user's.
        proof?.keys = parts.keys.keys()
    }

    /// The Mac was unlocked: was it the password that was typed?
    ///
    /// Only an unlock within a few seconds counts, without a key pressed in between. Whoever unlocks the Mac
    /// by hand after a wrong password would hide otherwise that it was wrong, and it would be typed again
    /// at every lock. A finger on the sensor in those seconds can't be told apart.
    /// - Returns: Whether it was.
    private func settleProof() -> Bool {
        // Nothing to notice any more.
        unlockAlarm.cancel()
        // Something was typed.
        guard let proof else { return false }
        // Settled, one way or the other.
        self.proof = nil
        // Soon enough.
        let isSoon = ContinuousClock.now - proof.began <= timing.unlockLength + timing.typingLength
        // Nobody pressed a key. An unlock right after Return leaves no time for one.
        let isAlone = proof.keys.map { $0 == parts.keys.keys() } ?? true
        // Noted, one way or the other.
        context.logger.notice(
            "face unlock: the Mac is unlocked, \(Self.milliseconds(since: proof.passed)) ms after the scan, right after typing \(isSoon && isAlone)"
        )
        // Not certain.
        guard isSoon, isAlone else { return false }
        // It works.
        context.settings[FaceUnlockSettings.needsPassword] = false
        // It was.
        return true
    }

    /// How long ago something was, for the log.
    /// - Parameter instant: When.
    private static func milliseconds(since instant: ContinuousClock.Instant) -> Int {
        // Whole ones.
        Int((ContinuousClock.now - instant) / .milliseconds(1))
    }

    /// The Mac is still locked after the password was typed: it's probably an old one. It isn't typed
    /// again before the user checked it.
    private func passwordFailed() {
        // Not proven, whatever unlocks the Mac later.
        proof = nil
        // Shown in Settings.
        updateState()
        // The user has to do it.
        say(.stillLocked, for: timing.hintLength)
        // Noted.
        context.logger.notice("face unlock paused: the password didn't unlock the Mac")
    }

    // MARK: The island and the light

    /// Says in the island how far it is.
    /// - Parameters:
    ///   - phase: How far.
    ///   - length: How long that stays; nil until something else is said.
    private func say(_ phase: FaceUnlockModel.Phase, for length: Duration? = nil) {
        // Shown.
        model.phase = phase
        // With room for a sentence, if there is one.
        showActivity()
        // The message before this one has had its time.
        messageAlarm.cancel()
        // Until something ends it.
        guard let length else { return }
        // Then it goes.
        messageAlarm.arm(at: .now + length) { [weak self] in self?.hideActivity() }
    }

    /// Puts the scan into the island on the lock screen.
    private func showActivity() {
        // The island has to be there. On the unlocked Mac it's there anyway.
        if islandToken == nil, context.screenLock.isLocked {
            // For as long as there's something to say.
            islandToken = context.resources.own(context.screenLock.requestIsland())
        }
        // The camera's light is on, so the island says why.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: .faceUnlock, wingWidth: 92,
                leading: { [model] in FaceUnlockSymbol(model: model) },
                trailing: { [model] in FaceUnlockWord(model: model) },
                minimal: { [model] in FaceUnlockSymbol(model: model) },
                belowHeight: model.phase.hint == nil ? 0 : FaceUnlockHint.height,
                below: { [model] in AnyView(FaceUnlockHint(model: model)) }, showsWhenLocked: true))
    }

    /// Takes the scan out of the island.
    private func hideActivity() {
        // No message to take away later.
        messageAlarm.cancel()
        // Not there any more.
        context.hideActivity(id: Self.activityID)
        // The island may go.
        if let islandToken { context.resources.release(islandToken) }
        // Forgotten.
        islandToken = nil
    }

    /// Whether the light is on.
    var isLit: Bool { lightToken != nil }

    /// Whether a scan runs, or one has passed and hasn't unlocked the Mac yet.
    var isWorking: Bool { scanToken != nil || isUnlocking || proof != nil }

    /// Lights up the edges of the screen.
    /// - Parameter place: Over the lock screen or the desktop.
    func light(on place: FaceLightPlace) {
        // Once, and only if it's wanted.
        guard lightToken == nil, context.settings[FaceUnlockSettings.screenLight], let screen = NSScreen.screens.first
        else { return }
        // Bright edges; the middle stays clear, and clicks go through.
        let window = LockScreenWindow(
            frame: screen.frame, takesClicks: false, screenLock: context.screenLock, settings: context.settings,
            content: AnyView(FaceLightView()))
        // Closed with everything else.
        lightToken = context.resources.own(window)
        // On.
        parts.lighting(window, place)
    }

    /// Turns the light off.
    func endLight() {
        // The window closes.
        if let lightToken { context.resources.release(lightToken) }
        // Forgotten.
        lightToken = nil
    }

    // MARK: Messages

    /// Says that Touch ID is needed when the app was opened, once, and only where the user can see it. On a
    /// locked Mac nothing is said, since anybody could read there that Face Unlock is in use; `remind` does it
    /// after the unlock.
    private func askAtStart() {
        // The screen.
        let lock = context.screenLock
        // Not said yet and not waiting to be shown, only Touch ID is missing, and somebody can be there to read it.
        guard parts.startNote.isDue, ask == nil, model.state == .needsConfirmation, !lock.isLocked, !lock.isSaverOn,
            !lock.isDisplayAsleep
        else { return }
        // On the island.
        askAbout(.touchID, isReminder: false)
    }

    /// Shows the message with the button for what's missing. The message itself never opens macOS's dialog, the setup
    /// or the camera.
    /// - Parameters:
    ///   - need: What's missing.
    ///   - isReminder: Whether it's the one after an unlock.
    private func askAbout(_ need: FaceUnlockNeed, isReminder: Bool) {
        // One at a time.
        stopAsking()
        // To know its clicks, and to take it down.
        let id = UUID()
        // Until it's answered.
        ask = (id, need, isReminder)
        // The words and the buttons.
        let card = IslandPopupCard(size: FaceUnlockCard.size) { [weak self] in
            // Nothing without the feature.
            self?.card(id, for: need)
        }
        // It waits for the greeting and other cards, for the padlock's last movement after an unlock, and for the
        // island if something hides it. A Focus doesn't hold it: afterwards it could be one line of many, without its
        // button, or not true any more.
        context.showPopup(
            IslandPopup(
                systemImage: "person.fill.viewfinder", title: need.title, duration: Self.askLength,
                alert: .other, importance: .urgent, card: card, waitsItsTurn: true, id: id))
    }

    /// The view of a message.
    /// - Parameters:
    ///   - id: The message.
    ///   - need: What it asks for.
    func card(_ id: UUID, for need: FaceUnlockNeed) -> FaceUnlockCard {
        // Both buttons end it.
        FaceUnlockCard(
            need: need,
            act: { [weak self] in
                // The first click counts. Another one while the card fades would open a second dialog.
                guard let self, ask?.id == id else { return }
                // The card is done, whatever the user does next.
                stopAsking()
                // The same as the button in Settings.
                act(on: need)
            },
            close: { [weak self] in
                // Only this message.
                guard let self, ask?.id == id else { return }
                // Not now.
                stopAsking()
            },
            shown: { [weak self] in
                // Only this message.
                guard let self, let ask, ask.id == id else { return }
                // Said, for this start of the app.
                if need == .touchID { parts.startNote.settle() }
                // Once after an unlock is enough. If the Mac is locked before anybody saw it, it comes again.
                if ask.isReminder { reminded = need }
            })
    }

    /// Does what the button in Settings does about something that's missing.
    /// - Parameter need: What's missing.
    private func act(on need: FaceUnlockNeed) {
        // One each.
        switch need {
        // macOS's dialog.
        case .touchID: Task { await confirm() }
        // The setup, without the beginning.
        case .password: openSetup(.password)
        // Only the face.
        case .face: openSetup(.face)
        // From the beginning.
        case .setup: openSetup(.everything)
        }
    }

    /// Takes the message with the button down, wherever it is or waits.
    private func stopAsking() {
        // None.
        guard let ask else { return }
        // Its buttons don't do anything from now on.
        self.ask = nil
        // Away.
        context.dismissPopup(id: ask.id)
    }

    /// Says after an unlock what's missing. It counts as said once the card is on screen.
    private func remind() {
        // Something the user can do, and that wasn't said before.
        guard let need = FaceUnlockNeed(model.state), need != reminded else { return }
        // On the island, with the button.
        askAbout(need, isReminder: true)
    }

    // MARK: The setup

    /// Opens the setup window.
    /// - Parameter purpose: Everything, or only a part of it.
    func openSetup(_ purpose: FaceSetupModel.Purpose) {
        // One at a time, and not on a locked Mac.
        guard setupToken == nil, !context.screenLock.isLocked else { return }
        // The message on the island is answered, wherever this was opened. Its button would do nothing now.
        stopAsking()
        // A model of its own, which forgets the password when it goes.
        let model = FaceSetupModel(purpose: purpose, feature: self)
        // The window.
        let window = FaceSetupWindow(model: model) { [weak self] in self?.closeSetup() }
        // Closed with the feature.
        setupToken = context.resources.track(.window) {
            // The camera goes off and the password is wiped.
            model.end()
            // And the window goes.
            window.close()
        }
        // To the front.
        parts.opening(window, purpose)
    }

    /// Closes the setup window.
    func closeSetup() {
        // The window and its model.
        if let setupToken { context.resources.release(setupToken) }
        // Forgotten.
        setupToken = nil
    }

    /// Stores what the setup found out. The user has just confirmed with Touch ID.
    ///
    /// The face is always one that was scanned a moment ago. A new password is never stored with the face
    /// that's there: any program can replace what's in the Keychain, and somebody else's face would get the
    /// user's password that way. The other way round nothing is lost: a password that was replaced opens
    /// nothing.
    /// - Parameters:
    ///   - password: The checked password; nil when it didn't change.
    ///   - template: The face from this setup.
    /// - Returns: Whether everything was stored.
    func store(password: SecretBytes?, template: FaceTemplate) async -> Bool {
        // The Keychain may take a moment.
        let vault = parts.vault
        // The password is only read inside the window.
        let mayRead = authorization.isOpen(at: .now)
        // Both together.
        let isStored = await Task.detached {
            // Both are new.
            if let password { return vault.save(password: password, face: template) }
            // Only the face is new, so the password that's there is read with the old one.
            guard mayRead, let face = vault.face(), let old = vault.password(for: face) else { return false }
            // Not needed afterwards.
            defer { old.wipe() }
            // The old password with the new face.
            return vault.save(password: old, face: template)
        }.value
        // Half a setup is none.
        guard isStored else {
            // Removed again.
            await remove()
            // It didn't work.
            return false
        }
        // The password was checked a moment ago.
        if password != nil { context.settings[FaceUnlockSettings.needsPassword] = false }
        // Both were stored a moment ago, and a new face fits this macOS.
        trouble = nil
        // Stored.
        context.settings[FaceUnlockSettings.isSetUp] = true
        // Ready, perhaps.
        updateState()
        // It worked.
        return true
    }
}
