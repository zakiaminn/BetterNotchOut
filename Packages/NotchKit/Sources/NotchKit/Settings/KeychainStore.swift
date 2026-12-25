// Foundation provides Data.
import Foundation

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

/// Knows which secrets were saved or removed while macOS was asking the user about an old one.
///
/// That question can stay open for minutes. If the user types a new key meanwhile, the old one must not come back when
/// they answer.
final class SecretChanges: @unchecked Sendable {
    /// For the whole app, however many stores there are.
    static let shared = SecretChanges()
    /// Held while macOS may ask, so it asks about one secret after the other and never twice about the same.
    let asking = NSLock()
    /// Guards the counts, and what's done with a secret.
    private let turn = NSLock()
    /// How often each secret was saved or removed.
    private var counts: [SecretName: Int] = [:]

    /// How often a secret was saved or removed.
    /// - Parameter name: Which one.
    func count(of name: SecretName) -> Int {
        // Under the lock.
        turn.withLock { counts[name, default: 0] }
    }

    /// Saves or removes a secret because the user wants that.
    /// - Parameters:
    ///   - name: Which one.
    ///   - body: Does it.
    func change(_ name: SecretName, _ body: () -> Void) {
        // One at a time.
        turn.withLock {
            // Counted.
            counts[name, default: 0] += 1
            // Done.
            body()
        }
    }

    /// Moves an old secret, unless the user has saved or removed it meanwhile.
    /// - Parameters:
    ///   - name: Which one.
    ///   - count: How often it had been changed before.
    ///   - body: Moves it.
    /// - Returns: Whether it was moved.
    func move(_ name: SecretName, ifStill count: Int, _ body: () -> Void) -> Bool {
        // One at a time.
        turn.withLock {
            // The user was faster.
            guard counts[name, default: 0] == count else { return false }
            // Moved.
            body()
            // Good.
            return true
        }
    }
}

/// The login Keychain, as a `SecretStore`.
///
/// The released app reads and writes through the keeper, so an update doesn't make macOS ask for the keychain's
/// password (docs/adr/0014). What a version from before the keeper stored is read once more by the app itself, which
/// macOS asks about one last time, and handed to the keeper.
public struct KeychainStore: SecretStore {
    /// The service every item is filed under.
    public let service: String
    /// The keeper; nil in builds from source.
    private let keeper: (any SecretKeeping)?
    /// The keychain itself.
    private let keychain: any KeychainAccess
    /// What the user has changed meanwhile.
    private let changes: SecretChanges

    /// Creates a store for a service.
    /// - Parameter service: The service name; this copy's own by default.
    public init(service: String = AppIdentity.current.keychainService) {
        // With this copy's keeper, if it has one.
        self.init(service: service, keeper: KeeperClient.current, keychain: DirectKeychain())
    }

    /// Creates a store with everything handed in.
    /// - Parameters:
    ///   - service: The service name.
    ///   - keeper: The keeper; nil to do without.
    ///   - keychain: The keychain itself.
    ///   - changes: What the user has changed meanwhile.
    init(
        service: String, keeper: (any SecretKeeping)?, keychain: any KeychainAccess, changes: SecretChanges = .shared
    ) {
        // Kept.
        (self.service, self.keeper, self.keychain, self.changes) = (service, keeper, keychain, changes)
    }

    /// Reads a secret.
    /// - Parameter account: Its name.
    public func secret(for account: String) -> String? {
        // As text.
        data(for: SecretName(service: service, account: account)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Reads a secret as it's stored.
    /// - Parameter name: Which one.
    private func data(for name: SecretName) -> Data? {
        // Without a keeper it's between us and macOS.
        guard let keeper else { return keychain.read(name) }
        // Asked.
        var answer = keeper.read(name)
        // The user can unlock the keychain; the keeper never asks them.
        if answer == .locked, keychain.unlock() { answer = keeper.read(name) }
        // What it said.
        switch answer {
        // There it is.
        case .secret(let secret): return secret
        // Not for this version, the user didn't want to unlock the keychain, or it may work the next time.
        case .refused, .locked, .failed: return nil
        // Better with a question from macOS than not at all.
        case .unavailable: return keychain.read(name)
        // From a version before the keeper. macOS asks about one after the other.
        case .foreign:
            // The next one waits until the user has answered.
            return changes.asking.withLock {
                // The question before this one may have been about the same secret.
                if case .secret(let secret) = keeper.read(name) { return secret }
                // Now this one.
                return takeOver(name, from: keeper)
            }
        // Never saved, or in a second keychain. It doesn't wait for a question about another secret: features look for
        // their key on the main thread too, and most people have only some of the keys.
        case .nothing: return takeOver(name, from: keeper)
        }
    }

    /// Reads a secret without the keeper and hands it over. macOS asks the user, if there's something.
    /// - Parameters:
    ///   - name: Which one.
    ///   - keeper: Who gets it.
    private func takeOver(_ name: SecretName, from keeper: any SecretKeeping) -> Data? {
        // To notice if the user types a new one while macOS asks about the old one.
        let before = changes.count(of: name)
        // macOS asks.
        guard let old = keychain.read(name) else { return nil }
        // It's the keeper's from now on.
        guard changes.move(name, ifStill: before, { store(old, as: name) }) else {
            // The user has saved or removed it meanwhile, and that counts.
            if case .secret(let new) = keeper.read(name) { return new }
            // Removed.
            return nil
        }
        // There it is.
        return old
    }

    /// Saves or removes a secret.
    /// - Parameters:
    ///   - secret: The secret, or nil to remove it.
    ///   - account: Its name.
    public func setSecret(_ secret: String?, for account: String) {
        // Which one.
        let name = SecretName(service: service, account: account)
        // Nothing may bring back what was there.
        changes.change(name) {
            // Nothing to save. Everybody may remove things.
            guard let secret else { return keychain.remove(name) }
            // Save it.
            store(Data(secret.utf8), as: name)
        }
    }

    /// Stores a secret with the keeper, or without it if that doesn't work.
    /// - Parameters:
    ///   - secret: The secret.
    ///   - name: Which one.
    private func store(_ secret: Data, as name: SecretName) {
        // Handed over.
        var receipt = keeper?.write(secret, as: name) ?? .failed
        // The user can unlock the keychain.
        if receipt == .locked, keychain.unlock() { receipt = keeper?.write(secret, as: name) ?? .failed }
        // Then it isn't lost, and macOS asks after the next update.
        if receipt == .failed { keychain.replace(secret, as: name) }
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
