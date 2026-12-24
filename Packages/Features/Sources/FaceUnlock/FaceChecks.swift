// Foundation provides the user's name.
import Foundation
// LocalAuthentication provides Touch ID.
import LocalAuthentication
// OpenDirectory knows whether a password is right.
import OpenDirectory

/// What the system says about a password.
enum PasswordCheck: Equatable, Sendable {
    /// It's the user's.
    case right
    /// It isn't.
    case wrong
    /// The system couldn't say.
    case unavailable
}

/// Asks the system whether a password is the user's.
protocol PasswordChecking: Sendable {
    /// Checks a password.
    /// - Parameter password: The password.
    func check(_ password: SecretBytes) async -> PasswordCheck
}

/// Asks OpenDirectory, which is what the lock screen does as well.
struct DirectoryPasswordCheck: PasswordChecking {
    /// Checks a password for the user who's logged in.
    func check(_ password: SecretBytes) async -> PasswordCheck {
        // It blocks, so not here.
        await Task.detached(priority: .userInitiated) {
            // This Mac's users, and a company's.
            guard let node = try? ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication)),
                // The one who's logged in.
                let record = try? node.record(
                    withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
            else { return .unavailable }
            // OpenDirectory only takes a string. It's gone after this, but it can't be wiped.
            let text = password.withBytes { String(decoding: $0, as: UTF8.self) }
            // Asked.
            do {
                // Throws when it's wrong.
                try record.verifyPassword(text)
                // Right.
                return .right
            } catch let error as NSError {
                // Wrong, or something else went wrong.
                return error.code == Int(kODErrorCredentialsInvalid.rawValue) ? .wrong : .unavailable
            }
        }.value
    }
}

/// Asks the person in front of the Mac to prove who they are.
protocol OwnerConfirming: Sendable {
    /// Asks with Touch ID, or with the Mac's password where there's none.
    /// - Parameter reason: What it's for, as part of the system's sentence.
    /// - Returns: Whether they did.
    func confirm(reason: String) async -> Bool
}

/// The system's own dialog. The app never sees a finger or a password.
struct TouchIDConfirmation: OwnerConfirming {
    /// Asks.
    func confirm(reason: String) async -> Bool {
        // A new one each time, so an earlier answer doesn't count.
        let context = LAContext()
        // Fingers only, where there's a sensor that can be used.
        let policy: LAPolicy =
            context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
            ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        // Asked. Anything but a yes is a no.
        return (try? await context.evaluatePolicy(policy, localizedReason: reason)) ?? false
    }
}

/// How long Face Unlock may be used after the user confirmed with Touch ID.
///
/// It's only in memory and counts on a clock that can't be set, so quitting the app, restarting the Mac
/// or changing the date never makes it longer.
struct AuthorizationWindow: Equatable {
    /// The choices, in days.
    static let choices = [1, 3, 7, 14]

    /// When it closes; nil when it was never opened.
    private(set) var end: ContinuousClock.Instant?
    /// When the user confirmed.
    private var opened: ContinuousClock.Instant?

    /// Opens it.
    /// - Parameters:
    ///   - days: How long, in days. Never longer than the longest choice.
    ///   - now: The time.
    mutating func open(days: Int, at now: ContinuousClock.Instant) {
        // Between one day and the longest choice, whatever the settings say.
        let days = min(max(days, 1), Self.choices.max() ?? 1)
        // From now.
        (opened, end) = (now, now + .seconds(days * 86_400))
    }

    /// Keeps to a shorter choice at once. A longer one only counts after the next Touch ID.
    /// - Parameter days: The choice now, in days.
    mutating func limit(to days: Int) {
        // Open.
        guard let opened, let end else { return }
        // Whichever is earlier.
        self.end = min(end, opened + .seconds(max(days, 1) * 86_400))
    }

    /// Closes it.
    mutating func close() {
        // Never open.
        (opened, end) = (nil, nil)
    }

    /// Whether it's open.
    /// - Parameter now: The time.
    func isOpen(at now: ContinuousClock.Instant) -> Bool {
        // Not past the end.
        end.map { now < $0 } ?? false
    }
}
