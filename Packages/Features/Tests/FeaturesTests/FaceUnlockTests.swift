// Foundation provides dates.
import Foundation
// NotchKit provides the services.
import NotchKit
// QuartzCore provides layers.
import QuartzCore
// SystemBridge provides the doubles for the lock screen and the keyboard.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import FaceUnlock

/// A camera that plays made-up frames. The real one is never used in tests.
@MainActor
private final class MadeUpCamera: FaceCamera {
    /// What it sees; nil when there's no camera.
    var frames: [FaceSample]? = MadeUpFaces.blinking
    /// Whether the stream stays open after the last frame, like a real camera's.
    var staysOn = false
    /// Runs after a frame was sent, with its number.
    var onFrame: (@MainActor (Int) async -> Void)?
    /// How often it was turned on.
    private(set) var starts = 0
    /// Whether it's on.
    private(set) var isOn = false
    /// Sends the frames.
    private var sender: Task<Void, Never>?
    /// Nothing to see.
    var previewLayer: CALayer? { nil }

    /// None.
    func choices() -> [FaceCameraChoice] { [] }

    /// Plays the frames.
    func start(id: String, ratesQuality: Bool) async -> AsyncStream<FaceSample>? {
        // Counted.
        starts += 1
        // No camera.
        guard let frames else { return nil }
        // On.
        isOn = true
        // The stream.
        let (stream, continuation) = AsyncStream.makeStream(of: FaceSample.self)
        // One after another.
        sender = Task { [onFrame, staysOn] in
            // Each frame.
            for (index, frame) in frames.enumerated() {
                // Turned off.
                guard !Task.isCancelled else { break }
                // Sent.
                continuation.yield(frame)
                // The test may do something in between.
                await onFrame?(index)
                // Others get a turn.
                await Task.yield()
            }
            // Over, unless it stays on.
            if !staysOn || Task.isCancelled { continuation.finish() }
        }
        // To the feature.
        return stream
    }

    /// Off.
    func stop() {
        // Off.
        isOn = false
        // No more frames.
        sender?.cancel()
        // Forgotten.
        sender = nil
    }
}

/// Answers as told, and remembers how often it was asked.
private final class MadeUpOwner: OwnerConfirming, @unchecked Sendable {
    /// The answer. Only changed on the main actor, before it's asked.
    var answer = true

    /// Answers.
    func confirm(reason: String) async -> Bool { answer }
}

/// Knows one made-up password.
private struct MadeUpPasswords: PasswordChecking {
    /// The right one. It isn't anybody's.
    static let right = "correct-horse-battery-staple"

    /// Compares.
    func check(_ password: SecretBytes) async -> PasswordCheck {
        // With the made-up one.
        password.withBytes { Array($0) } == Array(Self.right.utf8) ? .right : .wrong
    }
}

/// Face Unlock from the lock to the last key, with a made-up password, a Keychain in memory, a camera that
/// plays frames and a keyboard that only takes notes.
@MainActor
@Suite("Face Unlock", .serialized)
struct FaceUnlockTests {
    /// Everything a test needs.
    @MainActor
    private struct Bench {
        /// The services.
        let harness: FeatureHarness
        /// The Keychain.
        let vault = MemoryFaceVault()
        /// The camera.
        let camera = MadeUpCamera()
        /// Touch ID.
        let owner = MadeUpOwner()
        /// The keyboard.
        let keys: MemoryLockScreenKeys
        /// The feature.
        let feature: FaceUnlockFeature

        /// Sets the bench up.
        /// - Parameters:
        ///   - isSetUp: Whether a face and a password are stored.
        ///   - onKey: Runs after each typed key.
        init(
            isSetUp: Bool = true,
            onKey: @escaping @Sendable (MemoryLoginSession, MemoryLockScreenKeys.Key) -> Void = { _, _ in }
        ) async throws {
            // The camera is allowed.
            let permissions = await TestPermissions(granted: [.camera]).center(knowing: [.camera])
            // The services.
            harness = FeatureHarness(FaceUnlockFeature.id, permissions: permissions)
            // The window server.
            let session = harness.session
            // The keyboard.
            keys = MemoryLockScreenKeys { key in onKey(session, key) }
            // Fast.
            var timing = FaceUnlockTiming()
            // At once.
            (timing.wakeDelay, timing.quietAfterLock) = (.milliseconds(5), .zero)
            // Soon.
            (timing.unlockLength, timing.messageLength) = (.milliseconds(60), .milliseconds(20))
            // The parts.
            let parts = FaceUnlockParts(
                vault: vault, passwords: MadeUpPasswords(), owner: owner, camera: camera, keys: keys,
                session: session, printing: { .available })
            // The feature.
            feature = FaceUnlockFeature(context: harness.context, parts: parts, timing: timing)
            // Something stored.
            if isSetUp {
                // The password.
                _ = vault.savePassword(SecretBytes(typed: MadeUpPasswords.right))
                // The face.
                _ = vault.saveTemplate(MadeUpFaces.template)
                // Noted.
                harness.settings[FaceUnlockSettings.isSetUp] = true
            }
            // Running.
            try await feature.start()
        }

        /// Locks or unlocks the made-up Mac.
        /// - Parameters:
        ///   - locked: Which of the two.
        ///   - hasKeyboard: Whether the password field has the keyboard.
        func set(locked: Bool, hasKeyboard: Bool = true) {
            // The window server first.
            harness.session.set(LoginSessionState(isLocked: locked, lockScreenHasKeyboard: locked && hasKeyboard))
            // Then the announcement.
            harness.screenLock.receive(locked ? .locked : .unlocked)
        }

        /// Lets the made-up display sleep and wakes it up.
        func wake() {
            // Dark first. A display that's on can't wake up.
            harness.screenLock.receive(.displaysSlept)
            // Then bright.
            harness.screenLock.receive(.displaysWoke)
        }

        /// Everything that was typed as text.
        var text: String {
            // Joined.
            keys.typed.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
        }

        /// Waits until no scan runs any more and everything that follows one is over.
        func settle() async {
            // The camera is off.
            _ = await harness.eventually { !camera.isOn }
            // And whatever comes after.
            try? await Task.sleep(for: .milliseconds(120))
        }
    }

    /// Waking the locked Mac turns the camera on, and the user's blinking face unlocks it, once.
    @Test func unlocksForTheUser() async throws {
        // Everything stored. Return unlocks the made-up Mac.
        let bench = try await Bench { session, key in
            // Like the real one.
            if key == .enter { session.set(LoginSessionState(isLocked: false)) }
        }
        // Touch ID.
        #expect(await bench.feature.confirm() && bench.feature.model.state == .ready)
        // Locked. Nothing happens.
        bench.set(locked: true)
        // The camera stays off.
        #expect(bench.camera.starts == 0)
        // Somebody wakes the display.
        bench.wake()
        // The password was typed.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // First Delete, for whatever was in the field, then the password in two pieces, then Return.
        #expect(bench.keys.typed.first == .delete && bench.text == MadeUpPasswords.right)
        // Once.
        #expect(bench.keys.typed.count { $0 == .enter } == 1 && bench.vault.passwordReads == 1)
        // The camera is off.
        #expect(!bench.camera.isOn)
        // Announced.
        bench.set(locked: false)
        // After a while.
        await bench.settle()
        // It worked, so nothing is wrong with the password.
        #expect(!bench.harness.settings[FaceUnlockSettings.needsPassword])
        // Nothing is left in the island.
        #expect(bench.harness.activities.activity(id: FaceUnlockFeature.activityID) == nil)
        // Nor wanted there.
        #expect(!bench.harness.screenLock.wantsIsland)
        // Stopped.
        await bench.feature.stop()
        // Clean.
        #expect(bench.harness.context.resources.isEmpty)
    }

    /// Without Touch ID nothing is scanned and the password isn't read. The same after a restart, since the
    /// window is only in memory.
    @Test func needsTouchID() async throws {
        // Everything stored.
        let bench = try await Bench()
        // The user says no.
        bench.owner.answer = false
        // Closed.
        #expect(await !bench.feature.confirm() && bench.feature.model.state == .needsConfirmation)
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // After a while.
        await bench.settle()
        // Nothing.
        #expect(bench.camera.starts == 0 && bench.vault.passwordReads == 0 && bench.keys.typed.isEmpty)
        // Not on a locked Mac either.
        bench.owner.answer = true
        // No.
        #expect(await !bench.feature.confirm())
        // Unlocked by hand.
        bench.set(locked: false)
        // Said once.
        #expect(bench.harness.popups.popups.count == 1)
        // Now it's open.
        #expect(await bench.feature.confirm())
        // Off and on again.
        await bench.feature.stop()
        // As after a restart.
        try await bench.feature.start()
        // Closed.
        #expect(bench.feature.model.state == .needsConfirmation)
        // Stopped.
        await bench.feature.stop()
    }

    /// The password is only typed while the login window itself has the keyboard.
    @Test func typesOnlyIntoTheLockScreen() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Locked, but something else has the keyboard.
        bench.set(locked: true, hasKeyboard: false)
        // Awake.
        bench.wake()
        // The scan ran.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // After a while.
        await bench.settle()
        // The password wasn't even read.
        #expect(bench.keys.typed.isEmpty && bench.vault.passwordReads == 0)
        // Stopped.
        await bench.feature.stop()
    }

    /// If the Mac is unlocked while the password is being typed, typing stops at once, without Return.
    @Test func stopsWhenUnlockedMeanwhile() async throws {
        // The first piece unlocks the made-up Mac, like a finger on the sensor would.
        let bench = try await Bench { session, key in
            // At the first text.
            if case .text = key { session.set(LoginSessionState(isLocked: false)) }
        }
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // The first piece.
        #expect(await bench.harness.eventually { !bench.text.isEmpty })
        // After a while.
        await bench.settle()
        // No more than that.
        #expect(bench.text.count == LockScreenKeys.pieceLimit && !bench.keys.typed.contains(.enter))
        // Stopped.
        await bench.feature.stop()
    }

    /// A password that doesn't work is typed once and never again, not even after a restart, until the
    /// user checked it.
    @Test func neverTriesAgain() async throws {
        // Return doesn't unlock anything.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Noticed.
        #expect(await bench.harness.eventually { bench.harness.settings[FaceUnlockSettings.needsPassword] })
        // Said.
        #expect(bench.feature.model.state == .needsPassword)
        // Awake again, twice.
        for _ in 0..<2 { bench.wake() }
        // After a while.
        await bench.settle()
        // Once.
        #expect(bench.keys.typed.count { $0 == .enter } == 1 && bench.camera.starts == 1)
        // Unlocked by hand and locked again.
        bench.set(locked: false)
        // Confirmed.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // After a while.
        await bench.settle()
        // Still once.
        #expect(bench.camera.starts == 1)
        // Unlocked.
        bench.set(locked: false)
        // The user checks a new password.
        #expect(await bench.feature.store(password: SecretBytes(typed: "new-made-up"), template: nil))
        // Fine again.
        #expect(bench.feature.model.state == .ready)
        // Stopped.
        await bench.feature.stop()
    }

    /// Three scans that see somebody else end it for this lock.
    @Test func strangersGetThreeScans() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Somebody else.
        bench.camera.frames = MadeUpFaces.frames(
            Array(repeating: MadeUpFaces.face(similarity: 0.6), count: 200))
        // Locked.
        bench.set(locked: true)
        // Five wakes.
        for _ in 0..<5 {
            // Awake.
            bench.wake()
            // Until the scan is over.
            await bench.settle()
        }
        // Three.
        #expect(bench.camera.starts == FaceUnlockFeature.mostRefusals && bench.keys.typed.isEmpty)
        // The password was never read.
        #expect(bench.vault.passwordReads == 0)
        // The next lock starts anew.
        bench.set(locked: false)
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // A fourth.
        #expect(await bench.harness.eventually { bench.camera.starts == 4 })
        // Stopped, in the middle of it.
        await bench.feature.stop()
        // The camera is off and nothing is left.
        #expect(!bench.camera.isOn && bench.harness.context.resources.isEmpty)
    }

    /// Somebody who types the password is left alone, even if the camera sees them.
    @Test func typingWins() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // The user starts typing while the camera looks.
        bench.camera.onFrame = { [keys = bench.keys] index in
            // Three keys.
            if index == 4 { keys.press(keys: 3) }
        }
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // The scan ran.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // After a while.
        await bench.settle()
        // Nothing was typed.
        #expect(bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
    }

    /// Going to sleep and unlocking turn the camera off in the middle of a scan.
    @Test func cameraGoesOff() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Nobody there, for as long as it takes.
        (bench.camera.frames, bench.camera.staysOn) = (MadeUpFaces.frames([nil, nil]), true)
        // Both ways to end it.
        for ending in [ScreenLockEvent.displaysSlept, .saverStarted] {
            // Locked.
            bench.set(locked: true)
            // Awake.
            bench.wake()
            // On.
            #expect(await bench.harness.eventually { bench.camera.isOn })
            // The island says so.
            #expect(bench.harness.activities.activity(id: FaceUnlockFeature.activityID)?.showsWhenLocked == true)
            // Over.
            bench.harness.screenLock.receive(ending)
            // Off, and gone from the island.
            #expect(!bench.camera.isOn)
            // Gone.
            #expect(bench.harness.activities.activity(id: FaceUnlockFeature.activityID) == nil)
            // Back.
            bench.wake()
            // The saver too.
            bench.harness.screenLock.receive(.saverStopped)
            // Unlocked.
            bench.set(locked: false)
            // Off.
            #expect(!bench.camera.isOn)
        }
        // Stopped.
        await bench.feature.stop()
    }

    /// The whole setup with a made-up password: the warning first, everything stored only at the end.
    @Test func setup() async throws {
        // Nothing stored.
        let bench = try await Bench(isSetUp: false)
        // Not set up.
        #expect(bench.feature.model.state == .notSetUp)
        // The setup.
        let model = FaceSetupModel(purpose: .everything, feature: bench.feature)
        // Without reading the warning there's no way on.
        model.accept()
        // Still there.
        #expect(model.step == .welcome)
        // Read.
        model.understands = true
        // On.
        model.accept()
        // A wrong password.
        await model.check("not-it")
        // Said.
        #expect(model.step == .password && model.problem == .wrongPassword)
        // The right one.
        await model.check(MadeUpPasswords.right)
        // On.
        #expect(model.step == .permissions && !bench.vault.hasPassword)
        // Somebody who follows the instructions.
        bench.camera.frames = Self.obedient
        // Both are there.
        model.permissionsGranted()
        // Through every pose.
        #expect(await bench.harness.eventually { model.step == .confirm })
        // Still nothing stored.
        #expect(!bench.vault.hasPassword && bench.vault.template() == nil && !bench.camera.isOn)
        // The finger is somebody else's.
        bench.owner.answer = false
        // No.
        await model.confirm()
        // Said.
        #expect(model.problem == .notConfirmed && !bench.vault.hasPassword)
        // The user's.
        bench.owner.answer = true
        // Yes.
        await model.confirm()
        // Everything is stored, and the window is open.
        #expect(model.step == .done && bench.vault.hasPassword && bench.vault.template()?.prints.count == 15)
        // Ready.
        #expect(bench.feature.model.state == .ready)
        // Closed.
        model.end()
        // Removed.
        #expect(await bench.feature.remove())
        // Nothing is left.
        #expect(!bench.vault.hasPassword && bench.vault.template() == nil)
        // As at the beginning.
        #expect(bench.feature.model.state == .notSetUp && !bench.feature.authorization.isOpen(at: .now))
        // Stopped.
        await bench.feature.stop()
    }

    /// Closing the setup in the middle stores nothing and turns the camera off; three wrong passwords end
    /// it.
    @Test func setupCanBeLeft() async throws {
        // Nothing stored.
        let bench = try await Bench(isSetUp: false)
        // The setup.
        let model = FaceSetupModel(purpose: .everything, feature: bench.feature)
        // Read.
        model.understands = true
        // On.
        model.accept()
        // The right password.
        await model.check(MadeUpPasswords.right)
        // An empty room.
        (bench.camera.frames, bench.camera.staysOn) = (MadeUpFaces.frames([nil]), true)
        // Scanning.
        model.permissionsGranted()
        // On.
        #expect(await bench.harness.eventually { bench.camera.isOn })
        // Closed.
        model.end()
        // Off, and nothing stored.
        #expect(!bench.camera.isOn && !bench.vault.hasPassword)
        // Not later either.
        await model.confirm()
        // Nothing.
        #expect(!bench.vault.hasPassword && !bench.harness.settings[FaceUnlockSettings.isSetUp])
        // Another one.
        let guessing = FaceSetupModel(purpose: .password, feature: bench.feature)
        // Four guesses, the last one right.
        for guess in ["a", "b", "c", MadeUpPasswords.right] { await guessing.check(guess) }
        // The fourth wasn't checked any more.
        #expect(guessing.step == .password && guessing.problem == .tooManyTries)
        // Closed.
        guessing.end()
        // Stopped.
        await bench.feature.stop()
    }

    /// A new face needs the owner before the camera is even turned on.
    @Test func newFaceNeedsTheOwner() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Not the owner.
        bench.owner.answer = false
        // A new scan.
        let model = FaceSetupModel(purpose: .face, feature: bench.feature)
        // Asked.
        await model.confirm()
        // No.
        #expect(model.step == .confirm && bench.camera.starts == 0)
        // The stored one is still there.
        #expect(bench.vault.template() == MadeUpFaces.template)
        // The owner, who follows the instructions.
        (bench.owner.answer, bench.camera.frames) = (true, Self.obedient)
        // Asked.
        await model.confirm()
        // Scanned and stored.
        #expect(await bench.harness.eventually { model.step == .done })
        // Another one, with the old password.
        #expect(bench.vault.template()?.prints.count == 15 && bench.vault.hasPassword)
        // Closed.
        model.end()
        // Stopped.
        await bench.feature.stop()
    }

    /// A face that can't be compared any more, as after an update of macOS, asks for a new scan and nothing
    /// is typed. What's left in the Keychain without a setup is found and can be removed.
    @Test func unusableFaceAndLeftovers() async throws {
        // Everything stored.
        let bench = try await Bench()
        // But the face was computed in another way.
        _ = bench.vault.saveTemplate(
            FaceTemplate(prints: [MadeUpFaces.print(similarity: 1, revision: 2)], created: .distantPast))
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Noticed.
        #expect(await bench.harness.eventually { bench.feature.model.state == .needsFace || bench.camera.starts == 1 })
        // After a while.
        await bench.settle()
        // Unlocked by hand.
        bench.set(locked: false)
        // Said.
        #expect(bench.feature.model.state == .needsFace && bench.keys.typed.isEmpty)
        // The app's settings are deleted.
        bench.harness.settings.reset(FaceUnlockSettings.isSetUp)
        // Looked for.
        await bench.feature.lookForLeftovers()
        // Found.
        #expect(bench.feature.model.hasLeftovers)
        // Removed.
        await bench.feature.remove()
        // Nothing.
        #expect(!bench.feature.model.hasLeftovers && !bench.vault.hasItems())
        // Stopped.
        await bench.feature.stop()
    }

    /// Neither a command nor a setting unlocks the Mac or opens the window.
    @Test func noCommandUnlocks() async throws {
        // Everything stored, and nobody's finger.
        let bench = try await Bench()
        // No.
        bench.owner.answer = false
        // Locked.
        bench.set(locked: true)
        // Every command the feature offers.
        for command in await bench.harness.commands.commands() { await bench.harness.commands.run(id: command.id) }
        // After a while.
        await bench.settle()
        // Nothing.
        #expect(bench.keys.typed.isEmpty && bench.camera.starts == 0 && bench.vault.passwordReads == 0)
        // Closed.
        #expect(!bench.feature.authorization.isOpen(at: .now))
        // Stopped.
        await bench.feature.stop()
    }

    /// Nothing secret is in the settings, which can be exported.
    @Test func settingsHoldNoSecrets() async throws {
        // Set up from nothing.
        let bench = try await Bench(isSetUp: false)
        // Stored.
        #expect(
            await bench.feature.store(
                password: SecretBytes(typed: MadeUpPasswords.right), template: MadeUpFaces.template))
        // Everything the app keeps in its settings.
        let stored = String(describing: bench.harness.settings.defaults.dictionaryRepresentation())
        // Neither the password nor a print.
        #expect(!stored.contains("correct-horse") && !stored.contains("prints"))
        // Stopped.
        await bench.feature.stop()
    }

    /// Frames of somebody who follows every instruction, one minute long at most.
    private static var obedient: [FaceSample] {
        // Each pose for a second and a half.
        let poses = [
            MadeUpFaces.face(), MadeUpFaces.face(similarity: 0.9, yaw: 0.4),
            MadeUpFaces.face(similarity: 0.9, yaw: -0.4), MadeUpFaces.face(similarity: 0.9, pitch: 0.3),
            MadeUpFaces.face(similarity: 0.9, pitch: -0.3),
        ]
        // Then a blink.
        return MadeUpFaces.frames(
            poses.flatMap { Array(repeating: $0, count: 38) } + Array(repeating: MadeUpFaces.face(), count: 12)
                + Array(repeating: MadeUpFaces.face(similarity: 0.95, eyes: 0.05), count: 5)
                + Array(repeating: MadeUpFaces.face(), count: 6))
    }
}
