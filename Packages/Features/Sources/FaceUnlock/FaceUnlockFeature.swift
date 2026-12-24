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
        /// The user was recognized.
        case recognized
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
    /// Knows whether the lock screen's password field has the keyboard.
    var session: any LoginSessionReading
    /// Whether macOS can compute the numbers that describe a face.
    var printing: @MainActor () -> BridgeAvailability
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
            camera: SystemFaceCamera(), keys: LockScreenKeys(), session: LoginSessionBridge(),
            printing: { FacePrintBridge.availability() })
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
}

/// FACE-01 to FACE-03: unlocks the Mac when the camera sees its user.
///
/// It's a convenience and not a security feature, and says so before it's set up. The rules it keeps are
/// written down with their reasons in `docs/adr/0009-face-unlock.md`.
@MainActor
final class FaceUnlockFeature: Feature {
    /// The identifier. `OnlyFeature` stores it too.
    static let id: FeatureID = "faceUnlock"
    /// The name.
    static var displayName: String {
        // Localized.
        String(localized: "Face Unlock", bundle: .module)
    }
    /// What it does, in a sentence.
    static var summary: String {
        // Localized. It names the limit right away.
        String(
            localized:
                "Unlocks your Mac when the camera recognizes you. A convenience, not security: a good photo or video might pass.",
            bundle: .module)
    }
    /// The camera, and typing the password.
    static var requiredPermissions: Set<Permission> {
        // Both.
        [.camera, .accessibility]
    }

    /// The one that runs, for the settings page.
    private(set) static weak var running: FaceUnlockFeature?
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
    /// Lets the password be typed; taken back when something ends it.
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
    /// Whether the user was told that something is missing. Once is enough.
    private var hasReminded = false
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
    /// Starts a scan after a wake, and takes the island's message away.
    private let alarm = DeadlineAlarm()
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
        // For the settings page.
        Self.running = self
        // The permissions show up in Settings.
        context.permissions.register(.camera)
        // Locked, unlocked, asleep, awake.
        context.resources.own(context.screenLock.follow { [weak self] event in self?.lockChanged(event) })
        // A permission came or went.
        context.resources.own(context.permissions.onChange { [weak self] in self?.updateState() })
        // Stopping takes these with it.
        context.resources.track(.timer) { [alarm, unlockAlarm] in
            // No scan any more.
            alarm.cancel()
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
                    id: "faceUnlock.confirm", title: String(localized: "Confirm Face Unlock", bundle: .module),
                    systemImage: "touchid", keywords: ["face", "unlock", "touch id"]
                ) { Task { await self?.confirm() } }
            ]
        }
        // What it can do.
        updateState()
        // Note the start.
        context.logger.info("face unlock started")
    }

    /// Turns everything off. What's in the Keychain stays until the user removes it.
    func stop() async {
        // The window closes with the feature.
        authorization.close()
        // Not one more key.
        permit?.revoke()
        // The camera, the light, the watchers and the setup.
        context.resources.releaseAll()
        // The island.
        context.hideActivity(id: Self.activityID)
        // Forgotten.
        (scanToken, keyToken, islandToken, lightToken, setupToken) = (nil, nil, nil, nil, nil)
        // Not running.
        if Self.running === self { Self.running = nil }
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
    }

    /// Asks for Touch ID and opens the window.
    /// - Returns: Whether it's open.
    @discardableResult
    func confirm() async -> Bool {
        // Something to open it for, and somebody who's there.
        guard context.settings[FaceUnlockSettings.isSetUp], !context.screenLock.isLocked else { return false }
        // Asked by the system.
        let isConfirmed = await parts.owner.confirm(
            reason: String(localized: "keep using Face Unlock on this Mac", bundle: .module))
        // Only a yes counts, and only if the Mac wasn't locked meanwhile.
        guard isConfirmed, !context.screenLock.isLocked else { return false }
        // Open.
        openWindow()
        // It is.
        return true
    }

    /// Opens the re-authorization window. The user has just confirmed with Touch ID.
    func openWindow() {
        // As long as the settings say.
        authorization.open(days: context.settings[FaceUnlockSettings.authorizationDays], at: .now)
        // The next time it closes is news again.
        hasReminded = false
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
            lockedAt = .now
            // Nothing tried yet.
            (scans, refusals, hasTyped) = (0, 0, false)
            // What's typed from now on is in the password field.
            keysAtLock = parts.keys.keys()
            // The setup has no business on a locked Mac.
            closeSetup()
            // Ready for a key press.
            watchKeys()
        // Unlocked, by whomever.
        case .unlocked:
            // It worked, if it was us.
            settleProof()
            // Nothing to look for.
            endScan()
            // Nor to wait for.
            stopWatchingKeys()
            // Not locked.
            lockedAt = nil
            // The window may have closed.
            updateState()
            // Said once per unlock.
            remind()
        // Somebody woke the Mac.
        case .displaysWoke, .saverStopped:
            // A key press may follow.
            watchKeys()
            // Look, once the lock screen is there.
            if context.screenLock.isLocked, context.settings[FaceUnlockSettings.scansOnWake] {
                // Soon.
                alarm.arm(at: .now + timing.wakeDelay) { [weak self] in self?.scan() }
            }
        // Nobody can be seen, or nobody is looking.
        case .displaysSlept, .saverStarted:
            // The camera goes off.
            endScan()
            // And nothing runs.
            stopWatchingKeys()
        }
    }

    /// Whether a scan may start now.
    private func canScan() -> Bool {
        // The window, the permissions and what this macOS can do, as they are now.
        updateState()
        // Everything has to be in order.
        guard model.state == .ready, context.screenLock.isLocked, !context.screenLock.isDisplayAsleep,
            !context.screenLock.isSaverOn, !hasTyped, scanToken == nil, scans < Self.mostScans,
            refusals < Self.mostRefusals, let lockedAt, ContinuousClock.now - lockedAt >= timing.quietAfterLock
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

    /// Looks at the key counters once.
    private func lookAtKeys() {
        // What they say.
        let verdict = keyRule.look(
            keys: parts.keys.keys(), modifiers: parts.keys.modifiers(),
            at: ProcessInfo.processInfo.systemUptime)
        // Each of them.
        switch verdict {
        // One key: look. If it's the first letter of the password, the second one ends it.
        case .scan: scan(slack: 1)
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
        guard canScan() else { return }
        // Counted.
        scans += 1
        // Keys that come after this are somebody typing.
        (keysAtScan, keySlack) = (parts.keys.keys(), slack)
        // Nobody yet.
        hasSeenSomebody = false
        // Shown.
        model.phase = .looking
        // On the lock screen.
        showActivity()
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
        // It was the user.
        if step == .passed, let face {
            // Said.
            model.phase = .recognized
            // And unlocked; the task goes on.
            context.resources.task { [weak self] in await self?.unlock(with: face) }
        } else {
            // Said.
            model.phase = .unsure
            // Somebody was there who isn't the user, or didn't look alive.
            if step != .failed(.nobody) { refusals += 1 }
            // Nothing to compare with, now or later.
            if step == .failed(.outdated), trouble == nil { trouble = .face }
            // Settings says so.
            updateState()
            // The island's message stays for a moment.
            alarm.arm(at: .now + timing.messageLength) { [weak self] in self?.hideActivity() }
        }
        // Noted, without how similar the face was.
        context.logger.info("face scan ended: \(String(describing: step), privacy: .public)")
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

    /// Whether the password may be read and typed right now: the window is open, nobody types, and the lock
    /// screen has the keyboard.
    private func mayUnlock() -> Bool {
        // The window as it is now.
        updateState()
        // All of it.
        return !Task.isCancelled && model.state == .ready && context.screenLock.isLocked && !isTyping()
            && parts.session.state().takesPassword
    }

    /// Reads the password and types it into the lock screen, once.
    /// - Parameter face: The face that was recognized. The password has to belong to it.
    private func unlock(with face: FaceTemplate) async {
        // For the first time, and everything is in order.
        guard !hasTyped, mayUnlock() else { return hideActivity() }
        // Never again for this lock, whatever happens now.
        hasTyped = true
        // Until somebody takes it back.
        let permit = TypingPermit()
        // So that it can be.
        self.permit = permit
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
            return hideActivity()
        }
        // The Keychain took a moment, so everything is looked at again.
        guard permit.isValid, mayUnlock() else {
            // Not needed.
            password.wipe()
            // Nothing to wait for.
            return hideActivity()
        }
        // Until it's shown to work, it counts as wrong, also if the app or the Mac goes down now.
        context.settings[FaceUnlockSettings.needsPassword] = true
        // What will show it.
        proof = Proof(began: .now)
        // Types only into the lock screen.
        let typer = PasswordTyper(keys: parts.keys, session: parts.session)
        // Typed and wiped.
        let result = await Task.detached(priority: .userInitiated) {
            // Away from the main thread.
            await typer.type(password, clearing: deletes, permit: permit)
        }.value
        // Noted, without how long it was.
        context.logger.info("face unlock typed: \(String(describing: result), privacy: .public)")
        // Return wasn't pressed, so nothing was tried.
        guard result == .typed else {
            // Nothing to show.
            proof = nil
            // As before.
            context.settings[FaceUnlockSettings.needsPassword] = false
            // Shown in Settings.
            updateState()
            // Nothing to wait for.
            return hideActivity()
        }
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
    private func settleProof() {
        // Nothing to notice any more.
        unlockAlarm.cancel()
        // Something was typed.
        guard let proof else { return }
        // Settled, one way or the other.
        self.proof = nil
        // Soon enough.
        let isSoon = ContinuousClock.now - proof.began <= timing.unlockLength + timing.typingLength
        // Nobody pressed a key. An unlock right after Return leaves no time for one.
        let isAlone = proof.keys.map { $0 == parts.keys.keys() } ?? true
        // It works.
        if isSoon, isAlone { context.settings[FaceUnlockSettings.needsPassword] = false }
    }

    /// The Mac is still locked after the password was typed: it's probably an old one. It isn't typed
    /// again before the user checked it.
    private func passwordFailed() {
        // Not proven, whatever unlocks the Mac later.
        proof = nil
        // Shown in Settings.
        updateState()
        // Gone from the island.
        hideActivity()
        // Noted.
        context.logger.notice("face unlock paused: the password didn't unlock the Mac")
    }

    // MARK: The island and the light

    /// Puts the scan into the island on the lock screen.
    private func showActivity() {
        // The island has to be there.
        if islandToken == nil { islandToken = context.resources.own(context.screenLock.requestIsland()) }
        // The camera's light is on, so the island says why.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: .faceUnlock, wingWidth: 92,
                leading: { [model] in FaceUnlockSymbol(model: model) },
                trailing: { [model] in FaceUnlockWord(model: model) },
                minimal: { [model] in FaceUnlockSymbol(model: model) }, showsWhenLocked: true))
    }

    /// Takes the scan out of the island.
    private func hideActivity() {
        // Not there any more.
        context.hideActivity(id: Self.activityID)
        // The island may go.
        if let islandToken { context.resources.release(islandToken) }
        // Forgotten.
        islandToken = nil
    }

    /// Whether the light is on.
    var isLit: Bool { lightToken != nil }

    /// Whether a scan runs, or a typed password hasn't unlocked the Mac yet.
    var isWorking: Bool { scanToken != nil || proof != nil }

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

    /// Says after an unlock that Touch ID or a new password is needed.
    private func remind() {
        // Only for what the user has to do.
        let title: String? =
            switch model.state {
            // The window closed.
            case .needsConfirmation: String(localized: "Face Unlock is waiting for Touch ID", bundle: .module)
            // The password didn't work.
            case .needsPassword: String(localized: "Face Unlock needs your password again", bundle: .module)
            // The face is of no use.
            case .needsFace: String(localized: "Face Unlock has to scan your face again", bundle: .module)
            // Nothing can be read.
            case .needsSetup: String(localized: "Face Unlock has to be set up again", bundle: .module)
            // Nothing to say.
            case .notSetUp, .unsupported, .needsPermission, .ready: nil
            }
        // Nothing, or it was said before.
        guard let title, !hasReminded else { return }
        // Once.
        hasReminded = true
        // In the island. Settings and the palette have the button.
        context.showPopup(IslandPopup(systemImage: "person.fill.viewfinder", title: title, duration: 4, alert: .other))
    }

    // MARK: The setup

    /// Opens the setup window.
    /// - Parameter purpose: Everything, or only a part of it.
    func openSetup(_ purpose: FaceSetupModel.Purpose) {
        // One at a time, and not on a locked Mac.
        guard setupToken == nil, !context.screenLock.isLocked else { return }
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
        window.show()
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
