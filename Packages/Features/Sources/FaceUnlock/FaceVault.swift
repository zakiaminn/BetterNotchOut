// Foundation provides Data and coding.
import Foundation
// NotchKit names the app's own Keychain entries and knows the keeper.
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
    /// Takes over what a version of the app from before the keeper stored. macOS asks the user for the keychain's
    /// password then, so it's only done when they're there.
    /// - Returns: False when the user said no to macOS. Then nothing was changed.
    func takeOver() -> Bool
    /// Whether anything is stored. It isn't read.
    func hasItems() -> Bool
    /// Removes everything.
    /// - Returns: Whether nothing is left.
    func wipe() -> Bool
}

/// The login keychain, with a single item in it that's encrypted for this Mac's chip.
///
/// Another app can't read the item without the user saying yes to macOS. It can replace the item as a whole,
/// as any app of the user can, but then the user's password is gone along with the user's face.
///
/// In the released app the item belongs to the keeper, so the next version can read it as well (docs/adr/0014). The
/// keeper gives it to nobody but the app, and what it gives is still encrypted.
///
/// The login keychain is named by its file. Otherwise macOS would write into whatever keychain is the
/// default, and any program can change which one that is.
struct KeychainVault: FaceVault {
    /// The item's name within the app.
    private static let account = "unlock"
    /// One at a time, since whether macOS may ask is a setting of the whole app.
    private static let turn = NSLock()

    /// Where the item is, apart from everything else the app stores and from other builds of the app.
    let service: String
    /// The keychain's file.
    let path: String
    /// Makes the key.
    let keys: any FaceKeyMaking
    /// The keeper; nil in builds from source.
    let keeper: (any SecretKeeping)?

    /// Creates it. Nothing is opened yet.
    /// - Parameters:
    ///   - service: Where the item is.
    ///   - path: The keychain's file; nil for the login keychain.
    ///   - keys: Makes the key.
    ///   - keeper: The keeper; nil to do without.
    init(
        service: String = AppIdentity.current.faceUnlockService,
        path: String? = nil, keys: any FaceKeyMaking = ChipKeys(),
        keeper: (any SecretKeeping)? = KeeperClient.current
    ) {
        // Kept.
        (self.service, self.path, self.keys, self.keeper) = (service, path ?? LoginKeychain.path, keys, keeper)
    }

    /// Whether this Mac has the chip.
    var isSupported: Bool { keys.isSupported }

    /// The item, as the keeper knows it.
    private var name: SecretName {
        // With what Keychain Access shows.
        SecretName(service: service, account: Self.account, label: "BetterNotchOut Face Unlock")
    }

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
            let before = LoginKeychain.calls.letAsk(isAsking)
            // Afterwards it's as it was.
            defer { _ = LoginKeychain.calls.letAsk(before) }
            // The file.
            return LoginKeychain.calls.open(path).flatMap(body)
        }
    }

    /// Reads the item, and never asks the user for anything.
    private func read() -> SealedFace? {
        // What the keeper says.
        switch keeper?.read(name) {
        // As it was stored. All of it is encrypted, so no copy of it has to be wiped.
        case .secret(let data): Self.sealed(data)
        // Not for us.
        case .refused, .locked, .nothing, .failed: nil
        // No keeper, or the item isn't the keeper's. macOS decides, and this very build may have stored it.
        case .foreign, .unavailable, nil: readDirectly(isAsking: false).flatMap(Self.sealed)
        }
    }

    /// Understands an item.
    /// - Parameter data: What's in it.
    private static func sealed(_ data: Data) -> SealedFace? {
        // Nil when it isn't one.
        try? PropertyListDecoder().decode(SealedFace.self, from: data)
    }

    /// Reads the item without the keeper.
    /// - Parameter isAsking: Whether macOS may ask the user for the keychain's password.
    private func readDirectly(isAsking: Bool) -> Data? {
        // One at a time.
        withKeychain(isAsking: isAsking) { keychain in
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
            // As it was stored, without what the keeper may have put around it.
            return (result as? Data).flatMap(LoginKeychain.unpacked)
        }
    }

    /// Takes over what a version from before the keeper stored.
    func takeOver() -> Bool {
        // Everything else is fine, or can't be helped by asking.
        guard let keeper, keeper.read(name) == .foreign else { return true }
        // The user is here and can answer.
        guard let data = readDirectly(isAsking: true) else { return false }
        // Not something we sealed. It stays the way it is, and the next scan says that it's of no use.
        guard Self.sealed(data) != nil else { return true }
        // How the keeper likes it.
        switch keeper.write(data, as: name) {
        // It's the keeper's from now on.
        case .stored: return true
        // Locked a moment ago. Nothing was changed.
        case .locked: return false
        // Stored as it was, so nothing is lost.
        case .failed: return storeDirectly(data)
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
        // With the keeper, or without it.
        return keeper?.write(data, as: name) == .stored || storeDirectly(data)
    }

    /// Stores the item without the keeper. The next version of the app can't read it then without asking.
    /// - Parameter data: What goes into it.
    /// - Returns: Whether it worked.
    private func storeDirectly(_ data: Data) -> Bool {
        // The user is here and can answer.
        withKeychain(isAsking: true) { keychain in
            // Nothing may be in the way.
            _ = deleteItem(from: keychain)
            // The new item.
            var item = query
            // Here and nowhere else.
            item[kSecUseKeychain as String] = keychain
            // Its contents.
            item[kSecValueData as String] = data
            // What Keychain Access shows.
            item[kSecAttrLabel as String] = name.label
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
        withKeychain(isAsking: true, deleteItem) ?? false
    }

    /// Removes the item, whoever stored it.
    /// - Parameter keychain: From where.
    /// - Returns: Whether nothing is left.
    private func deleteItem(from keychain: SecKeychain) -> Bool {
        // The item.
        var query = query
        // Only here.
        query[kSecMatchSearchList as String] = [keychain]
        // Gone.
        let result = LoginKeychain.deleteFirst(query)
        // Gone, or never there.
        return result == errSecSuccess || result == errSecItemNotFound
    }
}
