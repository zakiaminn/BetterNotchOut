// Foundation provides Data.
import Foundation

/// Which secret in the login keychain is meant.
public struct SecretName: Hashable, Sendable {
    /// The service it's filed under, which every copy of the app has for itself.
    public let service: String
    /// Its name.
    public let account: String
    /// What Keychain Access shows; nil for the service.
    public let label: String?

    /// Names a secret.
    /// - Parameters:
    ///   - service: The service it's filed under.
    ///   - account: Its name.
    ///   - label: What Keychain Access shows; nil for the service.
    public init(service: String, account: String, label: String? = nil) {
        // Kept.
        (self.service, self.account, self.label) = (service, account, label)
    }
}

/// What the keeper says when it's asked for a secret.
public enum KeeperAnswer: Equatable, Sendable {
    /// Here it is.
    case secret(Data)
    /// There's none.
    case nothing
    /// There's one, but it isn't the keeper's: a version from before the keeper stored it.
    case foreign
    /// There's one, and nobody gets it: a newer version of the app has used it, or another program wrote into it.
    case refused
    /// The keychain is locked.
    case locked
    /// macOS had some other problem. Perhaps it works the next time.
    case failed
    /// There's no keeper, or it doesn't answer.
    case unavailable
}

/// What the keeper says when it's given a secret.
public enum KeeperReceipt: Equatable, Sendable {
    /// It's stored.
    case stored
    /// The keychain is locked. Nothing was changed.
    case locked
    /// It isn't stored.
    case failed
}

/// Keeps secrets for the app in a way that lasts from one version to the next (docs/adr/0014). It never makes macOS
/// ask the user anything.
public protocol SecretKeeping: Sendable {
    /// Reads a secret.
    /// - Parameter name: Which one.
    func read(_ name: SecretName) -> KeeperAnswer
    /// Stores a secret in place of the one that's there.
    /// - Parameters:
    ///   - secret: The secret.
    ///   - name: Which one.
    func write(_ secret: Data, as name: SecretName) -> KeeperReceipt
}
