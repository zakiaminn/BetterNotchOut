// Foundation provides Data.
import Foundation
// os provides OSAllocatedUnfairLock.
import os
// Security provides the Keychain API.
import Security

/// Where API keys, tokens and passwords live (PRD §11: Keychain only, never in UserDefaults, logs
/// or exports).
///
/// Features take a `SecretStoring` so tests can use `InMemorySecretStore` and never touch the
/// real Keychain.
public protocol SecretStoring: Sendable {
    /// The secret saved under an account name, or nil when there is none.
    /// - Parameter account: A stable name such as "calendar.caldav.<id>".
    func secret(for account: String) -> String?

    /// Saves a secret, replacing any older one; nil or an empty string deletes it.
    /// - Parameters:
    ///   - secret: The secret, or nil to delete.
    ///   - account: The account name.
    func setSecret(_ secret: String?, for account: String)
}

/// The login Keychain, as generic passwords under the app's own service name.
public struct KeychainSecretStore: SecretStoring {
    /// The Keychain service every item is filed under.
    public let service: String

    /// Creates a store.
    /// - Parameter service: The Keychain service name.
    public init(service: String = "io.github.zakiaminn.betternotchout") {
        // Remember the service.
        self.service = service
    }

    /// The query that finds one item.
    /// - Parameter account: The account name.
    private func baseQuery(_ account: String) -> [String: Any] {
        // A generic password filed under our service and the account.
        [
            // Generic passwords suit API keys and tokens.
            kSecClass as String: kSecClassGenericPassword,
            // Our service.
            kSecAttrService as String: service,
            // The account.
            kSecAttrAccount as String: account,
        ]
    }

    /// Reads a secret from the Keychain.
    /// - Parameter account: The account name.
    public func secret(for account: String) -> String? {
        // Ask for the item's data.
        var query = baseQuery(account)
        // Return the password bytes.
        query[kSecReturnData as String] = true
        // Only one item.
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // Receives the data.
        var result: AnyObject?
        // Look it up.
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        // Missing items and errors read as "no secret".
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        // Secrets are stored as UTF-8.
        return String(data: data, encoding: .utf8)
    }

    /// Writes or deletes a secret in the Keychain.
    /// - Parameters:
    ///   - secret: The secret, or nil to delete.
    ///   - account: The account name.
    public func setSecret(_ secret: String?, for account: String) {
        // The item's query.
        let query = baseQuery(account)
        // Remove the old item first; a missing item is fine.
        SecItemDelete(query as CFDictionary)
        // Nothing more to do when deleting.
        guard let secret, !secret.isEmpty else { return }
        // The new item: the query plus the data.
        var item = query
        // The secret's bytes.
        item[kSecValueData as String] = Data(secret.utf8)
        // Readable only while the Mac is unlocked, and never synced to other devices.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        // Add it.
        let status = SecItemAdd(item as CFDictionary, nil)
        // Log failures without the secret.
        if status != errSecSuccess {
            // The status code is enough to diagnose.
            Log.app.error("keychain write failed: \(status, privacy: .public)")
        }
    }
}

/// Secrets kept in memory, for tests and previews.
public final class InMemorySecretStore: SecretStoring {
    /// The secrets by account, behind a lock because the store is used from any thread.
    private let values: OSAllocatedUnfairLock<[String: String]>

    /// Creates a store.
    /// - Parameter values: Secrets to start with.
    public init(_ values: [String: String] = [:]) {
        // Start with the given secrets.
        self.values = OSAllocatedUnfairLock(initialState: values)
    }

    /// Reads a secret.
    /// - Parameter account: The account name.
    public func secret(for account: String) -> String? {
        // One reader or writer at a time.
        values.withLock { $0[account] }
    }

    /// Writes or deletes a secret.
    /// - Parameters:
    ///   - secret: The secret, or nil to delete.
    ///   - account: The account name.
    public func setSecret(_ secret: String?, for account: String) {
        // One reader or writer at a time.
        values.withLock {
            // Empty means delete, like the Keychain store.
            $0[account] = (secret?.isEmpty ?? true) ? nil : secret
        }
    }
}
