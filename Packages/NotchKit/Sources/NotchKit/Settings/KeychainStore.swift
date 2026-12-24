// Foundation provides Data.
import Foundation
// Security provides the Keychain.
import Security

/// Where features keep secrets: tokens, API keys, passwords. Secrets go in the Keychain, never in
/// UserDefaults. One generic-password item per account name, under the app's service.
public protocol SecretStore: Sendable {
    /// The secret saved under a name, if any.
    /// - Parameter account: The name, such as "nowPlaying.youTubeMusic".
    func secret(for account: String) -> String?
    /// Saves a secret under a name, or removes it with nil.
    /// - Parameters:
    ///   - secret: The secret, or nil to remove it.
    ///   - account: The name.
    func setSecret(_ secret: String?, for account: String)
}

/// The login Keychain, as a `SecretStore`.
public struct KeychainStore: SecretStore {
    /// The service every item is filed under.
    public let service: String

    /// Creates a store for a service.
    /// - Parameter service: The service name; this copy's own by default.
    public init(service: String = AppIdentity.current.keychainService) {
        // Keep it.
        self.service = service
    }

    /// The query that finds one item.
    /// - Parameter account: The item's name.
    private func query(for account: String) -> [String: Any] {
        // A generic password under our service and this name.
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Reads a secret.
    /// - Parameter account: Its name.
    public func secret(for account: String) -> String? {
        // The item's query, asking for its data.
        var query = query(for: account)
        // The data.
        query[kSecReturnData as String] = true
        // One item.
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // The result.
        var result: CFTypeRef?
        // Look it up.
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            // None.
            return nil
        }
        // As text.
        return String(data: data, encoding: .utf8)
    }

    /// Saves or removes a secret.
    /// - Parameters:
    ///   - secret: The secret, or nil to remove it.
    ///   - account: Its name.
    public func setSecret(_ secret: String?, for account: String) {
        // The item's query.
        let query = query(for: account)
        // Remove whatever is there first.
        SecItemDelete(query as CFDictionary)
        // Nothing to save.
        guard let secret else { return }
        // The new item.
        var item = query
        // Its data.
        item[kSecValueData as String] = Data(secret.utf8)
        // Readable only while the Mac is unlocked, and never synced to other devices.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        // Save it.
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// A `SecretStore` in memory, for tests and previews.
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    /// The secrets, guarded by the lock.
    private var secrets: [String: String] = [:]
    /// Guards `secrets`.
    private let lock = NSLock()

    /// Creates an empty store.
    public init() {}

    /// Reads a secret.
    /// - Parameter account: Its name.
    public func secret(for account: String) -> String? {
        // Under the lock.
        lock.withLock { secrets[account] }
    }

    /// Saves or removes a secret.
    /// - Parameters:
    ///   - secret: The secret, or nil to remove it.
    ///   - account: Its name.
    public func setSecret(_ secret: String?, for account: String) {
        // Under the lock.
        lock.withLock { secrets[account] = secret }
    }

    /// Forgets every secret.
    func clear() {
        // Under the lock.
        lock.withLock { secrets = [:] }
    }

    /// Whether nothing is stored.
    public var isEmpty: Bool {
        // Under the lock.
        lock.withLock { secrets.isEmpty }
    }
}
