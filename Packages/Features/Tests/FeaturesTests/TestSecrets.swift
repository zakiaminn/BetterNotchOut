// NotchKit provides the in-memory secret store.
import NotchKit

extension MemorySecretStore {
    /// A store that starts with some secrets, for tests.
    /// - Parameter values: Secrets by account name.
    convenience init(_ values: [String: String]) {
        // Empty first.
        self.init()
        // Then each secret.
        for (account, secret) in values {
            // Saved.
            setSecret(secret, for: account)
        }
    }
}
