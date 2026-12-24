// Foundation provides Bundle.
import Foundation

/// Which copy of the app this is, and the names its own things have.
///
/// The released app keeps the names it always had. Every other copy (a build from source, a trial copy with
/// an identifier of its own) gets its own folder and its own Keychain entries, so nothing it does, uninstalling
/// included, can touch what belongs to the released app.
public struct AppIdentity: Equatable, Sendable {
    /// The copy's bundle identifier.
    public let bundleID: String

    /// Describes a copy.
    /// - Parameter bundleID: Its bundle identifier.
    public init(bundleID: String) {
        // Kept.
        self.bundleID = bundleID
    }

    /// The running copy. Test runners aren't apps and get a name that no app has.
    public static let current = AppIdentity(
        bundleID: Bundle.main.bundlePath.hasSuffix(".app")
            ? Bundle.main.bundleIdentifier ?? "\(AppLifecycle.releaseBundleID).unnamed"
            : "\(AppLifecycle.releaseBundleID).tests")

    /// Whether it's the released app.
    public var isRelease: Bool {
        // One identifier only.
        bundleID == AppLifecycle.releaseBundleID
    }

    /// The name of the app's folder in Application Support and in iCloud Drive.
    public var folderName: String {
        // The released app's.
        guard !isRelease else { return "BetterNotchOut" }
        // What comes after the released app's identifier, like "dev".
        let suffix = bundleID.replacingOccurrences(of: "\(AppLifecycle.releaseBundleID).", with: "", options: .anchored)
        // A folder's name can't have a slash in it.
        return "BetterNotchOut " + suffix.replacingOccurrences(of: "/", with: "-")
    }

    /// The service its Keychain entries are filed under.
    public var keychainService: String {
        // The same as the identifier.
        bundleID
    }

    /// The service of the face and password that Face Unlock keeps.
    public var faceUnlockService: String {
        // An entry of its own.
        "\(bundleID).faceunlock"
    }
}
