// Foundation provides basic types.
import Foundation
// Security provides the Keychain.
import Security

/// Deletes every secret the app has stored, whatever it's called.
public protocol SecretSweeping: Sendable {
    /// Deletes everything filed under some services.
    /// - Parameter services: The app's own services.
    /// - Returns: Whether nothing is left.
    func removeAll(services: [String]) -> Bool
}

/// The login keychain, as a `SecretSweeping`.
public struct KeychainSweeper: SecretSweeping {
    /// More entries than the app could ever have; the loop below ends even if deleting fails quietly.
    static let mostEntries = 500

    /// Creates one.
    public init() {}

    /// Deletes everything filed under some services.
    /// - Parameter services: The app's own services.
    public func removeAll(services: [String]) -> Bool {
        // Every one of them has to end empty.
        services.map(removeAll(service:)).allSatisfy { $0 }
    }

    /// Deletes everything filed under one service.
    /// - Parameter service: The service.
    private func removeAll(service: String) -> Bool {
        // Without a name this would match other programs' entries.
        guard !service.isEmpty else { return false }
        // Every password of ours under that name.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
        ]
        // The login keychain deletes one entry at a time.
        for _ in 0..<Self.mostEntries {
            // The next one.
            switch SecItemDelete(query as CFDictionary) {
            // Gone; perhaps there's another.
            case errSecSuccess: continue
            // Nothing left.
            case errSecItemNotFound: return true
            // The user said no, or the keychain is locked.
            default: return false
            }
        }
        // Something doesn't add up.
        return false
    }
}

extension MemorySecretStore: SecretSweeping {
    /// Forgets everything; in memory there's only one service.
    /// - Parameter services: Not needed here.
    public func removeAll(services: [String]) -> Bool {
        // Empty.
        clear()
        // It always works.
        return true
    }
}
