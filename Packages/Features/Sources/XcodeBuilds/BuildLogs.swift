// Foundation reads property lists.
import Foundation

/// How a build ended.
struct BuildResult: Equatable, Identifiable, Sendable {
    /// The log's ID.
    let id: String
    /// The scheme, or what else was built.
    let name: String
    /// When it began.
    let started: Date
    /// When it ended.
    let ended: Date
    /// Whether it worked.
    let isSuccess: Bool
    /// How many errors it had.
    let errors: Int
    /// How many warnings it had.
    let warnings: Int
}

/// Reads what Xcode notes about its builds.
enum BuildLogs {
    /// Reads the list of a project's builds, `Logs/Build/LogStoreManifest.plist`.
    /// - Parameter data: The property list.
    /// - Returns: The finished builds, oldest first; nothing if Xcode has changed the format.
    static func results(in data: Data) -> [BuildResult] {
        // The logs by ID.
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let logs = root["logs"] as? [String: [String: Any]]
        else { return [] }
        // Each.
        return logs.compactMap { id, log in
            // When.
            guard let started = log["timeStartedRecording"] as? Double,
                let ended = log["timeStoppedRecording"] as? Double,
                ended >= started
            else { return nil }
            // What it's called.
            let title = log["signature"] as? String ?? log["title"] as? String ?? ""
            // Cleaning is no build.
            guard !title.hasPrefix("Clean") else { return nil }
            // How it went.
            let outcome = log["primaryObservable"] as? [String: Any] ?? [:]
            // Errors.
            let errors = outcome["totalNumberOfErrors"] as? Int ?? 0
            // "S" for success, "W" with warnings, "E" with errors.
            let status = outcome["highLevelStatus"] as? String ?? "S"
            // Together.
            return BuildResult(
                id: id, name: log["schemeIdentifier-schemeName"] as? String ?? title,
                started: Date(timeIntervalSinceReferenceDate: started),
                ended: Date(timeIntervalSinceReferenceDate: ended), isSuccess: status != "E" && errors == 0,
                errors: errors, warnings: outcome["totalNumberOfWarnings"] as? Int ?? 0)
        }.sorted { $0.ended < $1.ended }
    }

    /// The folder Xcode builds in.
    /// - Parameters:
    ///   - home: The home folder.
    ///   - custom: The folder from Xcode's settings, if the user has picked one.
    static func derivedData(home: URL, custom: String?) -> URL {
        // One that's the same for all projects.
        if let custom, custom.hasPrefix("/") { return URL(fileURLWithPath: custom, isDirectory: true) }
        // The usual one; a folder beside each project can't be watched.
        return home.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
    }

    /// A folder's path without links, the way the system reports changes in it.
    /// - Parameter folder: The folder; it may not be there yet, like before Xcode's first build.
    static func realPath(_ folder: URL) -> String {
        // The part that isn't there.
        var missing: [String] = []
        // The part that is.
        var existing = folder.standardizedFileURL
        // Up to a folder that's there; the top one always is.
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            // One less.
            missing.insert(existing.lastPathComponent, at: 0)
            // One up.
            existing.deleteLastPathComponent()
        }
        // Its real name, every link followed.
        let name = realpath(existing.path, nil)
        // The system made room for it.
        defer { free(name) }
        // As it is, if there's none.
        let real = name.map { String(cString: $0) } ?? existing.path
        // Together again.
        return missing.reduce(real) { ($0 as NSString).appendingPathComponent($1) }
    }

    /// The folder from Xcode's settings.
    static var customFolder: String? {
        // Read from Xcode's own preferences, without changing anything.
        CFPreferencesCopyAppValue("IDECustomDerivedDataLocation" as CFString, "com.apple.dt.Xcode" as CFString)
            as? String
    }

    /// What changed in a project's folder.
    enum Place: Equatable {
        /// Where the build system keeps its state.
        case state
        /// Where the logs go.
        case logs
    }

    /// Reads a changed folder's path.
    /// - Parameters:
    ///   - path: The changed folder.
    ///   - root: The folder Xcode builds in.
    /// - Returns: The project's folder and what changed in it. Builds for the index and for previews are elsewhere.
    static func place(of path: String, in root: String) -> (project: String, place: Place)? {
        // Below the root.
        guard path.hasPrefix(root + "/") else { return nil }
        // Folder by folder.
        let parts = path.dropFirst(root.count + 1).split(separator: "/")
        // The first one is the project's.
        guard let project = parts.first else { return nil }
        // By the rest.
        switch parts.dropFirst().joined(separator: "/") {
        // The state.
        case "Build/Intermediates.noindex/XCBuildData": return (String(project), .state)
        // The logs.
        case "Logs/Build": return (String(project), .logs)
        // Anything else.
        default: return nil
        }
    }

    /// A project's name from its folder, like "Tiny-abcdefghijklmnopqrstuvwxyzab".
    /// - Parameter folder: The folder's name.
    static func projectName(_ folder: String) -> String {
        // Xcode adds 28 letters.
        folder.replacingOccurrences(of: "-[a-z]{28}$", with: "", options: .regularExpression)
    }
}
