// CryptoKit hashes tokens for comparing.
import CryptoKit
// Foundation provides text and dates.
import Foundation
// NotchKit provides the Keychain and settings.
import NotchKit
// Security provides random bytes.
import Security

/// The secret every request has to carry.
enum LocalAPIToken {
    /// Its name in the Keychain.
    static let account = "localAPI.token"
    /// How many random bytes it has: 256 bits.
    static let size = 32

    /// A new one: 64 hexadecimal digits, easy to paste anywhere.
    /// - Returns: The token, or nil when macOS has no random numbers to give.
    static func make() -> String? {
        // Room for them.
        var bytes = [UInt8](repeating: 0, count: size)
        // From the system's secure source, or not at all.
        guard SecRandomCopyBytes(kSecRandomDefault, size, &bytes) == errSecSuccess else { return nil }
        // Two digits each.
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Whether a request's token is the right one, in the same time for every wrong one: hashes have
    /// one length and say nothing about how much of the token was right, and every byte is compared.
    /// - Parameters:
    ///   - given: What the request has.
    ///   - token: The right one.
    static func matches(_ given: String, _ token: String) -> Bool {
        // An empty token never opens anything.
        guard !token.isEmpty else { return false }
        // The same length, whatever was sent.
        let (one, other) = (SHA256.hash(data: Data(given.utf8)), SHA256.hash(data: Data(token.utf8)))
        // All of them, without stopping at the first difference.
        return zip(one, other).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Makes a new token and puts it in the Keychain in place of the old one, which stops working.
    /// Only the settings page does this.
    /// - Parameters:
    ///   - secrets: The Keychain.
    ///   - settings: Remembers that there is one, and since when; never the token.
    /// - Returns: Whether the Keychain took it.
    @MainActor @discardableResult static func renew(in secrets: any SecretStore, settings: SettingsStore) -> Bool {
        // A new one.
        guard let token = make() else { return false }
        // Kept.
        secrets.setSecret(token, for: account)
        // The Keychain can refuse.
        let isKept = secrets.secret(for: account) == token
        // The feature starts again with it, or stops.
        settings[LocalAPISettings.tokenDate] = isKept ? Date().timeIntervalSince1970 : 0
        // Whether there is one.
        return isKept
    }
}
