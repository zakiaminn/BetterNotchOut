// Foundation provides files.
import Foundation

/// An app's identity, as far as its files are named after it.
struct AppIdentity: Equatable, Sendable {
    /// Its name.
    let name: String
    /// Where it is.
    let path: String
    /// Its bundle ID.
    let bundleID: String
    /// Its version.
    let version: String

    /// Describes an app.
    /// - Parameters:
    ///   - name: Its name.
    ///   - path: Where it is.
    ///   - bundleID: Its bundle ID.
    ///   - version: Its version.
    init(name: String, path: String, bundleID: String, version: String = "") {
        // Kept.
        self.name = name
        // Kept.
        self.path = path
        // Kept.
        self.bundleID = bundleID
        // Kept.
        self.version = version
    }
}

/// One thing an app would leave behind, or the app itself.
struct Leftover: Equatable, Identifiable, Sendable {
    /// Where it is.
    let path: String
    /// How big it is, in bytes.
    let size: UInt64
    /// Whether it's the app itself.
    let isApp: Bool

    /// The path is the key.
    var id: String { path }
}

/// Decides which files belong to an app, by name only. It would rather miss a file than take one
/// that belongs to something else.
struct LeftoverRule: Sendable {
    /// The app.
    let app: AppIdentity
    /// The bundle IDs of every other installed app.
    let others: [String]

    /// Whether a file or folder belongs to the app.
    /// - Parameters:
    ///   - entry: Its name.
    ///   - matchesName: Whether the app's plain name counts too (only where apps make their own
    ///     folder by name, such as Application Support).
    func matches(_ entry: String, matchesName: Bool) -> Bool {
        // Without the endings macOS adds.
        let name = Self.stem(entry).lowercased()
        // The app's own.
        let bundleID = app.bundleID.lowercased()
        // A folder named exactly like the app; very short names could be anything.
        if matchesName, name == app.name.lowercased(), name.count > 2 { return true }
        // IDs without a dot are too vague.
        guard bundleID.contains(".") else { return false }
        // The ID itself, something of the app's ("id.helper"), or a shared folder that starts with
        // a team ("ABCDE12345.id", "group.id").
        let parts = name.split(separator: ".").map(String.init)
        // The ID's parts.
        let wanted = bundleID.split(separator: ".").map(String.init)
        // The ID somewhere in it, whole parts only, with at most two parts before it.
        let start = (0...2).first { offset in
            // Long enough, and the same there.
            parts.count >= offset + wanted.count && Array(parts[offset..<(offset + wanted.count)]) == wanted
        }
        // Not in it.
        guard let start else { return false }
        // Another app whose ID begins with this one's has the better claim ("x.app" and "x.app.pro").
        return !others.contains { other in
            // Its parts.
            let theirs = other.lowercased().split(separator: ".").map(String.init)
            // Longer than ours, and the file carries all of it.
            return theirs.count > wanted.count && parts.count >= start + theirs.count
                && Array(parts[start..<(start + theirs.count)]) == theirs
        }
    }

    /// A name without the endings macOS adds to files named after apps.
    /// - Parameter entry: The name.
    static func stem(_ entry: String) -> String {
        // Each known ending.
        for ending in [".plist", ".savedState", ".binarycookies", ".log"] where entry.hasSuffix(ending) {
            // Without it.
            return String(entry.dropLast(ending.count))
        }
        // As it is.
        return entry
    }
}

/// Finds an app's files and moves them to the Trash.
protocol LeftoverFinding: Sendable {
    /// Every app the user installed, by name.
    func apps() async -> [AppIdentity]
    /// The app and everything it would leave behind, the app first.
    /// - Parameter app: The app.
    func leftovers(of app: AppIdentity) async -> [Leftover]
    /// Moves files to the Trash, where they can be put back.
    /// - Parameter paths: The files.
    /// - Returns: The ones that couldn't be moved.
    func trash(_ paths: [String]) async -> [String]
}

/// Looks through the places macOS gives apps for their files.
actor LeftoverScanner: LeftoverFinding {
    /// One place to look in.
    struct Place: Sendable {
        /// The folder.
        let path: String
        /// Whether apps make folders with their plain name there.
        let byName: Bool
    }

    /// Where apps keep their files.
    private let places: [Place]
    /// Where apps are.
    private let appFolders: [String]

    /// Creates a scanner.
    /// - Parameters:
    ///   - home: The user's home folder (tests pass a temporary one).
    ///   - shared: The Mac's shared Library folder.
    ///   - appFolders: Where apps are.
    init(
        home: String = NSHomeDirectory(), shared: String = "/Library",
        appFolders: [String] = ["/Applications", NSHomeDirectory() + "/Applications"]
    ) {
        // The user's Library.
        let library = home + "/Library"
        // Folders by name.
        let named = ["Application Support", "Caches", "Logs"]
        // Files and folders by bundle ID only.
        let identified = [
            "Preferences", "Preferences/ByHost", "Containers", "Group Containers", "Application Scripts",
            "Saved Application State", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents",
        ]
        // The user's own.
        let own =
            named.map { Place(path: library + "/" + $0, byName: true) }
            + identified.map { Place(path: library + "/" + $0, byName: false) }
        // Everyone's; moving these may need an administrator.
        let everyones =
            named.map { Place(path: shared + "/" + $0, byName: true) }
            + ["Preferences", "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools"].map {
                // By bundle ID only.
                Place(path: shared + "/" + $0, byName: false)
            }
        // All of them.
        places = own + everyones
        // Kept.
        self.appFolders = appFolders
    }

    /// Every app the user installed, by name.
    func apps() -> [AppIdentity] {
        // Each folder, and one level of folders in it.
        let paths = appFolders.flatMap { folder in
            // What's in it.
            Self.entries(of: folder).flatMap { entry -> [String] in
                // An app, or a folder that may hold some.
                entry.hasSuffix(".app")
                    ? ["\(folder)/\(entry)"]
                    : Self.entries(of: "\(folder)/\(entry)").filter { $0.hasSuffix(".app") }
                        .map { "\(folder)/\(entry)/\($0)" }
            }
        }
        // Described, by name.
        return paths.compactMap(Self.identity).sorted {
            // As people sort.
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// The app and everything it would leave behind, the app first.
    /// - Parameter app: The app.
    func leftovers(of app: AppIdentity) -> [Leftover] {
        // Who else could own a file.
        let others = apps().filter { $0.path != app.path }.map(\.bundleID)
        // Another copy of the same app still needs its files.
        guard !others.contains(where: { $0.caseInsensitiveCompare(app.bundleID) == .orderedSame }) else {
            // Only this copy.
            return [Leftover(path: app.path, size: Self.size(of: app.path), isApp: true)]
        }
        // What belongs to it.
        let rule = LeftoverRule(app: app, others: others)
        // Each place.
        let files = places.flatMap { place in
            // What's in it and matches.
            Self.entries(of: place.path).filter { rule.matches($0, matchesName: place.byName) }.map {
                // Its full path.
                "\(place.path)/\($0)"
            }
        }
        // The app first, then its files.
        return [Leftover(path: app.path, size: Self.size(of: app.path), isApp: true)]
            + files.map { Leftover(path: $0, size: Self.size(of: $0), isApp: false) }
    }

    /// Moves files to the Trash, where they can be put back.
    /// - Parameter paths: The files.
    /// - Returns: The ones that couldn't be moved.
    func trash(_ paths: [String]) -> [String] {
        // One by one: one that's refused doesn't keep the others.
        paths.filter { path in
            // Moved, or kept in the list.
            (try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)) == nil
        }
    }

    /// A folder's visible entries; none when it can't be read.
    /// - Parameter folder: The folder.
    private static func entries(of folder: String) -> [String] {
        // Hidden files aren't named after apps.
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }
    }

    /// Reads an app's identity; nil when it has no bundle ID.
    /// - Parameter path: The app.
    private static func identity(of path: String) -> AppIdentity? {
        // Its property list.
        guard let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleID = info["CFBundleIdentifier"] as? String
        else { return nil }
        // Described, named like its file.
        return AppIdentity(
            name: String(URL(fileURLWithPath: path).lastPathComponent.dropLast(4)), path: path, bundleID: bundleID,
            version: info["CFBundleShortVersionString"] as? String ?? "")
    }

    /// How much room a file or folder takes.
    /// - Parameter path: The file or folder.
    private static func size(of path: String) -> UInt64 {
        // What's asked about each file.
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        /// One file's room.
        /// - Parameter url: The file.
        func room(_ url: URL) -> UInt64 {
            // Folders themselves take none.
            UInt64(max((try? url.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0, 0))
        }
        // Where it is.
        let url = URL(fileURLWithPath: path)
        // Itself, for a plain file.
        var total = room(url)
        // Everything inside, for a folder.
        if let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            // Each file.
            for case let file as URL in files { total += room(file) }
        }
        // All of it.
        return total
    }
}
