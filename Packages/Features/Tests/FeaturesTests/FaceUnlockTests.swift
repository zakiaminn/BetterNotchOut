// AppKit provides a window that's never shown.
import AppKit
// Foundation provides dates.
import Foundation
// NotchKit provides the services and the island.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the island's motion.
import NotchUI
// QuartzCore provides layers.
import QuartzCore
// SwiftUI provides the window's view.
import SwiftUI
// SystemBridge provides the doubles for the lock screen and the keyboard.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides the lock.
import os

// The feature under test.
@testable import FaceUnlock
// The greeting, which comes up at the start too.
@testable import Greeting

/// Keeps the password and the face in memory. It never touches the Keychain.
private final class MemoryFaceVault: FaceVault {
    /// What's in it.
    private struct Contents {
        /// The password and the face it belongs to.
        var stored: (password: [UInt8], face: FaceTemplate)?
        /// How often the password was asked for.
        var reads = 0
        /// Whether a version from before the keeper stored it, so nothing can be read yet.
        var isOld = false
        /// Whether the user says yes when macOS asks about that.
        var saysYes = true
        /// How often macOS asked.
        var questions = 0
        /// Whether this Mac has the chip.
        var isSupported = true
    }

    /// Behind a lock.
    private let contents = OSAllocatedUnfairLock(initialState: Contents())
    /// Runs before the password is handed out, so a test can change something in between.
    private let onRead: @Sendable () -> Void

    /// Starts empty.
    /// - Parameter onRead: Runs before the password is handed out.
    init(onRead: @escaping @Sendable () -> Void = {}) {
        // Kept.
        self.onRead = onRead
    }

    /// Whether this Mac has the chip.
    var isSupported: Bool { contents.withLock { $0.isSupported } }

    /// Whether there's a password.
    var hasPassword: Bool { contents.withLock { $0.stored != nil } }

    /// How often the password was asked for.
    var passwordReads: Int { contents.withLock { $0.reads } }

    /// How often macOS asked the user for the keychain's password.
    var questions: Int { contents.withLock { $0.questions } }

    /// Makes it look like a version from before the keeper stored everything.
    /// - Parameter saysYes: What the user will say when macOS asks.
    func makeOld(saysYes: Bool) {
        // Not readable until then.
        contents.withLock { ($0.isOld, $0.saysYes) = (true, saysYes) }
    }

    /// Takes the chip away.
    func breakChip() {
        // Gone.
        contents.withLock { $0.isSupported = false }
    }

    /// Stores both.
    func save(password: SecretBytes, face: FaceTemplate) -> Bool {
        // A copy.
        let bytes = password.withBytes { Array($0) }
        // Like the real one, it takes only whole things.
        guard !bytes.isEmpty, face.isComplete else { return false }
        // Stored.
        contents.withLock { $0.stored = (bytes, face) }
        // It worked.
        return true
    }

    /// Reads the face.
    func face() -> FaceTemplate? {
        // A copy, unless macOS would have to ask.
        contents.withLock { $0.isOld ? nil : $0.stored?.face }
    }

    /// Reads the password.
    func password(for face: FaceTemplate) -> SecretBytes? {
        // The test's turn.
        onRead()
        // Safely.
        return contents.withLock { contents -> [UInt8]? in
            // Counted.
            contents.reads += 1
            // Only with its own face.
            guard !contents.isOld, let stored = contents.stored, stored.face == face else { return nil }
            // A copy.
            return stored.password
        }
        .map { SecretBytes($0) }
    }

    /// Asks the user, once.
    func takeOver() -> Bool {
        // Safely.
        contents.withLock { contents in
            // Nothing to ask about.
            guard contents.isOld else { return true }
            // Asked.
            contents.questions += 1
            // The next version's as well from now on, or as it was.
            contents.isOld = !contents.saysYes
            // What the user said.
            return contents.saysYes
        }
    }

    /// Whether anything is there.
    func hasItems() -> Bool { hasPassword }

    /// Removes both.
    func wipe() -> Bool {
        // Nothing left.
        contents.withLock { $0.stored = nil }
        // Always works.
        return true
    }
}

/// Remembers which setups were opened. No test shows a window.
@MainActor
private final class MadeUpDesktop {
    /// What each of them was for.
    var setups: [FaceSetupModel.Purpose] = []
}

/// Remembers where the light was wanted. No test lights up a real screen.
@MainActor
private final class MadeUpLight {
    /// Where it was turned on, each time.
    var places: [FaceLightPlace] = []
}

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
    var starts: Int { wishes.count }
    /// Which camera was asked for, each time.
    private(set) var wishes: [FaceCameraWish] = []
    /// Whether it's on.
    private(set) var isOn = false
    /// Sends the frames.
    private var sender: Task<Void, Never>?
    /// Nothing to see.
    var previewLayer: CALayer? { nil }
    /// A made-up one, while it's on.
    var current: FaceCameraID? { isOn ? MadeUpFaces.camera : nil }

    /// Only that one.
    func choices() -> [FaceCameraChoice] { [FaceCameraChoice(id: MadeUpFaces.camera, name: "Made-up Camera")] }

    /// Plays the frames.
    func start(_ wish: FaceCameraWish, ratesQuality: Bool) async -> AsyncStream<FaceSample>? {
        // Remembered.
        wishes.append(wish)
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
    /// How often macOS's dialog would have been on screen.
    private let count = OSAllocatedUnfairLock(initialState: 0)
    /// The same, to read.
    var asked: Int { count.withLock { $0 } }

    /// Answers.
    func confirm(reason: String) async -> Bool {
        // Counted.
        count.withLock { $0 += 1 }
        // As told.
        return answer
    }
}

/// A clock for the time since the lock that only moves when a test says so.
@MainActor
private final class MadeUpTime {
    /// When the test began.
    private let start = ContinuousClock.now
    /// How many tenths of a second have passed since. Whole ones, so nothing is lost to rounding.
    var tenths = 0
    /// The same, as Face Unlock reads it.
    var clock: FaceUnlockClock {
        // Both kinds of time move together.
        FaceUnlockClock(
            now: { self.start + .milliseconds(self.tenths * 100) }, uptime: { Double(self.tenths) / 10 })
    }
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
        let vault: MemoryFaceVault
        /// The camera.
        let camera = MadeUpCamera()
        /// Touch ID.
        let owner = MadeUpOwner()
        /// The keyboard.
        let keys: MemoryLockScreenKeys
        /// Counts the clicks on the lock screen.
        let pointer = MemoryLockScreenPointer()
        /// The light, which never comes on screen.
        let light = MadeUpLight()
        /// Where the setup's window would be.
        let desktop = MadeUpDesktop()
        /// The time, if the test moves it.
        let time: MadeUpTime
        /// The feature.
        let feature: FaceUnlockFeature

        /// Sets the bench up.
        /// - Parameters:
        ///   - isSetUp: Whether a face and a password are stored.
        ///   - island: An island that shows the popups; without one they're only recorded.
        ///   - passLength: How long a scan that passed counts.
        ///   - quietAfterLock: How long nothing is scanned after a lock.
        ///   - time: A clock that the test moves; nil takes the Mac's.
        ///   - onKey: Runs after each typed key.
        ///   - onRead: Runs before the password is handed out.
        ///   - before: Runs right before the feature starts.
        init(
            isSetUp: Bool = true, island: IslandController? = nil, passLength: Duration = .milliseconds(40),
            quietAfterLock: Duration = .zero, time: MadeUpTime? = nil,
            onKey: @escaping @Sendable (MemoryLoginSession, MemoryLockScreenKeys.Key) -> Void = { _, _ in },
            onRead: @escaping @Sendable (MemoryLoginSession) -> Void = { _ in },
            before: @MainActor (FeatureHarness) -> Void = { _ in }
        ) async throws {
            // The camera is allowed.
            let permissions = await TestPermissions(granted: [.camera]).center(knowing: [.camera])
            // The services.
            harness = FeatureHarness(FaceUnlockFeature.id, permissions: permissions)
            // The window server.
            let session = harness.session
            // The Keychain.
            vault = MemoryFaceVault { onRead(session) }
            // The keyboard.
            keys = MemoryLockScreenKeys { key in onKey(session, key) }
            // Fast.
            var timing = FaceUnlockTiming()
            // At once.
            (timing.wakeDelay, timing.quietAfterLock) = (.milliseconds(5), quietAfterLock)
            // Soon.
            (timing.unlockLength, timing.messageLength) = (.milliseconds(150), .milliseconds(20))
            // The typed keys count at once.
            timing.keyDelay = .milliseconds(5)
            // Soon gone.
            timing.hintLength = .milliseconds(20)
            // The password field is there soon, or not at all.
            (timing.clickLength, timing.settleLength, timing.lookInterval) = (
                .milliseconds(10), .milliseconds(5), .milliseconds(1)
            )
            // As the test wants.
            timing.passLength = passLength
            // Kept, to move it.
            self.time = time ?? MadeUpTime()
            // The parts.
            let parts = FaceUnlockParts(
                vault: vault, passwords: MadeUpPasswords(), owner: owner, camera: camera, keys: keys,
                pointer: pointer, session: session, printing: { .available },
                clock: time?.clock ?? FaceUnlockClock(),
                lighting: { [light] _, place in light.places.append(place) },
                opening: { [desktop] _, purpose in desktop.setups.append(purpose) }
            )
            // The feature.
            feature = FaceUnlockFeature(context: harness.context, parts: parts, timing: timing)
            // Something stored.
            if isSetUp {
                // The password and the face.
                _ = vault.save(password: SecretBytes(typed: MadeUpPasswords.right), face: MadeUpFaces.template)
                // Noted.
                harness.settings[FaceUnlockSettings.isSetUp] = true
            }
            // A real island, without a window.
            if let island {
                // Popups come up there.
                harness.activities.popupHandler = { [popups = harness.popups] popup in
                    // Recorded as well.
                    popups.popups.append(popup)
                    // Shown.
                    island.showPopup(popup)
                }
                // And go away again.
                harness.activities.dismissPopupHandler = { island.dismissPopup(id: $0) }
            }
            // As the test wants.
            before(harness)
            // Running.
            try await feature.start()
        }

        /// The view of the last popup, with its two buttons.
        var card: FaceUnlockCard? { harness.popups.popups.last.flatMap { card(of: $0) } }

        /// The view of a popup, with its two buttons.
        /// - Parameter popup: The popup.
        func card(of popup: IslandPopup) -> FaceUnlockCard? {
            // What it asks for is in its words.
            FaceUnlockNeed.allCases.first { $0.title == popup.title }.map { feature.card(popup.id, for: $0) }
        }

        /// Locks or unlocks the made-up Mac.
        /// - Parameters:
        ///   - locked: Which of the two.
        ///   - keyboard: Who has the keyboard while it's locked.
        func set(locked: Bool, keyboard: LoginSessionState.Keyboard = .lockScreen) {
            // The window server first.
            harness.session.set(LoginSessionState(isLocked: locked, keyboard: locked ? keyboard : .nobody))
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

        /// The screen saver starts and locks the made-up Mac.
        func lockBySaver() {
            // It covers everything from now on. On macOS 26 it ends only at the unlock.
            harness.screenLock.receive(.saverStarted)
            // The lock comes a moment later.
            set(locked: true)
        }

        /// Moves the made-up clock, and looks at the keys as often as the timer does. Nothing else runs meanwhile.
        /// - Parameters:
        ///   - end: Until when, in tenths of a second since the test began.
        ///   - moments: What happens on the way, and when.
        func run(to end: Int, _ moments: [Int: @MainActor () -> Void] = [:]) {
            // Step by step.
            while time.tenths < end {
                // A tenth of a second.
                time.tenths += 1
                // Whatever happens now.
                moments[time.tenths]?()
                // Five looks a second.
                if time.tenths.isMultiple(of: 2) { feature.lookAtKeys() }
            }
        }

        /// Gives the keyboard to somebody while the made-up Mac is locked, as a click on the lock screen does.
        /// - Parameter keyboard: To whom.
        func give(_ keyboard: LoginSessionState.Keyboard) {
            // Nothing is announced.
            harness.session.set(LoginSessionState(isLocked: true, keyboard: keyboard))
        }

        /// Has something go missing in a lock, and leaves the made-up Mac locked.
        /// - Parameter need: What.
        /// - Returns: Whether the feature noticed.
        func lose(_ need: FaceUnlockNeed) async -> Bool {
            // It works until then, unless it's the window that closes.
            if need != .touchID { await feature.confirm() }
            // One each.
            switch need {
            // Nobody has confirmed since the start.
            case .touchID: break
            // The password didn't unlock the Mac.
            case .password: harness.settings[FaceUnlockSettings.needsPassword] = true
            // The face was computed in another way.
            case .face:
                // With the same password.
                _ = vault.save(
                    password: SecretBytes(typed: MadeUpPasswords.right), face: MadeUpFaces.template(revision: 2))
            // Nothing can be read.
            case .setup: _ = vault.wipe()
            }
            // Locked.
            set(locked: true)
            // Awake, which starts a scan if it can.
            wake()
            // The scan finds out.
            let isNoticed = await harness.eventually {
                // The state is worked out again.
                feature.updateState()
                // Whether that's what's missing.
                return FaceUnlockNeed(feature.model.state) == need
            }
            // Nothing runs any more.
            await settle()
            // Whether it did.
            return isNoticed
        }

        /// Whether the island shows anything about Face Unlock.
        var isShown: Bool { harness.activities.activity(id: FaceUnlockFeature.activityID) != nil }

        /// Everything that was typed as text.
        var text: String {
            // Joined.
            keys.typed.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
        }

        /// Waits until no scan runs any more and everything that follows one is over.
        func settle() async {
            // How often nothing was going on, one look after the other.
            var quiet = 0
            // Looks are counted and not seconds, since other tests may keep the main thread busy for long.
            _ = await harness.eventually {
                // Something still runs, or once more nothing.
                quiet = feature.isWorking || camera.isOn ? 0 : quiet + 1
                // Long enough for whatever was about to start.
                return quiet >= 26
            }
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
        // The camera is off, and it was the one from the setup.
        #expect(!bench.camera.isOn && bench.camera.wishes == [.scan(MadeUpFaces.camera)])
        // The password field was there, so nothing was clicked.
        #expect(bench.pointer.clicks == 0)
        // Until the Mac is unlocked, the password counts as wrong. The app could end at any moment.
        #expect(bench.harness.settings[FaceUnlockSettings.needsPassword])
        // The island doesn't call it a success before that.
        #expect(bench.isShown && bench.feature.model.phase == .unlocking)
        // Announced.
        bench.set(locked: false)
        // Now it does.
        #expect(bench.isShown && bench.feature.model.phase == .unlocked)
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
        // Said at the start, and once more now.
        #expect(bench.harness.popups.popups.count == 2)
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

    /// The password field is gone after the scan, as in about half of the locks on macOS 26: one
    /// click brings it back, and the password is typed.
    @Test func clicksWhenTheFieldIsGone() async throws {
        // Return unlocks the made-up Mac.
        let bench = try await Bench { session, key in
            // Like the real one.
            if key == .enter { session.set(LoginSessionState(isLocked: false)) }
        }
        // Touch ID.
        await bench.feature.confirm()
        // The click helps.
        bench.pointer.onClick = { bench.give(.lockScreen) }
        // Locked, and nobody has the keyboard.
        bench.set(locked: true, keyboard: .nobody)
        // Nothing is clicked without a scan.
        #expect(bench.pointer.clicks == 0)
        // Awake.
        bench.wake()
        // Typed.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // All of it, once, after one click.
        #expect(bench.text == MadeUpPasswords.right && bench.pointer.clicks == 1)
        // Announced.
        bench.set(locked: false)
        // It worked.
        #expect(bench.feature.model.phase == .unlocked && bench.isShown)
        // Locked again at once: nothing on the lock screen may look like success.
        bench.set(locked: true)
        // Gone.
        #expect(!bench.isShown)
        // Stopped.
        await bench.feature.stop()
    }

    /// The app's click doesn't help: the island asks for one, and a click by hand is enough, without another
    /// scan.
    @Test func handClickIsEnough() async throws {
        // As long as it takes.
        let bench = try await Bench(passLength: .seconds(600))
        // Touch ID.
        await bench.feature.confirm()
        // Locked, and nobody has the keyboard.
        bench.set(locked: true, keyboard: .nobody)
        // Awake.
        bench.wake()
        // The island asks, with a sentence that has room below the notch.
        #expect(await bench.harness.eventually { bench.feature.model.phase == .needsClick })
        // The sentence.
        #expect(bench.feature.model.phase.hint != nil)
        // The room.
        #expect(
            bench.harness.activities.activity(id: FaceUnlockFeature.activityID)?.belowHeight == FaceUnlockHint.height)
        // Nothing was read or typed yet, and no other scan starts.
        bench.feature.scan()
        // One of each.
        #expect(bench.camera.starts == 1 && bench.vault.passwordReads == 0 && bench.keys.typed.isEmpty)
        // The user clicks.
        bench.give(.lockScreen)
        // Typed.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // Without a second click of ours.
        #expect(bench.text == MadeUpPasswords.right && bench.pointer.clicks == 1)
        // Stopped.
        await bench.feature.stop()
    }

    /// The field never comes back: nothing is read or typed, the island says what to do, and a click that
    /// comes too late types nothing. A new scan does.
    @Test func gaveUpWithoutTheField() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Locked, and nobody has the keyboard.
        bench.set(locked: true, keyboard: .nobody)
        // Awake.
        bench.wake()
        // It gives up.
        #expect(await bench.harness.eventually { bench.feature.model.phase == .stillLocked })
        // After a while.
        await bench.settle()
        // Nothing but one click.
        #expect(bench.vault.passwordReads == 0 && bench.keys.typed.isEmpty && bench.pointer.clicks == 1)
        // The password isn't blamed for it.
        #expect(!bench.harness.settings[FaceUnlockSettings.needsPassword])
        // The user clicks, but the scan is too long ago.
        bench.give(.lockScreen)
        // Looks are counted, not seconds.
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(1)) }
        // Nothing.
        #expect(bench.keys.typed.isEmpty && bench.vault.passwordReads == 0)
        // The message is gone by itself.
        #expect(await bench.harness.eventually { !bench.isShown })
        // Awake again.
        bench.wake()
        // The next scan types.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // Two scans.
        #expect(bench.camera.starts == 2)
        // Stopped.
        await bench.feature.stop()
    }

    /// The field disappears while the password is typed: it stops at once, without Return, and doesn't click
    /// or try again in this lock.
    @Test func fieldGoesWhileTyping() async throws {
        // The first piece takes the keyboard away.
        let bench = try await Bench { session, key in
            // At the first text.
            if case .text = key { session.set(LoginSessionState(isLocked: true)) }
        }
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // The island asks for the password and doesn't say that it worked.
        #expect(await bench.harness.eventually { bench.feature.model.phase == .stillLocked })
        // One piece, no Return, no click.
        #expect(bench.text.count == LockScreenKeys.pieceLimit && !bench.keys.typed.contains(.enter))
        // Not one.
        #expect(bench.pointer.clicks == 0)
        // Nothing was tried, so the password isn't blamed.
        #expect(!bench.harness.settings[FaceUnlockSettings.needsPassword])
        // The field is back.
        bench.give(.lockScreen)
        // Awake again.
        bench.wake()
        // After a while.
        await bench.settle()
        // Once per lock.
        #expect(bench.camera.starts == 1 && bench.text.count == LockScreenKeys.pieceLimit)
        // Stopped.
        await bench.feature.stop()
    }

    /// While it waits for a click, the Mac is unlocked with a finger, the user types, or the display goes
    /// dark. All three end it: nothing is typed, and nothing says that Face Unlock did it.
    @Test func waitingEndsEarly() async throws {
        // As long as it takes.
        let bench = try await Bench(passLength: .seconds(600))
        // Touch ID.
        await bench.feature.confirm()
        // Three times.
        for ending in ["finger", "typing", "display"] {
            // Not from the time before.
            bench.feature.model.phase = .looking
            // Locked, and nobody has the keyboard.
            bench.set(locked: true, keyboard: .nobody)
            // Awake.
            bench.wake()
            // It waits.
            #expect(await bench.harness.eventually { bench.feature.model.phase == .needsClick }, "\(ending)")
            // Something happens.
            switch ending {
            // Unlocked another way.
            case "finger": bench.set(locked: false)
            // Three keys.
            case "typing": bench.keys.press(keys: 3)
            // Dark.
            default: bench.harness.screenLock.receive(.displaysSlept)
            }
            // After a while.
            await bench.settle()
            // The keyboard is there, now that it's too late.
            if ending != "finger" { bench.give(.lockScreen) }
            // Nothing in the island, and nothing that looked like success.
            #expect(!bench.isShown && bench.feature.model.phase != .unlocked, "\(ending)")
            // Unlocked by hand.
            bench.set(locked: false)
        }
        // Never read, never typed.
        #expect(bench.vault.passwordReads == 0 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
        // Clean.
        #expect(bench.harness.context.resources.isEmpty)
    }

    /// "Not sure" goes away by itself after the last scan of a lock, too.
    @Test func messagesGoAway() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Somebody else.
        bench.camera.frames = MadeUpFaces.frames(Array(repeating: MadeUpFaces.face(similarity: 0.6), count: 200))
        // Locked.
        bench.set(locked: true)
        // As many scans as there are.
        for _ in 0..<FaceUnlockFeature.mostRefusals {
            // Awake.
            bench.wake()
            // Until the scan is over.
            await bench.settle()
        }
        // The message is gone, though no key press is waited for any more.
        #expect(await bench.harness.eventually { !bench.isShown })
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
        bench.set(locked: true, keyboard: .otherApp)
        // Awake.
        bench.wake()
        // The scan ran.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // After a while.
        await bench.settle()
        // The password wasn't even read, and nothing was clicked.
        #expect(bench.keys.typed.isEmpty && bench.vault.passwordReads == 0 && bench.pointer.clicks == 0)
        // The island says so.
        #expect(bench.feature.model.phase == .stillLocked)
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
        // Noticed and said.
        #expect(await bench.harness.eventually { bench.feature.model.state == .needsPassword })
        // Remembered.
        #expect(bench.harness.settings[FaceUnlockSettings.needsPassword])
        // The island asks for the password and never said that it worked.
        #expect(bench.feature.model.phase == .stillLocked)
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
        #expect(await bench.feature.store(password: SecretBytes(typed: "new-made-up"), template: MadeUpFaces.template))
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

    /// In a dark room the screen lights up, on the lock screen and at the setup, unless the user doesn't want
    /// that. The light goes off with the camera.
    @Test func lightsUpDarkRooms() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Nobody there, and dark.
        let dark = FaceSample(time: 100, brightness: 0.05, face: nil)
        // For as long as it takes.
        (bench.camera.frames, bench.camera.staysOn) = ([dark, dark], true)
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Light.
        #expect(await bench.harness.eventually { bench.feature.isLit })
        // Asleep.
        bench.harness.screenLock.receive(.displaysSlept)
        // Dark again.
        #expect(!bench.feature.isLit)
        // Unlocked.
        bench.set(locked: false)
        // A new scan of the face.
        let model = FaceSetupModel(purpose: .face, feature: bench.feature)
        // Touch ID turns the camera on.
        await model.confirm()
        // Light, once for each of the two.
        #expect(await bench.harness.eventually { bench.feature.isLit })
        // Over the lock screen, then over the desktop.
        #expect(bench.light.places == [.lockScreen, .desktop])
        // Closed.
        model.end()
        // Dark again.
        #expect(!bench.feature.isLit && !bench.camera.isOn)
        // Not wanted.
        bench.harness.settings[FaceUnlockSettings.screenLight] = false
        // Once more.
        let again = FaceSetupModel(purpose: .face, feature: bench.feature)
        // Touch ID.
        await again.confirm()
        // The setup says that it's too dark.
        #expect(await bench.harness.eventually { again.enrollment.hint == .tooDark })
        // And that's all.
        #expect(!bench.feature.isLit && bench.light.places.count == 2)
        // Closed.
        again.end()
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
        #expect(!bench.vault.hasPassword && !bench.camera.isOn)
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
        #expect(model.step == .done && bench.vault.face()?.prints.count == 15)
        // With the camera it was scanned with.
        #expect(bench.vault.face()?.camera == MadeUpFaces.camera && bench.camera.wishes == [.setup("")])
        // Ready.
        #expect(bench.feature.model.state == .ready)
        // Closed.
        model.end()
        // Removed.
        #expect(await bench.feature.remove())
        // Nothing is left.
        #expect(!bench.vault.hasPassword)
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
        #expect(bench.vault.face() == MadeUpFaces.template && bench.vault.passwordReads == 0)
        // The owner, who follows the instructions.
        (bench.owner.answer, bench.camera.frames) = (true, Self.obedient)
        // Asked.
        await model.confirm()
        // Scanned and stored.
        #expect(await bench.harness.eventually { model.step == .done })
        // Another one, with the old password, which was read once for that.
        let face = try #require(bench.vault.face())
        // Tied to it.
        #expect(face != MadeUpFaces.template && bench.vault.passwordReads == 1)
        // The same password.
        #expect(bench.vault.password(for: face)?.withBytes { Array($0) } == Array(MadeUpPasswords.right.utf8))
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
        _ = bench.vault.save(
            password: SecretBytes(typed: MadeUpPasswords.right), face: MadeUpFaces.template(revision: 2))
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

    /// Somebody who swaps what's stored while the camera looks doesn't get the user's password typed, and
    /// nothing is typed later either.
    @Test func swappedFaceTypesNothing() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Another face takes the place of the first in the middle of the scan.
        bench.camera.onFrame = { [vault = bench.vault] index in
            // Once.
            guard index == 3 else { return }
            // Complete, but not the one that's being compared.
            _ = vault.save(
                password: SecretBytes(typed: "somebody-else"), face: MadeUpFaces.template(created: .distantFuture))
        }
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Noticed.
        #expect(await bench.harness.eventually { bench.feature.model.state == .needsSetup })
        // Nothing was typed.
        #expect(bench.keys.typed.isEmpty)
        // Awake again.
        bench.wake()
        // After a while.
        await bench.settle()
        // No second scan.
        #expect(bench.camera.starts == 1)
        // Unlocked by hand.
        bench.set(locked: false)
        // Said, after the message at the start.
        #expect(bench.harness.said == [FaceUnlockNeed.touchID.title, "Face Unlock has to be set up again"])
        // Touch ID doesn't make it good again.
        await bench.feature.confirm()
        // Neither does a restart, because this is in the settings.
        #expect(bench.feature.model.state == .needsPassword && bench.harness.settings[FaceUnlockSettings.needsPassword])
        // Stopped.
        await bench.feature.stop()
    }

    /// A new password is never stored with a face that was there before, because a program could have put
    /// somebody else's there.
    @Test func newPasswordNeedsANewScan() async throws {
        // Everything stored, but by somebody else.
        let bench = try await Bench()
        // Their face, and a password that doesn't work.
        let planted = MadeUpFaces.template(created: .distantFuture)
        // Put there.
        #expect(bench.vault.save(password: SecretBytes(typed: "somebody-else"), face: planted))
        // So the user is asked for a new password.
        bench.harness.settings[FaceUnlockSettings.needsPassword] = true
        // The user follows the instructions.
        bench.camera.frames = Self.obedient
        // The setup for it.
        let model = FaceSetupModel(purpose: .password, feature: bench.feature)
        // A program chooses another camera when the setup is open already.
        bench.harness.settings[FaceUnlockSettings.camera] = "somebody-elses"
        // Right.
        await model.check(MadeUpPasswords.right)
        // The camera looks at whoever typed it.
        #expect(await bench.harness.eventually { model.step == .confirm })
        // The camera is the one from the beginning, and the setup says which one that is.
        #expect(bench.camera.wishes == [.setup("")] && model.cameraName == "Made-up Camera")
        // Nothing was read, and nothing is stored yet.
        #expect(bench.vault.passwordReads == 0 && bench.vault.face() == planted)
        // Touch ID.
        await model.confirm()
        // The face that was just scanned.
        let face = try #require(bench.vault.face())
        // Not the one that was planted.
        #expect(model.step == .done && face != planted && face.camera == MadeUpFaces.camera)
        // The password belongs to it.
        #expect(bench.vault.password(for: face)?.withBytes { Array($0) } == Array(MadeUpPasswords.right.utf8))
        // And not to the other one.
        #expect(bench.vault.password(for: planted) == nil)
        // Fine again.
        #expect(bench.feature.model.state == .ready)
        // Closed.
        model.end()
        // Stopped.
        await bench.feature.stop()
    }

    /// After the update that brings the keeper macOS asks about the old item once, right after Touch ID. Until then
    /// nothing is lost and nothing is typed, and a no changes nothing.
    @Test func takesOverOnce() async throws {
        // Everything stored.
        let bench = try await Bench()
        // By an old version, and the user presses the wrong button first.
        bench.vault.makeOld(saysYes: false)
        // Touch ID.
        #expect(await !bench.feature.confirm())
        // Still closed, and still set up.
        #expect(
            bench.feature.model.state == .needsConfirmation && bench.vault.hasPassword && bench.vault.questions == 1)
        // A new scan of the face needs the old password, too.
        let model = FaceSetupModel(purpose: .face, feature: bench.feature)
        // Touch ID.
        await model.confirm()
        // The camera stays off, and nothing was removed.
        #expect(model.step == .confirm && model.problem == .notConfirmed && bench.camera.starts == 0)
        // Closed.
        model.end()
        // This time the right one.
        bench.vault.makeOld(saysYes: true)
        // Touch ID.
        #expect(await bench.feature.confirm() && bench.feature.model.state == .ready && bench.vault.questions == 3)
        // Once more, as after the next update.
        #expect(await bench.feature.confirm())
        // Nobody asks again, and the face is there.
        #expect(bench.vault.questions == 3 && bench.vault.face() == MadeUpFaces.template)
        // Old once more, to see what happens on the lock screen.
        bench.vault.makeOld(saysYes: true)
        // Locked.
        bench.set(locked: true)
        // Awake, which starts a scan.
        bench.wake()
        // Nothing to compare with.
        #expect(await bench.harness.eventually { bench.feature.model.state == .needsSetup })
        // Nobody was asked, the camera stayed off and nothing was typed.
        #expect(bench.vault.questions == 3 && bench.camera.starts == 0 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
    }

    /// Without anything readable in the Keychain the camera stays off, and Touch ID gives it another try.
    @Test func unreadableItems() async throws {
        // Set up, as far as the settings know.
        let bench = try await Bench()
        // But it's gone.
        _ = bench.vault.wipe()
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Noticed, without the camera.
        #expect(await bench.harness.eventually { bench.feature.model.state == .needsSetup && bench.camera.starts == 0 })
        // Unlocked by hand.
        bench.set(locked: false)
        // Another try.
        await bench.feature.confirm()
        // Perhaps.
        #expect(bench.feature.model.state == .ready)
        // Without the chip there's none.
        bench.vault.breakChip()
        // Looked at again.
        bench.feature.updateState()
        // Said.
        #expect(bench.feature.model.state == .unsupported)
        // Stopped.
        await bench.feature.stop()
    }

    /// Between reading and typing everything is looked at again: a Mac that was unlocked meanwhile gets no
    /// key, and the password isn't blamed for it.
    @Test func looksAgainAfterReading() async throws {
        // Reading takes a moment, and the Mac is unlocked in it.
        let bench = try await Bench(onRead: { $0.set(LoginSessionState(isLocked: false)) })
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Read.
        #expect(await bench.harness.eventually { bench.vault.passwordReads == 1 })
        // After a while.
        await bench.settle()
        // Not typed.
        #expect(bench.keys.typed.isEmpty && !bench.harness.settings[FaceUnlockSettings.needsPassword])
        // Stopped.
        await bench.feature.stop()
    }

    /// Turning the feature off, or the display, ends typing before the next key.
    @Test func permitEndsTyping() async throws {
        // Until it's taken back.
        let permit = TypingPermit()
        // The first piece takes it back.
        let keys = MemoryLockScreenKeys { if case .text = $0 { permit.revoke() } }
        // The lock screen is there the whole time.
        let session = MemoryLoginSession(LoginSessionState(isLocked: true, keyboard: .lockScreen))
        // The password.
        let password = SecretBytes(typed: MadeUpPasswords.right)
        // Typed.
        let result = await PasswordTyper(keys: keys, session: session).type(password, clearing: 1, permit: permit)
        // Delete and one piece, no Return, and the password is gone.
        #expect(result == .stopped(.calledOff) && keys.typed.count == 2 && password.isEmpty)
    }

    /// Whoever unlocks the Mac by hand right after a wrong password doesn't hide that it was wrong.
    @Test func quickHandsProveNothing() async throws {
        // Return doesn't unlock anything.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Locked.
        bench.set(locked: true)
        // Awake.
        bench.wake()
        // Typed.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // Our own keys have been counted.
        try await Task.sleep(for: .milliseconds(40))
        // The user types it by hand.
        bench.keys.press(keys: 9)
        // In time.
        bench.set(locked: false)
        // Not proven.
        #expect(bench.feature.model.state == .needsPassword)
        // Stopped.
        await bench.feature.stop()
    }

    /// Scans that are broken off count as well once they saw somebody, so going to sleep in between gives
    /// nobody more than three.
    @Test func brokenOffScansCount() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Somebody else, who stays.
        bench.camera.frames = MadeUpFaces.frames(Array(repeating: MadeUpFaces.face(similarity: 0.6), count: 20))
        // Until the display sleeps.
        bench.camera.staysOn = true
        // Locked.
        bench.set(locked: true)
        // Five times.
        for turn in 1...5 {
            // When the frames were seen.
            var isSeen = false
            // The last one.
            bench.camera.onFrame = { index in if index == 19 { isSeen = true } }
            // Awake. The first half of this ends the scan before.
            bench.wake()
            // Three times it looks.
            if turn <= 3 { #expect(await bench.harness.eventually { isSeen }) }
            // The feature has had them too.
            try await Task.sleep(for: .milliseconds(30))
        }
        // No more than that.
        #expect(bench.camera.starts == FaceUnlockFeature.mostRefusals)
        // Stopped.
        await bench.feature.stop()
    }

    /// An announcement alone starts nothing: the window server has to say that the Mac is locked.
    @Test func forgedLockStartsNothing() async throws {
        // Everything stored, on an unlocked Mac.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Some program says so, again and again.
        for _ in 0..<5 {
            // Locked, it says.
            bench.harness.screenLock.receive(.locked)
            // And awake.
            bench.wake()
            // In between.
            try await Task.sleep(for: .milliseconds(20))
        }
        // Not believed for long.
        #expect(await bench.harness.eventually { !bench.harness.screenLock.isLocked })
        // The camera stayed off.
        #expect(bench.camera.starts == 0)
        // Stopped.
        await bench.feature.stop()
    }

    /// The screen saver locked the Mac, somebody presses a key, and the password field comes up: Face Unlock looks, as
    /// after ⌃⌘Q. macOS 26 says only after the unlock that the saver has ended.
    @Test(arguments: [true, false]) func looksAfterTheScreenSaver(onWake: Bool) async throws {
        // Everything stored. Return unlocks the made-up Mac.
        let bench = try await Bench { session, key in
            // Like the real one.
            if key == .enter { session.set(LoginSessionState(isLocked: false)) }
        }
        // Either because the lock screen woke up.
        bench.harness.settings[FaceUnlockSettings.scansOnWake] = onWake
        // Or because of the key.
        bench.harness.settings[FaceUnlockSettings.scansOnKey] = !onWake
        // Touch ID.
        await bench.feature.confirm()
        // Locked by the saver.
        bench.lockBySaver()
        // It runs for a while, longer than from one look at the keys to the next.
        try await Task.sleep(for: .seconds(FaceUnlockFeature.keyInterval * 2))
        // Nobody has woken it, so the camera stayed off.
        #expect(bench.camera.starts == 0)
        // A key.
        bench.keys.press(keys: 1)
        // The field comes up.
        bench.harness.screenLock.receive(fieldShown: true)
        // The user is recognized, and the password typed.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // One scan was enough.
        #expect(bench.camera.starts == 1 && bench.text == MadeUpPasswords.right)
        // The field goes.
        bench.harness.screenLock.receive(fieldShown: false)
        // The island still says that it's unlocking.
        #expect(bench.isShown && bench.feature.model.phase == .unlocking)
        // Unlocked.
        bench.set(locked: false)
        // Only now does the saver end.
        bench.harness.screenLock.receive(.saverStopped)
        // It worked, and the island says so.
        #expect(bench.isShown && bench.feature.model.phase == .unlocked)
        // After a while.
        await bench.settle()
        // Nothing is wrong with the password, and nothing more happened.
        #expect(!bench.harness.settings[FaceUnlockSettings.needsPassword] && bench.camera.starts == 1)
        // Stopped.
        await bench.feature.stop()
        // Clean.
        #expect(bench.harness.context.resources.isEmpty)
    }

    /// Nobody types, so macOS goes back to the screen saver. The camera goes off and stays off until somebody wakes the
    /// lock screen again.
    @Test func screenSaverComesBack() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // Nobody there, for as long as it takes.
        (bench.camera.frames, bench.camera.staysOn) = (MadeUpFaces.frames([nil, nil]), true)
        // Locked by the saver.
        bench.lockBySaver()
        // Twice.
        for turn in 1...2 {
            // The field comes up.
            bench.harness.screenLock.receive(fieldShown: true)
            // The camera looks.
            #expect(await bench.harness.eventually { bench.camera.isOn && bench.isShown })
            // The field goes, and the Mac stays locked.
            bench.harness.screenLock.receive(fieldShown: false)
            // The camera goes off, and the island says nothing any more.
            #expect(await bench.harness.eventually { !bench.camera.isOn && !bench.isShown })
            // The display wakes up behind the saver.
            bench.wake()
            // After a while.
            await bench.settle()
            // Nobody looked.
            #expect(bench.camera.starts == turn && bench.harness.screenLock.isSaverOn)
        }
        // Stopped.
        await bench.feature.stop()
    }

    /// Any program can say that the password field is there. It gets a scan on a locked Mac, as often as somebody at
    /// the keyboard would, and nothing on one that isn't locked.
    @Test func forgedFieldsGetNothingMore() async throws {
        // Everything stored, on an unlocked Mac.
        let bench = try await Bench()
        // Touch ID.
        await bench.feature.confirm()
        // The saver runs without a lock.
        bench.harness.screenLock.receive(.saverStarted)
        // Some program says so, again and again.
        for _ in 0..<5 {
            // Locked, it says.
            bench.harness.screenLock.receive(.locked)
            // With a password field.
            bench.harness.screenLock.receive(fieldShown: true)
            // In between.
            try await Task.sleep(for: .milliseconds(20))
            // And without.
            bench.harness.screenLock.receive(fieldShown: false)
        }
        // Not believed for long.
        #expect(await bench.harness.eventually { !bench.harness.screenLock.isLocked })
        // The camera stayed off.
        #expect(bench.camera.starts == 0)
        // Somebody else, who stays.
        bench.camera.frames = MadeUpFaces.frames(Array(repeating: MadeUpFaces.face(similarity: 0.6), count: 20))
        // Now it's really locked.
        bench.set(locked: true)
        // More often than there are tries.
        for _ in 0..<(FaceUnlockFeature.mostRefusals + 3) {
            // The field.
            bench.harness.screenLock.receive(fieldShown: true)
            // The scan ends, if there is one.
            await bench.settle()
            // The field goes.
            bench.harness.screenLock.receive(fieldShown: false)
            // The saver is back.
            #expect(await bench.harness.eventually { bench.harness.screenLock.isSaverOn })
        }
        // No more than that, and nothing was typed.
        #expect(bench.camera.starts == FaceUnlockFeature.mostRefusals && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
        // An app that was opened behind the saver, on a Mac that isn't locked.
        let other = try await Bench(before: { $0.screenLock.receive(.saverStarted) })
        // The field, it says.
        other.harness.screenLock.receive(fieldShown: true)
        // Nobody is there to read that Touch ID is needed, so it isn't said.
        #expect(other.harness.said.isEmpty)
        // Stopped.
        await other.feature.stop()
    }

    /// Whoever locks the Mac doesn't want it to unlock, so nothing is scanned in the first seconds, however the lock
    /// screen comes up.
    @Test func quietAfterLocking() async throws {
        // Three seconds.
        #expect(FaceUnlockTiming().quietAfterLock == .seconds(3))
        // Everything stored, and a time that's never over in this test.
        let bench = try await Bench(quietAfterLock: .seconds(600))
        // Touch ID.
        await bench.feature.confirm()
        // Locked by the saver.
        bench.lockBySaver()
        // The field comes up right away.
        bench.harness.screenLock.receive(fieldShown: true)
        // And the display wakes up.
        bench.wake()
        // After a while.
        await bench.settle()
        // Nobody looked.
        #expect(bench.camera.starts == 0 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
    }

    /// A made-up Mac with the real three seconds on a clock that the test moves. Nobody is in front of the camera, so
    /// no scan ends the lock or uses up a try, and one too many would be seen.
    /// - Parameter onKey: Runs after each typed key.
    /// - Returns: The bench, ready for a lock.
    private func quietBench(
        onKey: @escaping @Sendable (MemoryLoginSession, MemoryLockScreenKeys.Key) -> Void = { _, _ in }
    ) async throws -> Bench {
        // As long as in the app.
        let bench = try await Bench(
            quietAfterLock: FaceUnlockTiming().quietAfterLock, time: MadeUpTime(), onKey: onKey)
        // Nobody.
        bench.camera.frames = MadeUpFaces.frames([nil, nil])
        // Touch ID.
        #expect(await bench.feature.confirm() && bench.feature.model.state == .ready)
        // Ready.
        return bench
    }

    /// A key pressed in the first three seconds isn't lost: the camera looks once when they're over. The last three
    /// are so late that the pause after the key ends after them.
    /// - Parameter moment: When the key is pressed, in tenths of a second.
    @Test(arguments: [3, 5, 11, 23, 26, 28, 29]) func earlyKeyLooksOnce(moment: Int) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Locked.
        bench.set(locked: true)
        // One key.
        bench.run(to: 29, [moment: { bench.keys.press(keys: 1) }])
        // After a while.
        await bench.settle()
        // Not yet.
        #expect(bench.camera.starts == 0 && !bench.isShown)
        // The three seconds are over, and so is the pause after the latest key.
        bench.run(to: 34)
        // It looks.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Nobody was there.
        await bench.settle()
        // Half a minute.
        bench.run(to: 300)
        // After a while.
        await bench.settle()
        // Once is all.
        #expect(bench.camera.starts == 1 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
        // Clean.
        #expect(bench.harness.context.resources.isEmpty)
    }

    /// Several single presses are still one look.
    @Test func earlyKeysLookOnce() async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Locked.
        bench.set(locked: true)
        // Somebody who wonders why nothing happens.
        bench.run(
            to: 34,
            [
                // Once.
                5: { bench.keys.press(keys: 1) },
                // Again.
                13: { bench.keys.press(keys: 1) },
                // And again.
                21: { bench.keys.press(keys: 1) },
            ])
        // It looks.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Nobody was there.
        await bench.settle()
        // Half a minute.
        bench.run(to: 300)
        // After a while.
        await bench.settle()
        // Once is all.
        #expect(bench.camera.starts == 1)
        // Stopped.
        await bench.feature.stop()
    }

    /// Without a key the camera stays off, whatever is let go of after ⌃⌘Q. Letting go of Control and Command counts as
    /// much as a press of Shift, and a Q that's held down repeats.
    /// - Parameters:
    ///   - repeated: When Q comes once more, in tenths of a second; nil if it doesn't.
    ///   - release: When Control and Command are let go; nil for a lock without any keys.
    @Test(
        arguments: [
            // A lock without keys, and hands that are quick or slow.
            (nil, nil), (nil, 1), (nil, 3), (nil, 5), (nil, 12), (nil, 27),
            // The same with a Q that repeats, together with letting go or before it.
            (1, 1), (3, 3), (3, 5), (5, 12), (24, 27),
        ] as [(Int?, Int?)])
    func lockAloneLooksNever(repeated: Int?, release: Int?) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Locked.
        bench.set(locked: true)
        // Half a minute, tenth by tenth.
        for tenth in 1...300 {
            // Q.
            if tenth == repeated { bench.keys.press(keys: 1) }
            // One of the two goes up, and the other a moment later.
            if let release, tenth == release || tenth == release + 1 { bench.keys.press(modifiers: 1) }
            // Time goes by.
            bench.run(to: tenth)
        }
        // After a while.
        await bench.settle()
        // Never.
        #expect(bench.camera.starts == 0 && !bench.isShown)
        // Stopped.
        await bench.feature.stop()
    }

    /// Letting go of ⌃⌘Q doesn't use up the key that comes right after it.
    @Test func keyAfterTheShortcutCounts() async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Locked.
        bench.set(locked: true)
        // Control and Command go up, and Space goes down.
        bench.run(to: 34, [3: { bench.keys.press(modifiers: 2) }, 5: { bench.keys.press(keys: 1) }])
        // It looks.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Stopped.
        await bench.feature.stop()
    }

    /// Whoever types the password by hand is left alone, whether they begin early, late or just when the three seconds
    /// are over.
    /// - Parameter start: When they begin, in tenths of a second.
    @Test(arguments: [9, 15, 24, 27, 28, 29, 30]) func earlyKeyThenTyping(start: Int) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Locked.
        bench.set(locked: true)
        // A key for the password field.
        var moments: [Int: @MainActor () -> Void] = [5: { bench.keys.press(keys: 1) }]
        // Then eight letters, five a second.
        for letter in 0..<8 { moments[start + letter * 2] = { bench.keys.press(keys: 1) } }
        // Everything typed.
        bench.run(to: start + 16, moments)
        // After a while.
        await bench.settle()
        // Half a minute.
        bench.run(to: 300)
        // After a while.
        await bench.settle()
        // Nobody looked.
        #expect(bench.camera.starts == 0 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
    }

    /// An unlock ends it. The next lock begins anew, with three seconds and a key of its own.
    @Test func earlyKeyEndsWithTheUnlock() async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Locked.
        bench.set(locked: true)
        // A key, and a finger on the sensor.
        bench.run(to: 24, [5: { bench.keys.press(keys: 1) }, 20: { bench.set(locked: false) }])
        // Locked again.
        bench.set(locked: true)
        // Past the first three seconds, and the second.
        bench.run(to: 80)
        // After a while.
        await bench.settle()
        // Nobody pressed a key in this lock.
        #expect(bench.camera.starts == 0)
        // Unlocked.
        bench.set(locked: false)
        // Locked for the third time.
        bench.set(locked: true)
        // With a key, but the three seconds aren't over.
        bench.run(to: 108, [90: { bench.keys.press(keys: 1) }])
        // After a while.
        await bench.settle()
        // Not yet.
        #expect(bench.camera.starts == 0)
        // Now they are.
        bench.run(to: 110)
        // It looks.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Stopped.
        await bench.feature.stop()
    }

    /// The display goes dark before the three seconds are over, so nobody looks then, and the key doesn't count later.
    /// - Parameter wake: When it's bright again, in tenths of a second.
    @Test(arguments: [18, 50]) func earlyKeyEndsWithTheDisplay(wake: Int) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Waking up alone doesn't start a scan, or it would hide one that the key started.
        bench.harness.settings[FaceUnlockSettings.scansOnWake] = false
        // Locked.
        bench.set(locked: true)
        // A key, and the dark.
        bench.run(
            to: 100,
            [
                // Early.
                5: { bench.keys.press(keys: 1) },
                // Dark.
                12: { bench.harness.screenLock.receive(.displaysSlept) },
                // Bright.
                wake: { bench.harness.screenLock.receive(.displaysWoke) },
            ])
        // After a while.
        await bench.settle()
        // Nobody looked.
        #expect(bench.camera.starts == 0)
        // Another key.
        bench.run(to: 110, [102: { bench.keys.press(keys: 1) }])
        // That one works as always.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Stopped.
        await bench.feature.stop()
    }

    /// The screen saver locked the Mac, and a key within three seconds brings the password field: the camera looks once
    /// when they're over, also when the lock screen waking up asks for a look at about the same time.
    /// - Parameters:
    ///   - onWake: Whether waking up starts a scan, too.
    ///   - moment: When the key is pressed, in tenths of a second.
    @Test(arguments: [true, false], [5, 15, 25]) func earlyKeyEndsTheSaver(onWake: Bool, moment: Int) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Both ways to start one, or only the key.
        bench.harness.settings[FaceUnlockSettings.scansOnWake] = onWake
        // Locked by the saver.
        bench.lockBySaver()
        // The key, and a moment later the field.
        bench.run(
            to: moment + 4,
            [
                // One key.
                moment: { bench.keys.press(keys: 1) },
                // The field.
                moment + 2: { bench.harness.screenLock.receive(fieldShown: true) },
            ])
        // The look for the field comes 0.7 seconds after it. If the three seconds aren't over by then, it comes now.
        if moment + 9 < 30 {
            // After a while.
            await bench.settle()
            // Too early for that one.
            #expect(bench.camera.starts == 0)
        }
        // They're over.
        bench.run(to: 34)
        // It looks.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Nobody was there.
        await bench.settle()
        // Half a minute.
        bench.run(to: 300)
        // After a while.
        await bench.settle()
        // Once is all.
        #expect(bench.camera.starts == 1)
        // Stopped.
        await bench.feature.stop()
    }

    /// A screen saver that covers the screen when the three seconds are over keeps the camera off, and the key doesn't
    /// count later.
    /// - Parameter comesBack: Whether the password field was there in between.
    @Test(arguments: [false, true]) func earlyKeyWaitsForNoSaver(comesBack: Bool) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Only the key could start one.
        bench.harness.settings[FaceUnlockSettings.scansOnWake] = false
        // Locked by the saver.
        bench.lockBySaver()
        // A key.
        bench.run(to: 10, [5: { bench.keys.press(keys: 1) }])
        // The field comes and goes.
        if comesBack {
            // There.
            bench.harness.screenLock.receive(fieldShown: true)
            // Gone.
            bench.harness.screenLock.receive(fieldShown: false)
            // The saver is back.
            #expect(await bench.harness.eventually { bench.harness.screenLock.isSaverOn })
        }
        // The three seconds are over.
        bench.run(to: 60)
        // After a while.
        await bench.settle()
        // Nobody looked behind the saver.
        #expect(bench.camera.starts == 0 && bench.harness.screenLock.isSaverOn)
        // The pointer moves, and the field comes up.
        bench.harness.screenLock.receive(fieldShown: true)
        // For a while.
        bench.run(to: 300)
        // After a while.
        await bench.settle()
        // The key isn't remembered for that long.
        #expect(bench.camera.starts == 0)
        // Stopped.
        await bench.feature.stop()
    }

    /// What keeps Face Unlock from looking.
    enum Hindrance: CaseIterable {
        /// The password hasn't been checked since it failed.
        case unprovenPassword
        /// Typing isn't allowed any more.
        case permission
        /// Only some program said that the Mac is locked.
        case forgedLock
        /// The user doesn't want a key press to start a scan.
        case setting
    }

    /// An early key opens nothing that's closed: the same has to be in order as for any other key, at the end of the
    /// three seconds.
    @Test(arguments: Hindrance.allCases) func earlyKeyPassesNoGuard(hindrance: Hindrance) async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Switched off before the lock.
        if hindrance == .setting { bench.harness.settings[FaceUnlockSettings.scansOnKey] = false }
        // Locked.
        bench.set(locked: true)
        // The window server says otherwise.
        if hindrance == .forgedLock { bench.harness.session.set(LoginSessionState(isLocked: false)) }
        // A key, and something that goes missing after it.
        bench.run(
            to: 50,
            [
                // Early.
                5: { bench.keys.press(keys: 1) },
                // Before the end.
                20: {
                    // One of them.
                    switch hindrance {
                    // As after a wrong password.
                    case .unprovenPassword: bench.harness.settings[FaceUnlockSettings.needsPassword] = true
                    // Taken back in System Settings.
                    case .permission: bench.keys.allow(false)
                    // These were there before.
                    case .forgedLock, .setting: break
                    }
                },
            ])
        // After a while.
        await bench.settle()
        // The camera stayed off, and nothing was read or typed.
        #expect(bench.camera.starts == 0 && bench.vault.passwordReads == 0 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
    }

    /// The look after an early key is one of the three that strangers get, not one more.
    @Test func earlyKeyIsNoExtraTry() async throws {
        // Three seconds.
        let bench = try await quietBench()
        // Somebody else.
        bench.camera.frames = MadeUpFaces.frames(
            Array(repeating: MadeUpFaces.face(similarity: 0.6), count: 200))
        // Locked.
        bench.set(locked: true)
        // An early key.
        bench.run(to: 30, [5: { bench.keys.press(keys: 1) }])
        // The first look.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // Until it's over.
        await bench.settle()
        // More keys than there are tries.
        for turn in 1...5 {
            // One, and a pause.
            bench.run(to: 30 + turn * 100, [turn * 100: { bench.keys.press(keys: 1) }])
            // Until the scan is over.
            await bench.settle()
        }
        // Three in all.
        #expect(bench.camera.starts == FaceUnlockFeature.mostRefusals && bench.keys.typed.isEmpty)
        // The password was never read.
        #expect(bench.vault.passwordReads == 0)
        // Stopped.
        await bench.feature.stop()
    }

    /// The whole way: an early key, the user's face, and the password once. The early key is deleted from the field
    /// first, or it would be part of the password.
    @Test func earlyKeyUnlocksForTheUser() async throws {
        // Return unlocks the made-up Mac.
        let bench = try await quietBench { session, key in
            // Like the real one.
            if key == .enter { session.set(LoginSessionState(isLocked: false)) }
        }
        // The user.
        bench.camera.frames = MadeUpFaces.blinking
        // Locked.
        bench.set(locked: true)
        // An early key.
        bench.run(to: 30, [5: { bench.keys.press(keys: 1) }])
        // The password was typed.
        #expect(await bench.harness.eventually { bench.keys.typed.last == .enter })
        // Once, after a Delete for the key and one more, as always.
        #expect(bench.text == MadeUpPasswords.right && bench.keys.typed.count { $0 == .delete } == 2)
        // One look and one Return.
        #expect(bench.camera.starts == 1 && bench.keys.typed.count { $0 == .enter } == 1)
        // Unlocked.
        bench.set(locked: false)
        // It worked, and the island says so.
        #expect(bench.feature.model.phase == .unlocked && !bench.harness.settings[FaceUnlockSettings.needsPassword])
        // Stopped.
        await bench.feature.stop()
    }

    /// Whoever starts to type while the camera looks after an early key is left alone.
    @Test func typingEndsTheLookAfterAnEarlyKey() async throws {
        // Three seconds.
        let bench = try await quietBench()
        // The user.
        bench.camera.frames = MadeUpFaces.blinking
        // Two keys while the camera looks. One more than the one that may still come.
        bench.camera.onFrame = { [keys = bench.keys] index in if index == 4 { keys.press(keys: 2) } }
        // Locked.
        bench.set(locked: true)
        // An early key.
        bench.run(to: 30, [5: { bench.keys.press(keys: 1) }])
        // It looks.
        #expect(await bench.harness.eventually { bench.camera.starts == 1 })
        // After a while.
        await bench.settle()
        // Nothing was read or typed.
        #expect(bench.vault.passwordReads == 0 && bench.keys.typed.isEmpty)
        // Stopped.
        await bench.feature.stop()
    }

    /// A setup that takes too long wipes the password and starts over, and Touch ID doesn't last for a new
    /// face either.
    @Test func setupRunsOutOfTime() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Impatient.
        let patience = FaceSetupModel.Patience(password: .milliseconds(30), face: .milliseconds(60))
        // From the beginning.
        let model = FaceSetupModel(purpose: .everything, feature: bench.feature, patience: patience)
        // Read.
        model.understands = true
        // On.
        model.accept()
        // The right password.
        await model.check(MadeUpPasswords.right)
        // Then nothing. It asks for the password again.
        #expect(await bench.harness.eventually { model.step == .password && model.problem == .tookTooLong })
        // Closed.
        model.end()
        // An empty room.
        (bench.camera.frames, bench.camera.staysOn) = (MadeUpFaces.frames([nil]), true)
        // Only a new face.
        let face = FaceSetupModel(purpose: .face, feature: bench.feature, patience: patience)
        // Touch ID.
        await face.confirm()
        // It asks for a finger again, with the camera off.
        #expect(await bench.harness.eventually { face.step == .confirm && face.problem == .tookTooLong })
        // Off.
        #expect(!bench.camera.isOn && bench.vault.face() == MadeUpFaces.template)
        // Closed.
        face.end()
        // Stopped.
        await bench.feature.stop()
    }

    /// What's stored can be removed while Face Unlock is off, and a shorter time for Touch ID counts at
    /// once.
    @Test func removesWhileOff() async throws {
        // Everything stored.
        let bench = try await Bench()
        // Two weeks.
        bench.harness.settings[FaceUnlockSettings.authorizationDays] = 14
        // Touch ID.
        await bench.feature.confirm()
        // The end.
        let end = try #require(bench.feature.authorization.end)
        // One day.
        bench.harness.settings[FaceUnlockSettings.authorizationDays] = 1
        // Looked at again.
        bench.feature.updateState()
        // Thirteen days earlier.
        #expect(bench.feature.authorization.end == end - .seconds(13 * 86_400))
        // Off.
        await bench.feature.stop()
        // Still stored.
        #expect(bench.vault.hasItems())
        // Removed.
        #expect(await FaceUnlockFeature.removeStored(from: bench.vault, settings: bench.harness.settings))
        // Gone.
        #expect(!bench.vault.hasItems() && !bench.harness.settings[FaceUnlockSettings.isSetUp])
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

    /// A real island on a 14-inch MacBook Pro, without a window.
    private static func makeIsland() -> IslandController {
        // Settings of its own.
        let island = IslandController(
            displayID: 1,
            layout: IslandLayout(
                geometry: NotchGeometry(
                    screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                    notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)),
            settings: SettingsStore(defaults: MemoryDefaults()), motion: MotionSystem(readSystemReduceMotion: { true }),
            scheduler: TaskIslandScheduler(), input: SystemIslandInputMonitor())
        // On screen.
        island.setHideReasons([])
        // Ready.
        return island
    }

    /// Whoever opens the app hears at once that Touch ID is needed, with a button for it. macOS's dialog comes only
    /// after a click, and only once for each.
    @Test func asksForTouchIDAtTheStart() async throws {
        // Everything stored, and the app was just opened.
        let bench = try await Bench()
        // Said.
        #expect(bench.harness.said == [FaceUnlockNeed.touchID.title])
        // The message.
        let popup = try #require(bench.harness.popups.popups.first)
        // With buttons, never lost to another card, and not held during a Focus.
        #expect(popup.card != nil && popup.waitsItsTurn && popup.importance == .urgent)
        // Time enough to reach the button.
        #expect(popup.duration >= 15)
        // Nobody reads it on the lock screen.
        #expect(!popup.showsWhenLocked)
        // After a while.
        await bench.settle()
        // Nothing has asked for Touch ID by itself.
        #expect(bench.owner.asked == 0 && bench.feature.model.state == .needsConfirmation)
        // What's on the card.
        let card = try #require(bench.card)
        // Clicked twice, as people do.
        card.act()
        // The second.
        card.act()
        // It works from now on.
        #expect(await bench.harness.eventually { bench.feature.model.state == .ready })
        // Asked once.
        #expect(bench.owner.asked == 1)
        // Locked.
        bench.set(locked: true)
        // Unlocked.
        bench.set(locked: false)
        // Nothing to say any more.
        #expect(bench.harness.said.count == 1)
        // Stopped.
        await bench.feature.stop()
    }

    /// It's said once for each start of the app, and once more after an unlock. Whoever doesn't want it isn't asked
    /// again, and closing the card asks for nothing.
    @Test func asksOnceForEachStart() async throws {
        // Everything stored, and the app was just opened.
        let bench = try await Bench()
        // Said.
        #expect(bench.harness.said.count == 1)
        // Read.
        bench.card?.shown()
        // Not now.
        bench.card?.close()
        // The display goes dark and comes back, without a lock.
        bench.wake()
        // The screen saver, too.
        bench.harness.screenLock.receive(.saverStarted)
        // Over.
        bench.harness.screenLock.receive(.saverStopped)
        // Switched off.
        await bench.feature.stop()
        // And on again, in the same run of the app.
        try await bench.feature.start()
        // Not said again.
        #expect(bench.harness.said.count == 1)
        // Locked.
        bench.set(locked: true)
        // Not there.
        #expect(bench.harness.said.count == 1)
        // Unlocked by hand.
        bench.set(locked: false)
        // Now it is, with the same button.
        #expect(bench.harness.said.count == 2 && bench.harness.popups.popups.last?.card != nil)
        // Read.
        bench.card?.shown()
        // The user says no to macOS.
        bench.owner.answer = false
        // Clicked.
        bench.card?.act()
        // Asked.
        #expect(await bench.harness.eventually { bench.owner.asked == 1 })
        // Locked.
        bench.set(locked: true)
        // And unlocked once more.
        bench.set(locked: false)
        // That's enough.
        #expect(bench.harness.said.count == 2 && bench.owner.asked == 1)
        // Stopped.
        await bench.feature.stop()
    }

    /// Nothing is said on a locked or dark Mac. The message comes when somebody is there, once.
    @Test func asksNobodyOnALockedMac() async throws {
        // The app was updated while the Mac was locked.
        let locked = try await Bench(before: { $0.session.set(LoginSessionState(isLocked: true)) })
        // Awake.
        locked.wake()
        // After a while.
        await locked.settle()
        // Nothing, and the island isn't wanted there either.
        #expect(locked.harness.said.isEmpty && !locked.isShown && !locked.harness.screenLock.wantsIsland)
        // Unlocked.
        locked.set(locked: false)
        // Said.
        #expect(locked.harness.said == [FaceUnlockNeed.touchID.title])
        // Read.
        locked.card?.shown()
        // A display that comes back isn't another start.
        locked.wake()
        // Still once.
        #expect(locked.harness.said.count == 1)
        // Stopped.
        await locked.feature.stop()
        // Opened with the display asleep, or behind the screen saver, but not locked.
        for (ends, begins) in [
            ScreenLockEvent.displaysWoke: ScreenLockEvent.displaysSlept, .saverStopped: .saverStarted,
        ] {
            // Nobody is there.
            let bench = try await Bench(before: { $0.screenLock.receive(begins) })
            // Nothing.
            #expect(bench.harness.said.isEmpty)
            // Somebody is.
            bench.harness.screenLock.receive(ends)
            // Said.
            #expect(bench.harness.said.count == 1)
            // Stopped.
            await bench.feature.stop()
        }
    }

    /// A message nobody saw, because the Mac was locked too soon or a video hid the island, doesn't count as said.
    @Test func unseenMessagesComeAgain() async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // A video fills the screen.
        island.setHideReasons([.fullScreen])
        // The app starts.
        let bench = try await Bench(island: island)
        // The message waits.
        #expect(bench.harness.said.count == 1 && island.popup == nil)
        // The display goes dark and comes back.
        bench.wake()
        // It still waits, and there's only one.
        #expect(bench.harness.said.count == 1)
        // Locked and unlocked twice, still with the video.
        for count in 2...3 {
            // Locked.
            bench.set(locked: true)
            // Unlocked.
            bench.set(locked: false)
            // A new one waits.
            #expect(bench.harness.said.count == count && island.popup == nil)
        }
        // The video ends.
        island.setHideReasons([])
        // There it is, and only this one.
        #expect(island.popup?.title == FaceUnlockNeed.touchID.title)
        // Read.
        bench.card?.shown()
        // Its time is up.
        island.dismissPopup()
        // Nothing after it.
        #expect(island.popup == nil)
        // Locked.
        bench.set(locked: true)
        // Unlocked.
        bench.set(locked: false)
        // The display once more.
        bench.wake()
        // It was said.
        #expect(bench.harness.said.count == 3 && island.popup == nil)
        // Stopped.
        await bench.feature.stop()
    }

    /// Without a setup, or when something else is missing, a start says nothing about Touch ID.
    @Test func asksOnlyWhenTouchIDIsMissing() async throws {
        // Nothing stored.
        let empty = try await Bench(isSetUp: false)
        // Nothing to say.
        #expect(empty.harness.said.isEmpty)
        // Stopped.
        await empty.feature.stop()
        // The password has to be checked first.
        let bench = try await Bench(before: { $0.settings[FaceUnlockSettings.needsPassword] = true })
        // Touch ID wouldn't help.
        #expect(bench.harness.said.isEmpty)
        // Locked.
        bench.set(locked: true)
        // Unlocked.
        bench.set(locked: false)
        // Said what does.
        #expect(bench.harness.said == [FaceUnlockNeed.password.title])
        // Stopped.
        await bench.feature.stop()
    }

    /// Whatever is missing, the island says it after the unlock, once, with a button for it. The padlock keeps the
    /// island on the lock screen for a moment longer, and that mustn't cost the message. Nobody reads it there.
    @Test(arguments: FaceUnlockNeed.allCases, [false, true])
    func saysWhatsMissingAfterTheUnlock(need: FaceUnlockNeed, hasPadlock: Bool) async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // Everything stored.
        let bench = try await Bench(island: island)
        // Something goes missing.
        #expect(await bench.lose(need))
        // The padlock has the island above the lock screen.
        if hasPadlock { island.setLocked(true) }
        // How often the camera and Touch ID were used until now.
        let before = (bench.camera.starts, bench.owner.asked)
        // Only the message at the start was said, and it's gone.
        #expect(bench.harness.said == [FaceUnlockNeed.touchID.title] && island.popup == nil)
        // Unlocked by hand.
        bench.set(locked: false)
        // The padlock opens.
        if hasPadlock {
            // The island is still on the lock screen, and nothing can be read there.
            #expect(island.popup == nil)
            // It's back in its place.
            island.setLocked(false)
        }
        // There it is, with room for its button.
        let popup = try #require(island.popup)
        // The right one.
        #expect(popup.title == need.title && island.layout.popupCard == FaceUnlockCard.size)
        // Never lost to another card, not held during a Focus, never on the lock screen, and with time to reach it.
        #expect(
            popup.waitsItsTurn && popup.importance == .urgent && !popup.showsWhenLocked && popup.duration >= 15)
        // After a while.
        await bench.settle()
        // Nothing has asked for Touch ID, the camera or the password by itself.
        #expect((bench.camera.starts, bench.owner.asked) == before && bench.desktop.setups.isEmpty)
        // Read.
        bench.card(of: popup)?.shown()
        // Its time is up.
        island.dismissPopup()
        // Locked.
        bench.set(locked: true)
        // And unlocked once more.
        bench.set(locked: false)
        // It was said.
        #expect(island.popup == nil && bench.harness.said.count == 2)
        // Stopped.
        await bench.feature.stop()
    }

    /// Another card that's up when the Mac is unlocked, or comes right after, doesn't cost the message either.
    @Test(arguments: FaceUnlockNeed.allCases) func missingThingsWaitForOtherCards(need: FaceUnlockNeed) async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // Everything stored.
        let bench = try await Bench(island: island)
        // Something goes missing.
        #expect(await bench.lose(need))
        // The greeting, on the same island.
        let greeting = GreetingFeature(context: bench.harness.context)
        // It's up at the unlock.
        greeting.greet()
        // Unlocked by hand.
        bench.set(locked: false)
        // The greeting may finish.
        #expect(island.popup?.systemImage == "hand.wave.fill")
        // Its time is up.
        island.dismissPopup()
        // There it is.
        #expect(island.popup?.title == need.title)
        // Another card comes right after it.
        greeting.greet()
        // It takes the place.
        #expect(island.popup?.systemImage == "hand.wave.fill")
        // Its time is up.
        island.dismissPopup()
        // The message is back.
        #expect(island.popup?.title == need.title)
        // Stopped.
        await bench.feature.stop()
        // Gone with the feature.
        #expect(island.popup == nil)
    }

    /// It counts as said once it was on screen: not while a video hides the island, and not if the Mac is locked again
    /// before that.
    @Test(arguments: FaceUnlockNeed.allCases) func missingThingsCountOnceSeen(need: FaceUnlockNeed) async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // Everything stored.
        let bench = try await Bench(island: island)
        // Something goes missing.
        #expect(await bench.lose(need))
        // A video fills the screen.
        island.setHideReasons([.fullScreen])
        // Unlocked by hand.
        bench.set(locked: false)
        // It waits.
        #expect(bench.harness.said.count == 2 && island.popup == nil)
        // Locked again, before anybody saw it.
        bench.set(locked: true)
        // The video ends there.
        island.setHideReasons([])
        // Nothing comes on a locked Mac.
        #expect(island.popup == nil)
        // Unlocked.
        bench.set(locked: false)
        // Now it's there.
        #expect(island.popup?.title == need.title && bench.harness.said.count == 3)
        // Read.
        bench.card?.shown()
        // Put away.
        bench.card?.close()
        // Locked.
        bench.set(locked: true)
        // Unlocked.
        bench.set(locked: false)
        // Once is enough.
        #expect(island.popup == nil && bench.harness.said.count == 3)
        // Stopped.
        await bench.feature.stop()
    }

    /// A card that waits doesn't come any more once the user has done something about it, and the next time something is
    /// missing is news again.
    @Test(arguments: [FaceUnlockNeed.password, .face, .setup])
    func settledThingsAreNotSaid(need: FaceUnlockNeed) async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // Everything stored.
        let bench = try await Bench(island: island)
        // Something goes missing.
        #expect(await bench.lose(need))
        // The padlock has the island.
        island.setLocked(true)
        // Unlocked by hand.
        bench.set(locked: false)
        // The card waits.
        #expect(bench.harness.said.last == need.title && island.popup == nil)
        // Meanwhile the user is through with the setup in Settings: a new password, and a new scan with it.
        #expect(
            await bench.feature.store(
                password: SecretBytes(typed: MadeUpPasswords.right), template: MadeUpFaces.template))
        // Touch ID was a moment ago.
        bench.feature.openWindow()
        // The island is back.
        island.setLocked(false)
        // Nothing to say.
        #expect(bench.feature.model.state == .ready && island.popup == nil)
        // The same thing goes missing again.
        #expect(await bench.lose(need))
        // Unlocked by hand.
        bench.set(locked: false)
        // Said again.
        #expect(island.popup?.title == need.title)
        // Read this time.
        bench.card?.shown()
        // The user does something about it once more.
        #expect(
            await bench.feature.store(
                password: SecretBytes(typed: MadeUpPasswords.right), template: MadeUpFaces.template))
        // With Touch ID.
        bench.feature.openWindow()
        // The card goes from the screen as well.
        #expect(bench.feature.model.state == .ready && island.popup == nil)
        // The same thing once more.
        #expect(await bench.lose(need))
        // Unlocked by hand.
        bench.set(locked: false)
        // Although it was read before, this is news.
        #expect(island.popup?.title == need.title)
        // Removed in Settings.
        await bench.feature.remove()
        // Then nothing is missing.
        #expect(bench.feature.model.state == .notSetUp && island.popup == nil)
        // Stopped.
        await bench.feature.stop()
    }

    /// Each button opens what the one in Settings opens, once. Before the click nothing does, and opening the same thing
    /// in Settings takes the card down.
    @Test(arguments: [
        (FaceUnlockNeed.password, FaceSetupModel.Purpose.password, "New Password…"), (.face, .face, "Scan Again…"),
        (.setup, .everything, "Set Up…"),
    ])
    func buttonsOpenTheSetup(need: FaceUnlockNeed, purpose: FaceSetupModel.Purpose, word: String) async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // Everything stored.
        let bench = try await Bench(island: island)
        // Something goes missing.
        #expect(await bench.lose(need))
        // Unlocked by hand.
        bench.set(locked: false)
        // Nothing opens by itself.
        #expect(bench.desktop.setups.isEmpty)
        // How often the camera and Touch ID were used until now.
        let before = (bench.camera.starts, bench.owner.asked)
        // The message.
        let popup = try #require(island.popup)
        // What's on the card.
        let card = try #require(bench.card(of: popup))
        // The word from Settings.
        #expect(card.need.action == word)
        // Clicked twice, as people do.
        card.act()
        // The second.
        card.act()
        // One setup, the right one, and the card is gone.
        #expect(bench.desktop.setups == [purpose] && island.popup == nil)
        // After a while.
        await bench.settle()
        // The setup itself asks for nothing before the next click.
        #expect((bench.camera.starts, bench.owner.asked) == before)
        // Locking closes it.
        bench.set(locked: true)
        // Unlocked by hand. Nobody saw the card, as far as the test says, so it comes again.
        bench.set(locked: false)
        // There it is.
        #expect(island.popup?.title == need.title)
        // This time in Settings.
        bench.feature.openSetup(purpose)
        // The card is gone, too.
        #expect(bench.desktop.setups == [purpose, purpose] && island.popup == nil)
        // Stopped.
        await bench.feature.stop()
    }

    /// Touch ID, as asked for with the palette's command, only answers the message that's about it.
    @Test func touchIDDoesNotReplaceThePassword() async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // Everything stored.
        let bench = try await Bench(island: island)
        // The password didn't work.
        #expect(await bench.lose(.password))
        // Unlocked by hand.
        bench.set(locked: false)
        // Said.
        #expect(island.popup?.title == FaceUnlockNeed.password.title)
        // Read.
        bench.card?.shown()
        // The user confirms with a finger.
        #expect(await bench.feature.confirm())
        // The password is still missing, and still said.
        #expect(bench.feature.model.state == .needsPassword && island.popup?.title == FaceUnlockNeed.password.title)
        // Put away.
        bench.card?.close()
        // Locked.
        bench.set(locked: true)
        // Unlocked.
        bench.set(locked: false)
        // It was said, and nothing has changed since.
        #expect(island.popup == nil && bench.harness.said.count == 2)
        // Stopped.
        await bench.feature.stop()
    }

    /// The message goes as soon as it isn't true any more, and a locked Mac doesn't keep it.
    @Test func messageGoesWhenItsDone() async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // The app was just opened.
        let bench = try await Bench(island: island)
        // Up, with room for the card.
        #expect(
            island.popup?.title == FaceUnlockNeed.touchID.title && island.layout.popupCard == FaceUnlockCard.size)
        // The user says no to macOS.
        bench.owner.answer = false
        // Asked in Settings.
        await bench.feature.confirm()
        // Gone anyway, so the button can't open another dialog.
        #expect(island.popup == nil && bench.feature.model.state == .needsConfirmation)
        // The display goes dark and comes back.
        bench.wake()
        // Whoever has just said no isn't asked again for that.
        #expect(bench.harness.said.count == 1)
        // Off, which closes the window, and on again.
        await bench.feature.stop()
        // On.
        try await bench.feature.start()
        // Locked and unlocked.
        bench.set(locked: true)
        // The island is still on the lock screen for the padlock's last movement.
        island.setLocked(true)
        // Unlocked.
        bench.set(locked: false)
        // It isn't shown there.
        #expect(bench.harness.said.count == 2 && island.popup == nil)
        // The island is back.
        island.setLocked(false)
        // Now it's there.
        #expect(island.popup?.title == FaceUnlockNeed.touchID.title)
        // Read.
        bench.card?.shown()
        // Locked again right away.
        bench.set(locked: true)
        // Not under the lock screen.
        #expect(island.popup == nil)
        // Nor above it.
        island.setLocked(true)
        // Nor afterwards: it was said.
        bench.set(locked: false)
        // The island is back.
        island.setLocked(false)
        // Nothing.
        #expect(island.popup == nil && bench.harness.said.count == 2)
        // Stopped.
        await bench.feature.stop()
        // Another start of the app.
        let other = try await Bench(island: island)
        // Up.
        #expect(island.popup != nil)
        // Confirmed in Settings.
        await other.feature.confirm()
        // Gone.
        #expect(island.popup == nil && other.feature.model.state == .ready)
        // Stopped.
        await other.feature.stop()
        // And another one.
        let last = try await Bench(island: island)
        // Up.
        #expect(island.popup != nil)
        // Switched off.
        await last.feature.stop()
        // Gone with the feature.
        #expect(island.popup == nil)
    }

    /// The greeting and the news about an update come right after it and take its place. It's back once they're done.
    @Test func messageOutlastsTheGreeting() async throws {
        // The island.
        let island = Self.makeIsland()
        // Its timers end with the test.
        defer { island.tearDown() }
        // The app was just opened.
        let bench = try await Bench(island: island)
        // Features start in the order of their names, so the greeting comes after it.
        #expect(FaceUnlockFeature.id < GreetingFeature.id)
        // The greeting, on the same island.
        let greeting = GreetingFeature(context: bench.harness.context)
        // Hello.
        greeting.greet()
        // It shows.
        #expect(island.popup?.systemImage == "hand.wave.fill")
        // Its time is up.
        island.dismissPopup()
        // The message is still there.
        #expect(island.popup?.title == FaceUnlockNeed.touchID.title)
        // Its button works.
        bench.card(of: try #require(island.popup))?.act()
        // Ready.
        #expect(await bench.harness.eventually { bench.feature.model.state == .ready })
        // Gone.
        #expect(island.popup == nil)
        // Stopped.
        await bench.feature.stop()
    }

    /// The card's buttons have names for VoiceOver and do what they say, pressed the way VoiceOver does it. The card
    /// also says when it's there.
    @Test(arguments: FaceUnlockNeed.allCases) func cardButtonsWork(need: FaceUnlockNeed) async throws {
        // What was pressed.
        var pressed: [String] = []
        // Whether it was there.
        var isShown = false
        // Its size on the island.
        let size = FaceUnlockCard.size
        // Never shown.
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        // The test's to release.
        window.isReleasedWhenClosed = false
        // Closed at the end.
        defer { window.close() }
        // SwiftUI only says what's in a view while somebody asks.
        let (key, app) = ("AXEnhancedUserInterface", NSApplication.shared)
        // Another test may be asking right now.
        let was = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue()
        // How it's changed.
        let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        // On.
        _ = app.perform(setValue, with: true as NSNumber, with: key)
        // And back.
        defer { _ = app.perform(setValue, with: was ?? false as NSNumber, with: key) }
        // The card.
        window.contentView = NSHostingView(
            rootView: FaceUnlockCard(
                need: need, act: { pressed.append("act") }, close: { pressed.append("close") },
                shown: { isShown = true }
            )
            // As large as on the island.
            .frame(width: size.width, height: size.height))
        // In its place.
        window.contentView?.layoutSubtreeIfNeeded()
        // Everything VoiceOver could reach.
        var (elements, found): ([Any], [NSObject]) = ([try #require(window.contentView)], [])
        // One after the other.
        while let element = elements.popLast() {
            // SwiftUI's own elements only answer by name.
            guard let element = element as? NSObject else { continue }
            // Noted.
            found.append(element)
            // What's in it.
            if element.responds(to: NSSelectorFromString("accessibilityChildren")) {
                // Later.
                elements += element.value(forKey: "accessibilityChildren") as? [Any] ?? []
            }
        }
        // Both buttons.
        for name in [need.action, "Close"] {
            // By their names.
            let button = try #require(
                found.first {
                    // What it's called.
                    $0.responds(to: NSSelectorFromString("accessibilityLabel"))
                        && $0.value(forKey: "accessibilityLabel") as? String == name
                }, "\(name)")
            // Pressed.
            _ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
        }
        // Each once.
        #expect(pressed == ["act", "close"])
        // SwiftUI says so a moment later.
        for _ in 0..<500 where !isShown { try await Task.sleep(for: .milliseconds(10)) }
        // It did.
        #expect(isShown)
    }

    /// The app has one note for its whole run, however often the feature is made.
    @Test func oneNoteForEachRun() {
        // Two makings, as when it's switched off and on.
        let (first, second) = (FaceUnlockParts.system(), FaceUnlockParts.system())
        // The same note.
        #expect(first.startNote === second.startNote)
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
