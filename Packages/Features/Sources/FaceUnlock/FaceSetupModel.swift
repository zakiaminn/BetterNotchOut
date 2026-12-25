// Foundation provides dates.
import Foundation
// NotchKit provides permissions.
import NotchKit
// Observation publishes the steps to the window.
import Observation
// QuartzCore provides the camera's layer.
import QuartzCore

/// The guided setup: what it is and isn't, the password, the permissions, the face, Touch ID.
///
/// Nothing is stored before the last step. Closing the window at any point wipes the password and the
/// prints.
@MainActor
@Observable
final class FaceSetupModel {
    /// What the setup is for.
    enum Purpose: Equatable {
        /// Everything, for the first time.
        case everything
        /// A new scan of the face.
        case face
        /// A new password. The face is scanned again too: what's stored can't show whose face it is, and a
        /// program may have put another one there.
        case password
    }

    /// Where the setup is.
    enum Step: Equatable {
        /// What it is, with the warning.
        case welcome
        /// The Mac's password.
        case password
        /// The camera and typing.
        case permissions
        /// The face.
        case scan
        /// Touch ID, and storing everything.
        case confirm
        /// It worked.
        case done
        /// The Keychain didn't take it, and nothing is stored. The window has to be opened again.
        case failed
    }

    /// What's wrong with the last try.
    enum Problem: Equatable {
        /// The password isn't the user's.
        case wrongPassword
        /// Too many of those.
        case tooManyTries
        /// The system couldn't check it.
        case cannotCheck
        /// There's no camera.
        case noCamera
        /// Touch ID didn't say yes.
        case notConfirmed
        /// Nothing happened for a while, so the password or the Touch ID doesn't count any more.
        case tookTooLong
    }

    /// How many wrong passwords end the setup. macOS may lock an account after too many.
    static let mostTries = 3

    /// How long the user may take. Tests are faster.
    struct Patience {
        /// From the checked password to the end, since the password is in memory all that time.
        var password: Duration = .seconds(300)
        /// From Touch ID to the end of a new scan, so nobody else can take the user's place in front of the
        /// camera much later.
        var face: Duration = .seconds(90)
    }

    /// What it's for.
    let purpose: Purpose
    /// Where it is.
    private(set) var step: Step
    /// What's wrong.
    private(set) var problem: Problem?
    /// Whether something is being checked.
    private(set) var isBusy = false
    /// Whether the user ticked that it isn't a security feature.
    var understands = false
    /// The scan.
    private(set) var enrollment = FaceEnrollment()
    /// What the camera sees; nil while it's off.
    private(set) var preview: CALayer?
    /// The name of the camera that's on.
    private(set) var cameraName: String?

    /// The feature.
    @ObservationIgnored private weak var feature: FaceUnlockFeature?
    /// Everything that touches the system.
    @ObservationIgnored private let parts: FaceUnlockParts
    /// The camera the user chose, as it was when the setup began. Another program could change the setting in
    /// the middle of it.
    @ObservationIgnored private let camera: String
    /// The checked password. Wiped at the end.
    @ObservationIgnored private var password: SecretBytes?
    /// The finished face.
    @ObservationIgnored private var template: FaceTemplate?
    /// How many passwords were wrong.
    @ObservationIgnored private var tries = 0
    /// The running scan.
    @ObservationIgnored private var scan: Task<Void, Never>?
    /// Whether the window was closed.
    @ObservationIgnored private var hasEnded = false
    /// How long the user may take.
    @ObservationIgnored private let patience: Patience
    /// Notices when that's over.
    @ObservationIgnored private let alarm = DeadlineAlarm()

    /// Starts the setup.
    /// - Parameters:
    ///   - purpose: What it's for.
    ///   - feature: The feature.
    ///   - patience: How long the user may take.
    init(purpose: Purpose, feature: FaceUnlockFeature, patience: Patience = Patience()) {
        // Kept.
        self.purpose = purpose
        // Kept.
        self.patience = patience
        // Kept.
        self.feature = feature
        // Its parts.
        parts = feature.parts
        // Which camera to use.
        camera = feature.context.settings[FaceUnlockSettings.camera]
        // The warning comes first, unless there was one before.
        step =
            switch purpose {
            // From the beginning.
            case .everything: .welcome
            // Straight to Touch ID: whoever changes the face has to be the owner.
            case .face: .confirm
            // The warning was read before.
            case .password: .password
            }
    }

    /// Whether both permissions are there.
    var isAllowed: Bool {
        // The camera and typing.
        feature?.context.permissions.state(of: .camera) == .granted && parts.keys.isAllowed()
    }

    /// The permissions, for their rows.
    var permissions: PermissionsCenter? {
        // The app's.
        feature?.context.permissions
    }

    /// Goes on after the warning. The box has to be ticked.
    func accept() {
        // Read and understood.
        guard step == .welcome, understands else { return }
        // Next.
        step = .password
    }

    /// Checks the password with the system.
    /// - Parameter text: What was typed.
    func check(_ text: String) async {
        // One check at a time, and not too many.
        guard step == .password, !isBusy, !text.isEmpty, tries < Self.mostTries else { return }
        // Into memory that can be wiped.
        let typed = SecretBytes(typed: text)
        // Checking.
        (isBusy, problem) = (true, nil)
        // Asked.
        let result = await parts.passwords.check(typed)
        // Done.
        isBusy = false
        // Closed meanwhile.
        guard !hasEnded else { return typed.wipe() }
        // Each answer.
        switch result {
        // Right.
        case .right:
            // Kept until it's stored.
            password = typed
            // But not forever.
            alarm.arm(at: .now + patience.password) { [weak self] in self?.giveUp() }
            // Next.
            step = .permissions
            // Nothing to allow any more, and no first setup that has to explain it.
            if purpose == .password { permissionsGranted() }
        // Wrong.
        case .wrong:
            // Gone.
            typed.wipe()
            // Counted.
            tries += 1
            // Said.
            problem = tries >= Self.mostTries ? .tooManyTries : .wrongPassword
        // Nobody knows.
        case .unavailable:
            // Gone.
            typed.wipe()
            // Said.
            problem = .cannotCheck
        }
    }

    /// Goes on after the permissions.
    func permissionsGranted() {
        // Both.
        guard step == .permissions, isAllowed else { return }
        // Next.
        startScan()
    }

    /// Turns the camera on and guides the user through the poses.
    func startScan() {
        // One at a time.
        guard scan == nil, !hasEnded else { return }
        // From nothing.
        (enrollment, problem, step) = (FaceEnrollment(), nil, .scan)
        // Until every pose is done.
        scan = Task { [weak self, parts, camera] in
            // On.
            let samples = await parts.camera.start(.setup(camera), ratesQuality: true)
            // Closed meanwhile.
            guard !Task.isCancelled else { return parts.camera.stop() }
            // No camera.
            guard let samples else {
                // Said.
                self?.problem = .noCamera
                // It can be tried again.
                self?.scan = nil
                // Done.
                return
            }
            // What it sees.
            self?.preview = parts.camera.previewLayer
            // Which one it is, so the user notices if it's another one than they think.
            self?.cameraName = parts.camera.choices().first { $0.id == parts.camera.current }?.name
            // Frame by frame.
            for await sample in samples {
                // Closed meanwhile.
                guard !Task.isCancelled, let self else { break }
                // Light, if it's dark.
                if sample.brightness < FaceUnlockFeature.dark { feature?.light(on: .desktop) }
                // Looked at.
                enrollment.take(sample)
                // Every pose is done.
                if enrollment.pose == nil { break }
            }
            // Which one it was. The lock screen won't trust another one that's plugged in.
            let camera = parts.camera.current
            // Off.
            parts.camera.stop()
            // Closed meanwhile.
            guard !Task.isCancelled else { return }
            // What came out.
            self?.scanEnded(camera)
        }
    }

    /// The scan is over.
    /// - Parameter camera: The camera it was made with.
    private func scanEnded(_ camera: FaceCameraID?) {
        // No picture any more.
        (scan, preview) = (nil, nil)
        // Nor light.
        feature?.endLight()
        // A whole face, or once more.
        guard let camera, let template = enrollment.template(at: Date(), camera: camera) else {
            // The camera was gone before the end.
            problem = .noCamera
            // Once more.
            return
        }
        // Kept until it's stored.
        self.template = template
        // The owner confirmed before a new scan; a first setup does it now.
        if purpose == .face { Task { await store() } } else { step = .confirm }
    }

    /// Asks for Touch ID, then stores everything or, for a new face, starts the scan.
    func confirm() async {
        // One at a time.
        guard step == .confirm, !isBusy, let feature else { return }
        // Asking.
        (isBusy, problem) = (true, nil)
        // The system's dialog.
        let isConfirmed = await parts.owner.confirm(
            reason: String(localized: "set up Face Unlock on this Mac", bundle: .texts))
        // The old password is needed for the new face. If macOS has to ask about it, then now.
        let isReadable = if isConfirmed, purpose == .face { await feature.takeOver() } else { true }
        // Done.
        isBusy = false
        // Closed or given up meanwhile.
        guard !hasEnded, step == .confirm else { return }
        // Not the owner, or not now.
        guard isConfirmed, isReadable, !feature.context.screenLock.isLocked else {
            // Said.
            problem = .notConfirmed
            // Again.
            return
        }
        // Everything is there.
        guard purpose == .face else { return await store() }
        // The old password is read for the new face, which only happens inside the window.
        feature.openWindow()
        // Whoever just confirmed may scan a new face, and soon.
        alarm.arm(at: .now + patience.face) { [weak self] in self?.giveUp() }
        // On.
        startScan()
    }

    /// The user took too long: the camera goes off, the password is wiped, and it starts over from where the
    /// user has to prove something.
    private func giveUp() {
        // It isn't over yet.
        guard !hasEnded, step != .done, step != .failed else { return }
        // No more frames.
        scan?.cancel()
        // Forgotten.
        (scan, preview) = (nil, nil)
        // Off.
        parts.camera.stop()
        // Dark again.
        feature?.endLight()
        // Wiped.
        forget()
        // Back.
        step = purpose == .face ? .confirm : .password
        // Said.
        problem = .tookTooLong
    }

    /// Stores what there is and opens the re-authorization window.
    private func store() async {
        // Still there, and not given up. Without a face that was just scanned nothing is stored.
        guard let feature, !hasEnded, let template else { return }
        // In time.
        alarm.cancel()
        // Storing.
        isBusy = true
        // Both, or the new face.
        let isStored = await feature.store(password: password, template: template)
        // Done.
        isBusy = false
        // Not needed any more.
        forget()
        // It didn't work.
        guard isStored else {
            // Said.
            step = .failed
            // The password is gone, so there's nothing to try again with.
            return
        }
        // Touch ID was a moment ago.
        feature.openWindow()
        // Finished.
        step = .done
    }

    /// Wipes the password and the face from memory.
    private func forget() {
        // Zeros.
        password?.wipe()
        // Gone.
        (password, template) = (nil, nil)
        // The prints of the poses too.
        enrollment = FaceEnrollment()
    }

    /// The window is closed: the camera goes off and nothing stays in memory.
    func end() {
        // For good.
        hasEnded = true
        // Nothing to wait for.
        alarm.cancel()
        // No more frames.
        scan?.cancel()
        // Forgotten.
        (scan, preview) = (nil, nil)
        // Off.
        parts.camera.stop()
        // Dark again.
        feature?.endLight()
        // Wiped.
        forget()
    }
}
