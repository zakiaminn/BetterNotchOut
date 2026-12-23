// Foundation provides the home folder.
import Foundation

/// The user's home folder, for features that read or change another program's files there.
///
/// Only the running app gets the real one. Anywhere else, like in unit tests, it's an empty temporary
/// folder, so a test can never read or change someone's own files.
public enum UserHome {
    /// The folder.
    public static var directory: URL {
        // Not an app: tests, tools and previews.
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            // Made up, and one per process.
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("BetterNotchOutHome-\(ProcessInfo.processInfo.processIdentifier)")
        }
        // The real one, or the one a trial run was given.
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// A path with the home folder written as "~", for showing.
    /// - Parameters:
    ///   - path: The path.
    ///   - home: The home folder.
    public static func abbreviated(_ path: String, home: String = NSHomeDirectory()) -> String {
        // The home folder itself.
        if path == home { return "~" }
        // Inside it, or somewhere else.
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
