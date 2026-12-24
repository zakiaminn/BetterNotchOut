// Foundation provides FileManager and JSON coding.
import Foundation

/// A feature's own data file: JSON in Application Support, local only, never synced or sent.
///
/// For history that's too big for settings (screen time per app, activity per day). Each
/// feature gets its own folder, named after its ID, so clearing one never touches another.
public struct FeatureDataFile<Value: Codable & Sendable>: Sendable {
    /// Where the file lives.
    public let url: URL

    /// The app's own folder in Application Support. Test runners aren't apps: they get a temporary
    /// folder, so tests that start every feature never touch the user's own history.
    public static var defaultDirectory: URL {
        // Not the app.
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            // One folder per run.
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("BetterNotchOutTests-\(ProcessInfo.processInfo.processIdentifier)")
        }
        // ~/Library/Application Support (always exists for a user process).
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        // Our folder inside it; builds from source have another one than the released app.
        return base.appendingPathComponent(AppIdentity.current.folderName, isDirectory: true)
    }

    /// Names a feature's file.
    /// - Parameters:
    ///   - feature: The feature that owns it.
    ///   - name: The file name, e.g. "usage.json".
    ///   - directory: The app folder (tests pass a temporary one).
    public init(feature: FeatureID, name: String, directory: URL = Self.defaultDirectory) {
        // <app folder>/<feature>/<name>.
        url = directory.appendingPathComponent(feature.rawValue, isDirectory: true).appendingPathComponent(name)
    }

    /// Reads the file; nil when it's missing or unreadable (a damaged file starts over).
    public func load() -> Value? {
        // The bytes, if any.
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Decoded, or nil.
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    /// Writes the file atomically, creating its folder if needed.
    /// - Parameter value: What to store.
    public func save(_ value: Value) throws {
        // Make sure the folder exists.
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Encode.
        let data = try JSONEncoder().encode(value)
        // Write all at once, so a crash never leaves half a file.
        try data.write(to: url, options: .atomic)
    }

    /// Deletes the file (clearing a feature's history).
    public func remove() {
        // Missing is fine.
        try? FileManager.default.removeItem(at: url)
    }
}
