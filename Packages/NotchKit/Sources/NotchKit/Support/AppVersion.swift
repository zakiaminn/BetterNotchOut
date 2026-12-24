// Foundation provides Bundle.
import Foundation

/// The running app's version.
public enum AppVersion {
    /// What users see, like "1.0.0".
    public static let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// The build number.
    public static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    /// Whether one version comes after another. "1.10.0" is newer than "1.9.2".
    /// - Parameters:
    ///   - version: The one.
    ///   - other: The other.
    public static func isNewer(_ version: String, than other: String) -> Bool {
        // Number by number, not letter by letter.
        version.compare(other, options: .numeric) == .orderedDescending
    }
}
