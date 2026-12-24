// Darwin provides the user's home folder as the system knows it.
import Darwin
// Foundation provides Data and coding.
import Foundation
// NotchKit names the app's own Keychain entries.
import NotchKit
// Security provides the Keychain.
import Security

/// Keeps the password and the face, always both together. Everything here may block, so it's only used away
/// from the main thread.
protocol FaceVault: Sendable {
    /// Whether this Mac can keep them safely.
    var isSupported: Bool { get }
    /// Stores both, replacing what was there.
    /// - Parameters:
    ///   - password: The password.
    ///   - face: The face.
    /// - Returns: Whether it worked. If not, nothing is left.
    func save(password: SecretBytes, face: FaceTemplate) -> Bool
    /// Reads the face.
    func face() -> FaceTemplate?
    /// Reads the password. Only done inside the re-authorization window.
    /// - Parameter face: The face it has to belong to.
    /// - Returns: Nil when what's stored is gone, was changed or belongs to another face.
    func password(for face: FaceTemplate) -> SecretBytes?
    /// Whether anything is stored. It isn't read.
    func hasItems() -> Bool
    /// Removes everything.
    /// - Returns: Whether nothing is left.
    func wipe() -> Bool
}

/// The old calls that name one keychain file. Apple would rather have apps use the newer kind of keychain,
/// but that one needs a developer certificate. The calls are behind a protocol, so that only this one place
/// has to know that they're old.
private protocol KeychainCalls: Sendable {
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
}

/// The calls themselves.
private struct OldKeychainCalls: KeychainCalls {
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
}

/// The login keychain, with a single item in it that's encrypted for this Mac's chip.
///
/// Another app can't read the item without the user saying yes to macOS. It can replace the item as a whole,
/// as any app of the user can, but then the user's password is gone along with the user's face.
///
/// The login keychain is named by its file. Otherwise macOS would write into whatever keychain is the
/// default, and any program can change which one that is.
struct KeychainVault: FaceVault {
    /// The item's name within the app.
    private static let account = "unlock"
    /// One at a time, since whether macOS may ask is a setting of the whole app.
    private static let turn = NSLock()
    /// The old calls.
    private static let calls: any KeychainCalls = OldKeychainCalls()

    /// Where the item is, apart from everything else the app stores and from other builds of the app.
    let service: String
    /// The keychain's file.
    let path: String
    /// Makes the key.
    let keys: any FaceKeyMaking

    /// Creates it. Nothing is opened yet.
    /// - Parameters:
    ///   - service: Where the item is.
    ///   - path: The keychain's file; nil for the login keychain.
    ///   - keys: Makes the key.
    init(
        service: String = AppIdentity.current.faceUnlockService,
        path: String? = nil, keys: any FaceKeyMaking = ChipKeys()
    ) {
        // Kept.
        (self.service, self.path, self.keys) = (service, path ?? Self.loginKeychain, keys)
    }

    /// Where the login keychain is. The home folder comes from the user database and not from the
    /// environment, which whoever starts the app can choose.
    private static var loginKeychain: String {
        // The user's entry.
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) }
        // Without one there's no such file, and nothing works.
        return (home ?? "/var/empty") + "/Library/Keychains/login.keychain-db"
    }

    /// Whether this Mac has the chip.
    var isSupported: Bool { keys.isSupported }

    /// What identifies the item.
    private var query: [String: Any] {
        // A password of ours that isn't synced.
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account, kSecAttrSynchronizable as String: false,
        ]
    }

    /// Does something with the login keychain and nothing else.
    /// - Parameters:
    ///   - isAsking: Whether macOS may ask the user something, like for the keychain's password.
    ///   - body: What to do.
    /// - Returns: Nil when there's no such keychain.
    private func withKeychain<Result>(isAsking: Bool, _ body: (SecKeychain) -> Result?) -> Result? {
        // One at a time.
        Self.turn.withLock {
            // Nobody could answer while the Mac is locked.
            let before = Self.calls.letAsk(isAsking)
            // Afterwards it's as it was.
            defer { _ = Self.calls.letAsk(before) }
            // The file.
            return Self.calls.open(path).flatMap(body)
        }
    }

    /// Reads the item, and never asks the user for anything.
    private func read() -> SealedFace? {
        // Quietly.
        withKeychain(isAsking: false) { keychain in
            // The item.
            var query = query
            // Only here.
            query[kSecMatchSearchList as String] = [keychain]
            // Its contents.
            query[kSecReturnData as String] = true
            // One.
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            // The result.
            var result: CFTypeRef?
            // Look.
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
            // As it was stored. All of it is encrypted, so no copy of it has to be wiped.
            return (result as? Data).flatMap { try? PropertyListDecoder().decode(SealedFace.self, from: $0) }
        }
    }

    /// Stores both.
    func save(password: SecretBytes, face: FaceTemplate) -> Bool {
        // The old item goes first, whatever happens.
        guard wipe() else { return false }
        // Encrypted.
        guard let sealed = try? SealedFace(password: password, template: face, keys: keys),
            let data = try? PropertyListEncoder().encode(sealed)
        else { return false }
        // The user is here and can answer.
        return withKeychain(isAsking: true) { keychain in
            // The new item.
            var item = query
            // Here and nowhere else.
            item[kSecUseKeychain as String] = keychain
            // Its contents.
            item[kSecValueData as String] = data
            // What Keychain Access shows.
            item[kSecAttrLabel as String] = "BetterNotchOut Face Unlock"
            // Stored.
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        } ?? false
    }

    /// Reads the face.
    func face() -> FaceTemplate? {
        // Nil when it isn't what we wrote.
        read().flatMap { try? $0.openFace(with: keys) }
    }

    /// Reads the password.
    func password(for face: FaceTemplate) -> SecretBytes? {
        // The item as it is now, which may be another one than when the face was read.
        guard let sealed = read(), let stored = try? sealed.openFace(with: keys), stored == face else { return nil }
        // It belongs to this face.
        return try? sealed.openPassword(with: keys)
    }

    /// Whether the item is there. Only its attributes are asked for, so nothing is read.
    func hasItems() -> Bool {
        // Quietly.
        withKeychain(isAsking: false) { keychain in
            // The item.
            var query = query
            // Only here.
            query[kSecMatchSearchList as String] = [keychain]
            // Without its contents.
            query[kSecReturnAttributes as String] = true
            // The result.
            var result: CFTypeRef?
            // There or not.
            return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
        } ?? false
    }

    /// Removes the item.
    func wipe() -> Bool {
        // The user asked for it and is here.
        withKeychain(isAsking: true) { keychain in
            // The item.
            var query = query
            // Only here.
            query[kSecMatchSearchList as String] = [keychain]
            // Gone.
            let result = SecItemDelete(query as CFDictionary)
            // Gone, or never there.
            return result == errSecSuccess || result == errSecItemNotFound
        } ?? false
    }
}
