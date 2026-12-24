// Foundation provides JSON and property lists.
import Foundation

/// A stored setting's value, in the few shapes settings have. Everything else is left out of backups.
public enum StoredValue: Equatable, Sendable, Codable {
    /// A switch.
    case bool(Bool)
    /// A number.
    case number(Double)
    /// Text, which includes choices, lists in JSON and shortcuts.
    case text(String)
    /// Several texts: apps, tabs, displays.
    case list([String])

    /// The longest text that's believed. The largest real one, a long list of cities, has a few thousand.
    static let longestText = 1_000_000

    /// Reads a value as the defaults database hands it out.
    /// - Parameter object: The value.
    public init?(_ object: Any) {
        // Each shape.
        switch object {
        // Switches are numbers too, so they come first and are told apart by their type.
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): self = .bool(number.boolValue)
        // Whole ones included.
        case let number as NSNumber where number.doubleValue.isFinite: self = .number(number.doubleValue)
        // Not endlessly long.
        case let text as String where text.utf8.count <= Self.longestText: self = .text(text)
        // Only texts in it.
        case let list as [String] where list.reduce(0, { $0 + $1.utf8.count }) <= Self.longestText:
            // As it is.
            self = .list(list)
        // Dates, data and dictionaries aren't ours.
        default: return nil
        }
    }

    /// The value as the defaults database takes it.
    public var object: Any {
        // Each shape.
        switch self {
        // A switch.
        case .bool(let value): value
        // Whole numbers are stored as such, so that a setting that counts can read them.
        case .number(let value): Int(exactly: value).map { $0 as Any } ?? value
        // Text.
        case .text(let value): value
        // Texts.
        case .list(let value): value
        }
    }

    /// Reads a value from JSON.
    public init(from decoder: any Decoder) throws {
        // Just the value, without a name.
        let container = try decoder.singleValueContainer()
        // JSON tells switches and numbers apart by itself.
        if let value = try? container.decode(Bool.self) {
            // A switch.
            self = .bool(value)
        } else if let value = try? container.decode(Double.self), value.isFinite {
            // A number.
            self = .number(value)
        } else if let value = try? container.decode(String.self), value.utf8.count <= Self.longestText {
            // Text.
            self = .text(value)
        } else {
            // Texts, or something that isn't a setting.
            self = .list(try container.decode([String].self))
        }
    }

    /// Writes the value as JSON.
    public func encode(to encoder: any Encoder) throws {
        // Just the value.
        var container = encoder.singleValueContainer()
        // Each shape.
        switch self {
        // A switch.
        case .bool(let value): try container.encode(value)
        // A number.
        case .number(let value): try container.encode(value)
        // Text.
        case .text(let value): try container.encode(value)
        // Texts.
        case .list(let value): try container.encode(value)
        }
    }
}

/// The app's settings in a file the user can keep, read and bring to another Mac (APP-05).
///
/// Readable JSON. Passwords, keys and tokens aren't in it, because they're only in the Keychain, and neither
/// are the switches that let the app change other programs' files or open a port.
public struct SettingsBackup: Codable, Equatable, Sendable {
    /// Why a file can't be used.
    public enum Problem: Error, Equatable {
        /// It isn't one of ours, or it's damaged.
        case notABackup
        /// It was made by a newer version of the app.
        case tooNew
    }

    /// Says what the file is.
    static let format = "BetterNotchOut settings"
    /// The newest shape of the file this version understands.
    static let newestVersion = 1
    /// The largest file that's read.
    static let largest = 16 * 1024 * 1024

    /// What the file is; always `format`.
    var format = Self.format
    /// The shape of the file.
    var formatVersion = Self.newestVersion
    /// The app's version that wrote it.
    public var appVersion: String
    /// The version of the settings themselves, for migrations.
    public var schemaVersion: Int
    /// When it was made.
    public var created: Date
    /// The settings that differ from the standard, by name.
    public var settings: [String: StoredValue]
    /// Files the user made or arranged, by their path in the app's folder.
    public var files: [String: Data]

    /// Collects the settings and files as they are now.
    /// - Parameters:
    ///   - places: Where they are.
    ///   - defaults: The settings.
    ///   - appVersion: The app's version.
    ///   - now: The time.
    public init(of places: AppPlaces, defaults: UserDefaults, appVersion: String, now: Date = Date()) {
        // Everything stored in the app's own domain, without what other domains add.
        let stored = defaults.persistentDomain(forName: places.defaultsDomain) ?? [:]
        // Ours, and only values we know how to write.
        settings = stored.filter { AppTraces.isCopied($0.key) }.compactMapValues { StoredValue($0) }
        // For migrations.
        schemaVersion = stored[SettingsStore.schemaVersionKey] as? Int ?? 0
        // Which version.
        self.appVersion = appVersion
        // To the second.
        created = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded())
        // The files that hold something the user made.
        files = AppTraces.files.filter { $0.kind == .choice }.reduce(into: [:]) { result, trace in
            // Those that are there.
            result[trace.path] = try? Data(contentsOf: places.support.appendingPathComponent(trace.path))
        }
    }

    /// The file's content.
    public func encoded() throws -> Data {
        // Readable, and in the same order every time.
        let encoder = JSONEncoder()
        // One setting per line.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Dates people can read.
        encoder.dateEncodingStrategy = .iso8601
        // All of it.
        return try encoder.encode(self)
    }

    /// Reads a file.
    /// - Parameter data: Its content.
    public init(reading data: Data) throws {
        // What every version of the file has.
        struct Header: Decodable {
            // What the file is.
            var format: String
            // Its shape.
            var formatVersion: Int
        }
        // Nobody has settings this large.
        guard data.count <= Self.largest else { throw Problem.notABackup }
        // As it was written.
        let decoder = JSONDecoder()
        // Dates people can read.
        decoder.dateDecodingStrategy = .iso8601
        // One of ours.
        guard let header = try? decoder.decode(Header.self, from: data), header.format == Self.format else {
            // Something else.
            throw Problem.notABackup
        }
        // From a version that knows more than this one.
        guard header.formatVersion <= Self.newestVersion else { throw Problem.tooNew }
        // The rest.
        guard var backup = try? decoder.decode(SettingsBackup.self, from: data) else { throw Problem.notABackup }
        // A file can be edited. Only what a backup may hold is taken, whatever else is in it.
        backup.settings = backup.settings.filter { AppTraces.isCopied($0.key) }
        // The same goes for files: exactly the known paths, so none can lead somewhere else.
        let known = Set(AppTraces.files.filter { $0.kind == .choice }.map(\.path))
        // Without the rest.
        backup.files = backup.files.filter { known.contains($0.key) }
        // Ready.
        self = backup
    }

    /// Puts the settings and files back in place of the current ones. What a backup never holds stays as it
    /// is. Features have to be stopped first and started afterwards: they read some of it only then.
    /// - Parameters:
    ///   - places: Where they go.
    ///   - defaults: The settings.
    public func restore(to places: AppPlaces, defaults: UserDefaults) throws {
        // What's set now.
        let current = defaults.persistentDomain(forName: places.defaultsDomain) ?? [:]
        // Back to the standard, unless the backup says something else.
        for name in current.keys where AppTraces.isCopied(name) && settings[name] == nil {
            // The standard.
            defaults.removeObject(forKey: name)
        }
        // The backup's.
        for (name, value) in settings { defaults.set(value.object, forKey: name) }
        // Which migrations these settings still need.
        defaults.set(schemaVersion, forKey: SettingsStore.schemaVersionKey)
        // The files.
        for trace in AppTraces.files where trace.kind == .choice {
            // Its place.
            let url = places.support.appendingPathComponent(trace.path)
            // Not in the backup: there was none.
            guard let data = files[trace.path] else {
                // As it was then.
                try? FileManager.default.removeItem(at: url)
                // The next one.
                continue
            }
            // The feature's folder.
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // All at once.
            try data.write(to: url, options: .atomic)
        }
    }

    /// A name for the file, with the day.
    public var suggestedFileName: String {
        // The day, the same way everywhere.
        "BetterNotchOut Settings \(created.formatted(.iso8601.year().month().day())).json"
    }
}
