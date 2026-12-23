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
        /// A new password.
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
    }

    /// How many wrong passwords end the setup. macOS may lock an account after too many.
    static let mostTries = 3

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

    /// The feature.
    @ObservationIgnored private weak var feature: FaceUnlockFeature?
    /// Everything that touches the system.
    @ObservationIgnored private let parts: FaceUnlockParts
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

    /// Starts the setup.
    /// - Parameters:
    ///   - purpose: What it's for.
    ///   - feature: The feature.
    init(purpose: Purpose, feature: FaceUnlockFeature) {
        // Kept.
        self.purpose = purpose
        // Kept.
        self.feature = feature
        // Its parts.
        parts = feature.parts
        // The warning comes first, unless there was one before.
        step =
            switch purpose {
            // From the beginning.
            case .everything: .welcome
            // Straight to Touch ID: whoever changes the face has to be the owner.
            case .face: .confirm
            // Only this.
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
            // Next.
            step = purpose == .password ? .confirm : .permissions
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
        // Which camera.
        let camera = feature?.context.settings[FaceUnlockSettings.camera] ?? ""
        // Until every pose is done.
        scan = Task { [weak self, parts] in
            // On.
            let samples = await parts.camera.start(id: camera, ratesQuality: true)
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
            // Frame by frame.
            for await sample in samples {
                // Closed meanwhile.
                guard !Task.isCancelled, let self else { break }
                // Looked at.
                enrollment.take(sample)
                // Every pose is done.
                if enrollment.pose == nil { break }
            }
            // Off.
            parts.camera.stop()
            // Closed meanwhile.
            guard !Task.isCancelled else { return }
            // What came out.
            self?.scanEnded()
        }
    }

    /// The scan is over.
    private func scanEnded() {
        // No picture any more.
        (scan, preview) = (nil, nil)
        // A whole face, or once more.
        guard let template = enrollment.template(at: Date()) else {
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
            reason: String(localized: "set up Face Unlock on this Mac", bundle: .module))
        // Done.
        isBusy = false
        // Closed meanwhile.
        guard !hasEnded else { return }
        // Not the owner, or not now.
        guard isConfirmed, !feature.context.screenLock.isLocked else {
            // Said.
            problem = .notConfirmed
            // Again.
            return
        }
        // Whoever just confirmed may scan a new face.
        if purpose == .face { startScan() } else { await store() }
    }

    /// Stores what there is and opens the re-authorization window.
    private func store() async {
        // Still there.
        guard let feature, !hasEnded else { return }
        // Storing.
        isBusy = true
        // Both, or what changed.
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
        // No more frames.
        scan?.cancel()
        // Forgotten.
        (scan, preview) = (nil, nil)
        // Off.
        parts.camera.stop()
        // Wiped.
        forget()
    }
}
