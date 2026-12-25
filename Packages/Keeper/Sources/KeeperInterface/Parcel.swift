/// A secret with the newest version of the app that has seen it, the way it lies in the keychain.
///
/// The version is inside, with the secret, because other programs can change everything on the outside of a
/// keychain item without being asked.
public struct Parcel: Equatable, Sendable {
    /// How every parcel begins: "BNO" and the number of this form.
    private static let start: [UInt8] = [0x42, 0x4E, 0x4F, 1]

    /// Whether something begins like a parcel of this form or a later one. Forms are counted up to 31; as characters
    /// those are none that a key could have.
    /// - Parameter bytes: What lay in the keychain.
    public static func begins(_ bytes: [UInt8]) -> Bool {
        // The three letters and a small number.
        bytes.count >= start.count && bytes.starts(with: start.dropLast()) && bytes[start.count - 1] < 32
    }

    /// The newest version that has seen it.
    public let version: AppVersion
    /// The secret.
    public let secret: [UInt8]

    /// Packs a secret.
    /// - Parameters:
    ///   - version: The version that brings it.
    ///   - secret: The secret.
    public init(version: AppVersion, secret: [UInt8]) {
        // Kept.
        (self.version, self.secret) = (version, secret)
    }

    /// Opens what lay in the keychain.
    /// - Parameter bytes: What was there. Nil comes back if it isn't a parcel.
    public init?(_ bytes: [UInt8]) {
        // Where the version begins, after the byte that says how long it is.
        let versionStart = Self.start.count + 1
        // Ours.
        guard bytes.count >= versionStart, bytes.starts(with: Self.start) else { return nil }
        // Where the secret begins.
        let secretStart = versionStart + Int(bytes[versionStart - 1])
        // Long enough for a version, and the version is one.
        guard bytes.count >= secretStart,
            let version = AppVersion(String(decoding: bytes[versionStart..<secretStart], as: UTF8.self))
        else { return nil }
        // The rest is the secret.
        self.init(version: version, secret: Array(bytes[secretStart...]))
    }

    /// What goes into the keychain.
    public var bytes: [UInt8] {
        // The version as text: at most 45 characters, so its length fits in one byte.
        let version = Array(version.text.utf8)
        // One after the other.
        return Self.start + [UInt8(version.count)] + version + secret
    }
}
