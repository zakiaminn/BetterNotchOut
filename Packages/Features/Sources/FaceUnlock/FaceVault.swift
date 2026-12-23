// Foundation provides Data and coding.
import Foundation
// LocalAuthentication keeps the Keychain from asking anything.
import LocalAuthentication
// Security provides the Keychain.
import Security
// os provides the lock for the test double.
import os

/// Keeps the password and the face. Everything here may block, so it's only used away from the main
/// thread.
protocol FaceVault: Sendable {
    /// Stores the password, replacing the old one.
    /// - Parameter password: The password.
    /// - Returns: Whether it worked.
    func savePassword(_ password: SecretBytes) -> Bool
    /// Reads the password. Only done inside the re-authorization window, right before it's typed.
    func password() -> SecretBytes?
    /// Stores the face, replacing the old one.
    /// - Parameter template: The face.
    /// - Returns: Whether it worked.
    func saveTemplate(_ template: FaceTemplate) -> Bool
    /// Reads the face.
    func template() -> FaceTemplate?
    /// Whether either of them is there. Neither is read.
    func hasItems() -> Bool
    /// Removes both.
    /// - Returns: Whether nothing is left.
    func wipe() -> Bool
}

/// The login keychain. The items are for this app on this Mac only: they aren't synced, and another app
/// that asks for them needs the user's permission.
struct KeychainVault: FaceVault {
    /// Where the items are, apart from everything else the app stores.
    static let service = "io.github.zakiaminn.betternotchout.faceunlock"
    /// The password's item.
    private static let passwordAccount = "login"
    /// The face's item.
    private static let faceAccount = "face"

    /// What identifies an item.
    /// - Parameter account: Which one.
    private func query(_ account: String) -> [String: Any] {
        // A password in the Keychain's sense.
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false,
        ]
    }

    /// Replaces an item.
    /// - Parameters:
    ///   - data: What's in it.
    ///   - account: Which one.
    private func save(_ data: Data, _ account: String) -> Bool {
        // Which one.
        var item = query(account)
        // The old one goes; there may be none.
        SecItemDelete(item as CFDictionary)
        // The content.
        item[kSecValueData as String] = data
        // Only on this Mac.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        // What the user sees in Keychain Access.
        item[kSecAttrLabel as String] = "BetterNotchOut Face Unlock"
        // Stored.
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// Reads an item, and never asks the user for anything: nobody could answer while the Mac is locked.
    /// - Parameter account: Which one.
    private func read(_ account: String) -> Data? {
        // Which one.
        var query = query(account)
        // Its content.
        query[kSecReturnData as String] = true
        // Only one.
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // No questions.
        let context = LAContext()
        // None at all.
        context.interactionNotAllowed = true
        // Used for this one.
        query[kSecUseAuthenticationContext as String] = context
        // The answer.
        var result: CFTypeRef?
        // Found.
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        // As bytes.
        return result as? Data
    }

    /// Stores the password.
    func savePassword(_ password: SecretBytes) -> Bool {
        // Nothing isn't a password.
        guard !password.isEmpty else { return false }
        // Copied for the Keychain.
        var data = password.withBytes { Data($0) }
        // And wiped again.
        defer { data.resetBytes(in: 0..<data.count) }
        // Stored.
        return save(data, Self.passwordAccount)
    }

    /// Reads the password.
    func password() -> SecretBytes? {
        // As it's stored.
        guard var data = read(Self.passwordAccount), !data.isEmpty else { return nil }
        // Wiped after it's copied.
        defer { data.resetBytes(in: 0..<data.count) }
        // Into memory that's wiped after use.
        return SecretBytes(data)
    }

    /// Stores the face.
    func saveTemplate(_ template: FaceTemplate) -> Bool {
        // As bytes.
        guard let data = try? PropertyListEncoder().encode(template) else { return false }
        // Stored.
        return save(data, Self.faceAccount)
    }

    /// Reads the face.
    func template() -> FaceTemplate? {
        // As it's stored.
        read(Self.faceAccount).flatMap { try? PropertyListDecoder().decode(FaceTemplate.self, from: $0) }
    }

    /// Whether either of them is there. Only their attributes are asked for, so nothing secret is read.
    func hasItems() -> Bool {
        // Either.
        [Self.passwordAccount, Self.faceAccount].contains { account in
            // Which item.
            var query = query(account)
            // Without its content.
            query[kSecReturnAttributes as String] = true
            // Never a dialog.
            let context = LAContext()
            // Not even for this.
            context.interactionNotAllowed = true
            // With the query.
            query[kSecUseAuthenticationContext as String] = context
            // What there is.
            var result: CFTypeRef?
            // Found.
            return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
        }
    }

    /// Removes both.
    func wipe() -> Bool {
        // Both are tried, whatever happens to the first.
        let results = [Self.passwordAccount, Self.faceAccount].map { SecItemDelete(query($0) as CFDictionary) }
        // Gone, or never there.
        return results.allSatisfy { $0 == errSecSuccess || $0 == errSecItemNotFound }
    }
}

/// Keeps both in memory, for tests and trial runs. It never touches the Keychain.
final class MemoryFaceVault: FaceVault {
    /// What's in it.
    private struct Contents {
        /// The password.
        var password: [UInt8]?
        /// The face.
        var template: FaceTemplate?
        /// How often the password was read.
        var reads = 0
    }

    /// Behind a lock.
    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    /// Starts empty.
    init() {}

    /// Whether there's a password.
    var hasPassword: Bool {
        // Looked up.
        contents.withLock { $0.password != nil }
    }

    /// How often the password was read.
    var passwordReads: Int {
        // Looked up.
        contents.withLock { $0.reads }
    }

    /// Stores the password.
    func savePassword(_ password: SecretBytes) -> Bool {
        // Copied.
        let bytes = password.withBytes { Array($0) }
        // Nothing isn't a password.
        guard !bytes.isEmpty else { return false }
        // Stored.
        contents.withLock { $0.password = bytes }
        // Always works.
        return true
    }

    /// Reads the password.
    func password() -> SecretBytes? {
        // Looked up and counted.
        contents.withLock { contents in
            // Counted.
            contents.reads += 1
            // Its bytes.
            return contents.password
        }
        // In memory that's wiped after use.
        .map { SecretBytes($0) }
    }

    /// Stores the face.
    func saveTemplate(_ template: FaceTemplate) -> Bool {
        // Stored.
        contents.withLock { $0.template = template }
        // Always works.
        return true
    }

    /// Reads the face.
    func template() -> FaceTemplate? {
        // Looked up.
        contents.withLock { $0.template }
    }

    /// Whether either of them is there.
    func hasItems() -> Bool {
        // Either.
        contents.withLock { $0.password != nil || $0.template != nil }
    }

    /// Removes both.
    func wipe() -> Bool {
        // Empty.
        contents.withLock { $0 = Contents() }
        // Always works.
        return true
    }
}
