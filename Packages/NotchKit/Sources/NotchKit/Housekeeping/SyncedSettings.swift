// Foundation provides dates and JSON.
import Foundation

/// The settings of all the user's Macs, and when each of them was last changed (APP-05).
///
/// Every Mac writes one file of its own and reads everybody's. Two Macs therefore never write the same file,
/// which is what makes iCloud Drive create "conflicted copies". The newest change of each setting wins.
struct SyncedSettings: Codable, Equatable, Sendable {
    /// One setting as it was last changed.
    struct Entry: Codable, Equatable, Sendable {
        /// The value; nil when the setting was put back to its standard.
        var value: StoredValue?
        /// When it was changed.
        var changed: Date
    }

    /// Says what the file is.
    static let format = "BetterNotchOut synced settings"
    /// The newest shape of the file this version understands.
    static let newestVersion = 1
    /// The largest file that's read.
    static let largest = 16 * 1024 * 1024

    /// How far apart two Macs' clocks may be, in seconds.
    static let clockDifference: TimeInterval = 300

    /// What the file is; always `format`.
    var format = Self.format
    /// The shape of the file.
    var formatVersion = Self.newestVersion
    /// The settings, by name.
    var entries: [String: Entry] = [:]

    /// The synced settings among everything that's stored.
    /// - Parameter stored: The defaults domain's content.
    static func current(in stored: [String: Any]) -> [String: StoredValue] {
        // Ours, and nothing about this one Mac.
        stored.filter { AppTraces.isSynced($0.key) }.compactMapValues { StoredValue($0) }
    }

    /// Notes what was changed on this Mac since the last time.
    /// - Parameters:
    ///   - current: The settings as they are.
    ///   - date: When, for the changed ones.
    /// - Returns: Whether anything was.
    @discardableResult
    mutating func note(_ current: [String: StoredValue], at date: Date) -> Bool {
        // As it was.
        let before = entries
        // New and different ones.
        for (name, value) in current where entries[name]?.value != value {
            // From now on.
            entries[name] = Entry(value: value, changed: date)
        }
        // Those that were put back to their standard.
        for (name, entry) in entries where entry.value != nil && current[name] == nil {
            // Noted as such, so that the other Macs do the same.
            entries[name] = Entry(value: nil, changed: date)
        }
        // Different, or not.
        return entries != before
    }

    /// Takes over what other Macs changed later.
    /// - Parameters:
    ///   - other: Another Mac's settings.
    ///   - now: The time.
    mutating func merge(_ other: SyncedSettings, now: Date) {
        // Each of them; a file can be edited, so only what may be synced.
        for (name, theirs) in other.entries where AppTraces.isSynced(name) {
            // A Mac whose clock runs ahead would win every time, so its changes wait until their time has come.
            guard theirs.changed <= now + Self.clockDifference else { continue }
            // Not known here.
            guard let ours = entries[name] else {
                // Taken.
                entries[name] = theirs
                // The next one.
                continue
            }
            // The later one, and the same one everywhere if both changed in the same moment.
            if (theirs.changed, theirs.order) > (ours.changed, ours.order) { entries[name] = theirs }
        }
    }

    /// The content of a file.
    func encoded() throws -> Data {
        // The same order every time, so that nothing is written if nothing changed.
        let encoder = JSONEncoder()
        // One setting per line.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Exact.
        encoder.dateEncodingStrategy = .secondsSince1970
        // All of it.
        return try encoder.encode(self)
    }

    /// Creates an empty one.
    init() {}

    /// Reads a file; nil if it's something else, damaged or from a newer version.
    /// - Parameter data: Its content.
    init?(reading data: Data) {
        // Nobody has settings this large.
        guard data.count <= Self.largest else { return nil }
        // As it was written.
        let decoder = JSONDecoder()
        // Exact.
        decoder.dateDecodingStrategy = .secondsSince1970
        // One of ours, in a shape we know.
        guard let read = try? decoder.decode(SyncedSettings.self, from: data), read.format == Self.format,
            read.formatVersion <= Self.newestVersion
        else { return nil }
        // Ready.
        self = read
    }
}

extension SyncedSettings.Entry {
    /// Something to compare two values by, when two Macs changed a setting in the same moment.
    var order: String {
        // Any order will do, as long as every Mac has the same.
        value.map { "\($0)" } ?? ""
    }
}

/// Reads and writes the files of the synced settings, away from the main thread: iCloud Drive may have to
/// download them first.
actor SyncedSettingsFolder {
    /// The folder all the Macs share.
    let folder: URL
    /// This Mac's name for its file.
    let device: String

    /// Opens the folder.
    /// - Parameters:
    ///   - folder: The folder.
    ///   - device: This Mac's name.
    init(folder: URL, device: String) {
        // Kept.
        self.folder = folder
        // Kept.
        self.device = device
    }

    /// How the files are called.
    private static let prefix = "settings-"

    /// This Mac's file.
    private var ownFile: URL {
        // One for each Mac.
        folder.appendingPathComponent("\(Self.prefix)\(device).json")
    }

    /// What the other Macs have written.
    func others() -> [SyncedSettings] {
        // Everything in the folder.
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // Settings of the others.
        return files.filter {
            // Ours and somebody else's.
            $0.lastPathComponent.hasPrefix(Self.prefix) && $0.pathExtension == "json"
                && $0.lastPathComponent != ownFile.lastPathComponent
        }
        // In the same order every time.
        .sorted { $0.path < $1.path }
        // Damaged ones are skipped; their Mac will write them again.
        .compactMap { (try? Data(contentsOf: $0)).flatMap { SyncedSettings(reading: $0) } }
    }

    /// Writes this Mac's file, unless it says the same already.
    /// - Parameter settings: The settings.
    func write(_ settings: SyncedSettings) throws {
        // As text.
        let data = try settings.encoded()
        // Nothing new, so the other Macs aren't woken up.
        guard (try? Data(contentsOf: ownFile)) != data else { return }
        // Perhaps the first time.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // All at once.
        try data.write(to: ownFile, options: .atomic)
    }
}
