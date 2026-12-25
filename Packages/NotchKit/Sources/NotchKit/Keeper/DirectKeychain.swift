// Darwin provides the user's home folder as the system knows it.
import Darwin
// Foundation provides Data.
import Foundation
// KeeperInterface knows how the keeper packs a secret.
import KeeperInterface
// Security provides the Keychain.
import Security

/// The old calls that name one keychain file. Apple would rather have apps use the newer kind of keychain,
/// but that one needs a developer certificate. The calls are behind a protocol, so that only this one place
/// has to know that they're old.
public protocol KeychainFileCalls: Sendable {
    /// Opens a keychain file.
    /// - Parameter path: Where it is.
    /// - Returns: Nil when there's none.
    func open(_ path: String) -> SecKeychain?
    /// Lets macOS ask the user about keychains, or not. That counts for the whole app: if another feature
    /// reads something in the same few milliseconds that macOS would ask about, it gets nothing and has to
    /// try again.
    /// - Parameter isAllowed: Which of the two.
    /// - Returns: How it was before.
    func letAsk(_ isAllowed: Bool) -> Bool
    /// Unlocks a keychain. macOS asks the user for its password.
    /// - Parameter path: Where it is.
    /// - Returns: Whether it's unlocked now.
    func unlock(_ path: String) -> Bool
    /// Deletes an item, whoever stored it. The newer call for that only deletes what the same program stored, and
    /// the keeper is another program.
    /// - Parameter item: The item, as a search found it.
    /// - Returns: What macOS says.
    func delete(_ item: CFTypeRef) -> OSStatus
}

/// The calls themselves.
private struct OldKeychainCalls: KeychainFileCalls {
    /// Opens a keychain file.
    @available(macOS, deprecated: 10.10)
    func open(_ path: String) -> SecKeychain? {
        // The result.
        var keychain: SecKeychain?
        // Opening always works, even without a file.
        guard SecKeychainOpen(path, &keychain) == errSecSuccess else { return nil }
        // So ask it something.
        var status = SecKeychainStatus()
        // There.
        return SecKeychainGetStatus(keychain, &status) == errSecSuccess ? keychain : nil
    }

    /// Changes whether macOS may ask.
    @available(macOS, deprecated: 10.10)
    func letAsk(_ isAllowed: Bool) -> Bool {
        // How it is.
        var before: DarwinBoolean = true
        // Read.
        SecKeychainGetUserInteractionAllowed(&before)
        // Changed.
        SecKeychainSetUserInteractionAllowed(isAllowed)
        // For later.
        return before.boolValue
    }

    /// Unlocks a keychain.
    @available(macOS, deprecated: 10.10)
    func unlock(_ path: String) -> Bool {
        // Without a password from us, so macOS asks.
        open(path).map { SecKeychainUnlock($0, 0, nil, false) == errSecSuccess } ?? false
    }

    /// Deletes an item.
    @available(macOS, deprecated: 10.10)
    func delete(_ item: CFTypeRef) -> OSStatus {
        // Only what lies in a file.
        guard CFGetTypeID(item) == SecKeychainItemGetTypeID() else { return errSecNoSuchClass }
        // Gone.
        return SecKeychainItemDelete(unsafeDowncast(item, to: SecKeychainItem.self))
    }
}

/// The login keychain's file, and what can only be done with the old calls.
public enum LoginKeychain {
    /// What can only be done with the file itself.
    public static let calls: any KeychainFileCalls = OldKeychainCalls()

    /// Where it is. The home folder comes from the user database and not from the environment, which whoever
    /// starts the app can choose.
    public static var path: String {
        // The user's entry.
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) }
        // Without one there's no such file, and nothing works.
        return (home ?? "/var/empty") + "/Library/Keychains/login.keychain-db"
    }

    /// The part of a query that says where to look.
    /// - Parameter path: The keychain's file; nil for those that macOS uses by itself.
    /// - Returns: Nil when that file isn't there. Without this macOS would look into the user's own keychains.
    static func search(in path: String?) -> [String: Any]? {
        // Wherever macOS looks.
        guard let path else { return [:] }
        // Only there.
        return calls.open(path).map { [kSecMatchSearchList as String: [$0]] }
    }

    /// Unpacks what the app has read without the keeper. The keeper puts a secret in a parcel, and the app sees one
    /// if the keeper didn't answer, or if it's another one than the one that stored it. macOS has asked the user then.
    /// - Parameter data: What lay in the keychain.
    /// - Returns: The secret, the same data if it was never packed, or nil for a parcel of a kind that only later
    ///   versions know.
    public static func unpacked(_ data: Data) -> Data? {
        // As bytes.
        let bytes = Array(data)
        // The secret inside.
        if let parcel = Parcel(bytes) { return Data(parcel.secret) }
        // Taken for a key, a strange parcel would be sent to a server and stored in place of the real one.
        return Parcel.begins(bytes) ? nil : data
    }

    /// Deletes the first item that's found, whoever stored it.
    /// - Parameter query: What finds it. It has to name a service, or it would find other programs' items.
    /// - Returns: What macOS says; `errSecItemNotFound` when nothing is left.
    public static func deleteFirst(_ query: [String: Any]) -> OSStatus {
        // Whose it is.
        guard let service = query[kSecAttrService as String] as? String, !service.isEmpty else { return errSecParam }
        // What was found.
        var result: CFTypeRef?
        // The item itself, not its contents. So macOS has nothing to ask.
        let wish: [String: Any] = [kSecReturnRef as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        // Looked up.
        let status = SecItemCopyMatching(query.merging(wish) { $1 } as CFDictionary, &result)
        // Nothing there.
        guard status == errSecSuccess, let result else { return status }
        // Gone.
        return calls.delete(result)
    }
}

/// The keychain without the keeper in between. macOS ties what's stored this way to the exact build that stored it,
/// and asks the user for the keychain's password when another one reads it.
protocol KeychainAccess: Sendable {
    /// Reads a secret. macOS may ask the user.
    /// - Parameter name: Which one.
    func read(_ name: SecretName) -> Data?
    /// Stores a secret in place of the one that's there.
    /// - Parameters:
    ///   - secret: The secret.
    ///   - name: Which one.
    func replace(_ secret: Data, as name: SecretName)
    /// Removes a secret, whoever stored it.
    /// - Parameter name: Which one.
    func remove(_ name: SecretName)
    /// Unlocks the login keychain. macOS asks the user for its password.
    /// - Returns: Whether it's unlocked now.
    func unlock() -> Bool
}

/// The keychain itself.
struct DirectKeychain: KeychainAccess {
    /// The keychain's file; nil for those that macOS uses by itself. Only `Scripts/test-keeper.sh` names one.
    var path: String?

    /// What names one item.
    /// - Parameter name: Which one.
    private func item(for name: SecretName) -> [String: Any] {
        // A generic password under our service and this name.
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: name.service,
            kSecAttrAccount as String: name.account,
        ]
    }

    /// The query that finds one item.
    /// - Parameter name: Which one.
    private func query(for name: SecretName) -> [String: Any]? {
        // What names it, and where to look.
        LoginKeychain.search(in: path)?.merging(item(for: name)) { $1 }
    }

    /// Reads a secret.
    func read(_ name: SecretName) -> Data? {
        // The item's query, asking for its data.
        guard var query = query(for: name) else { return nil }
        // The data.
        query[kSecReturnData as String] = true
        // One item.
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // The result.
        var result: CFTypeRef?
        // Look it up.
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        // There it is, without what the keeper may have put around it.
        return (result as? Data).flatMap(LoginKeychain.unpacked)
    }

    /// Stores a secret.
    func replace(_ secret: Data, as name: SecretName) {
        // Remove whatever is there first.
        remove(name)
        // The new item.
        var item = item(for: name)
        // Where it goes, if that was said.
        if let path {
            // It has to be there.
            guard let keychain = LoginKeychain.calls.open(path) else { return }
            // There.
            item[kSecUseKeychain as String] = keychain
        }
        // Its data.
        item[kSecValueData as String] = secret
        // Readable only while the Mac is unlocked, and never synced to other devices.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        // Save it.
        SecItemAdd(item as CFDictionary, nil)
    }

    /// Removes a secret.
    func remove(_ name: SecretName) {
        // The item's query.
        guard let query = query(for: name) else { return }
        // One at a time. There's a second one only if the user has a second keychain; the end is for safety.
        for _ in 0..<5 where LoginKeychain.deleteFirst(query) != errSecSuccess { return }
    }

    /// Unlocks the login keychain.
    func unlock() -> Bool {
        // The user types the password.
        LoginKeychain.calls.unlock(path ?? LoginKeychain.path)
    }
}
