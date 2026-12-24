// CryptoKit provides the encryption and the Secure Enclave.
import CryptoKit
// Foundation provides Data and coding.
import Foundation
// Security says when the chip's key may be used.
import Security

/// A key that opens what was sealed for it.
protocol FaceKey {
    /// What has to be kept to find the key again.
    var stored: Data { get }
    /// The half that seals. It isn't a secret.
    var publicKey: P256.KeyAgreement.PublicKey { get }
    /// What this key and another one have in common, which only the two of them can work out.
    /// - Parameter other: The other key's public half.
    func shared(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret
}

/// Makes keys and finds them again.
protocol FaceKeyMaking: Sendable {
    /// Whether this Mac can do that.
    var isSupported: Bool { get }
    /// A new key.
    func make() throws -> any FaceKey
    /// A key that was made before.
    /// - Parameter stored: What was kept of it.
    func load(_ stored: Data) throws -> any FaceKey
}

/// Keys that live in the Mac's Secure Enclave and can't leave it.
///
/// What's sealed for such a key can only be opened by this one chip. So a copy of the Keychain, in a backup
/// or on another Mac, is no use to anybody, not even with the password of the Keychain.
struct ChipKeys: FaceKeyMaking {
    /// Every Mac with Apple silicon or a T2 chip has one.
    var isSupported: Bool { SecureEnclave.isAvailable }

    /// One of the chip's keys.
    private struct Key: FaceKey {
        /// The key. This is only a note for the chip, which keeps the key itself to itself.
        let key: SecureEnclave.P256.KeyAgreement.PrivateKey
        /// The note.
        var stored: Data { key.dataRepresentation }
        /// The half that seals.
        var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }

        /// Worked out inside the chip.
        func shared(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            // By the chip.
            try key.sharedSecretFromKeyAgreement(with: other)
        }
    }

    /// A new key for this Mac only. It works while the screen is locked, which is when it's needed, but not
    /// before the first unlock after a restart.
    func make() throws -> any FaceKey {
        // When it may be used.
        let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil)
        // Never without that.
        guard let access else { throw FaceSealError.noKey }
        // By the chip.
        return Key(key: try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access))
    }

    /// A key that was made before. On another Mac this fails.
    func load(_ stored: Data) throws -> any FaceKey {
        // By the chip.
        Key(key: try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: stored))
    }
}

/// Why something couldn't be sealed or opened.
enum FaceSealError: Error {
    /// The chip gave no key.
    case noKey
    /// What's stored isn't a face.
    case noFace
}

/// The password and the face, encrypted for the chip and tied to each other.
///
/// Both are in one piece, and the password only opens together with exactly the face it was sealed with. So
/// nobody can put their own face next to the password that's in there. They can replace both, so a new password
/// is only ever sealed with a face that was scanned right then.
struct SealedFace: Codable, Equatable {
    /// What the keys are for, so they can't be mistaken for others.
    private static let purpose = Data("BetterNotchOut Face Unlock 1".utf8)

    /// What the chip needs to find its key.
    private let key: Data
    /// The public half of the key that sealed. The other half was forgotten at once.
    private let sender: Data
    /// The face, encrypted.
    private let face: Data
    /// The password, encrypted.
    private let password: Data

    /// Encrypts both.
    /// - Parameters:
    ///   - password: The password.
    ///   - template: The face.
    ///   - keys: Makes the key.
    init(password: SecretBytes, template: FaceTemplate, keys: any FaceKeyMaking) throws {
        // Something to keep.
        guard !password.isEmpty, template.isComplete else { throw FaceSealError.noFace }
        // The chip's key.
        let key = try keys.make()
        // One that's used once.
        let sender = P256.KeyAgreement.PrivateKey()
        // What the two have in common.
        let shared = Self.mix(try sender.sharedSecretFromKeyAgreement(with: key.publicKey), sender.publicKey)
        // The face as bytes.
        let plain = try PropertyListEncoder().encode(template)
        // The face, sealed.
        let face = try ChaChaPoly.seal(plain, using: shared, authenticating: Self.purpose).combined
        // The password, sealed together with that very face, straight from the memory it's in.
        let sealed = try password.withBytes { bytes in
            // Encrypted.
            try ChaChaPoly.seal(bytes, using: shared, authenticating: Self.tie(face)).combined
        }
        // Everything there is to keep.
        (self.key, self.sender, self.face, self.password) = (
            key.stored, sender.publicKey.rawRepresentation, face, sealed
        )
    }

    /// Decrypts the face. The password stays closed.
    /// - Parameter keys: Finds the key.
    func openFace(with keys: any FaceKeyMaking) throws -> FaceTemplate {
        // The bytes.
        let plain = try ChaChaPoly.open(.init(combined: face), using: opener(keys), authenticating: Self.purpose)
        // The face.
        let template = try PropertyListDecoder().decode(FaceTemplate.self, from: plain)
        // Whole, or not at all.
        guard template.isComplete else { throw FaceSealError.noFace }
        // Good.
        return template
    }

    /// Decrypts the password. This fails if the face isn't the one it was sealed with.
    /// - Parameter keys: Finds the key.
    func openPassword(with keys: any FaceKeyMaking) throws -> SecretBytes {
        // The bytes.
        var plain = try ChaChaPoly.open(
            .init(combined: password), using: opener(keys), authenticating: Self.tie(face))
        // Overwritten when we're done.
        defer { plain.resetBytes(in: 0..<plain.count) }
        // In memory of its own.
        return SecretBytes(plain)
    }

    /// The key for both.
    /// - Parameter keys: Finds the chip's key.
    private func opener(_ keys: any FaceKeyMaking) throws -> SymmetricKey {
        // The one that sealed.
        let sender = try P256.KeyAgreement.PublicKey(rawRepresentation: sender)
        // What the two have in common.
        return Self.mix(try keys.load(key).shared(with: sender), sender)
    }

    /// Turns what two keys have in common into a key for encryption.
    /// - Parameters:
    ///   - shared: What they have in common.
    ///   - sender: The one that seals.
    private static func mix(_ shared: SharedSecret, _ sender: P256.KeyAgreement.PublicKey) -> SymmetricKey {
        // The usual way.
        shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: sender.rawRepresentation, sharedInfo: purpose, outputByteCount: 32)
    }

    /// What ties a password to a face.
    /// - Parameter face: The face, encrypted.
    private static func tie(_ face: Data) -> Data {
        // Its fingerprint.
        purpose + Data(SHA256.hash(data: face))
    }
}
