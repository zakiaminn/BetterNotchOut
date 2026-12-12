// Foundation provides JSON parsing and files.
import Foundation

/// One Focus mode the user has set up.
struct FocusMode: Identifiable, Equatable, Sendable {
    /// The mode's identifier, e.g. "com.apple.donotdisturb.mode.default".
    let id: String
    /// Its name, e.g. "Do Not Disturb".
    let name: String
    /// Its SF Symbol, e.g. "moon.fill".
    let symbol: String
    /// Its tint's system color name, e.g. "systemIndigoColor", if set.
    let tint: String?
}

/// What the Focus database says: every mode and which one is on.
struct FocusSnapshot: Equatable, Sendable {
    /// Every mode, sorted by name.
    var modes: [FocusMode] = []
    /// The identifier of the mode that's on, or nil when none is.
    var activeID: String?

    /// The mode that's on, if it's in the list.
    var active: FocusMode? {
        // Look it up.
        modes.first { $0.id == activeID }
    }
}

/// Reads the Focus database (`~/Library/DoNotDisturb/DB`), which needs Full Disk Access.
///
/// Two JSON files matter: `ModeConfigurations.json` lists the modes and `Assertions.json` holds
/// the mode turned on by hand or by a Shortcut. A mode that a schedule turns on may not appear
/// in `Assertions.json`, so the active mode can be missed in that case. Parsing is lenient:
/// anything unexpected reads as "no modes" or "none on", never a crash.
enum FocusStore {
    /// The file listing the modes.
    static let modesFile = "ModeConfigurations.json"
    /// The file recording the active mode.
    static let assertionsFile = "Assertions.json"

    /// Reads both files from a folder (any thread).
    /// - Parameter directory: The database folder.
    static func read(from directory: URL) -> FocusSnapshot {
        // The modes.
        let modes = (try? Data(contentsOf: directory.appendingPathComponent(modesFile))).map(parseModes) ?? []
        // The active one.
        let active = (try? Data(contentsOf: directory.appendingPathComponent(assertionsFile))).flatMap(parseActive)
        // Together.
        return FocusSnapshot(modes: modes, activeID: active)
    }

    /// Parses `ModeConfigurations.json` into modes sorted by name.
    /// - Parameter data: The file's bytes.
    static func parseModes(_ data: Data) -> [FocusMode] {
        // The top-level object.
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let records = root["data"] as? [[String: Any]]
        else { return [] }
        // Every mode in every record.
        var modes: [String: FocusMode] = [:]
        // Each record.
        for record in records {
            // Its configurations by identifier.
            guard let configurations = record["modeConfigurations"] as? [String: Any] else { continue }
            // Each configuration.
            for (key, value) in configurations {
                // The mode's description inside it.
                guard let configuration = value as? [String: Any], let mode = configuration["mode"] as? [String: Any]
                else { continue }
                // Its identifier (the key when missing).
                let id = mode["modeIdentifier"] as? String ?? key
                // Its name; a mode without one is skipped.
                guard let name = mode["name"] as? String, !name.isEmpty else { continue }
                // Its symbol, with a plain default.
                let symbol = mode["symbolImageName"] as? String ?? "moon.fill"
                // Keep it.
                modes[id] = FocusMode(id: id, name: name, symbol: symbol, tint: mode["tintColorName"] as? String)
            }
        }
        // By name.
        return modes.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Parses `Assertions.json` for the active mode's identifier.
    /// - Parameter data: The file's bytes.
    static func parseActive(_ data: Data) -> String? {
        // The top-level object.
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let records = root["data"] as? [[String: Any]]
        else { return nil }
        // The newest assertion wins.
        var newest: (id: String, start: Double)?
        // Each record.
        for record in records {
            // Its assertions.
            guard let assertions = record["storeAssertionRecords"] as? [[String: Any]] else { continue }
            // Each assertion.
            for assertion in assertions {
                // The mode it turned on.
                guard let details = assertion["assertionDetails"] as? [String: Any],
                    let id = details["assertionDetailsModeIdentifier"] as? String
                else { continue }
                // When it started (0 when missing).
                let start = (assertion["assertionStartDateTimestamp"] as? NSNumber)?.doubleValue ?? 0
                // Keep the newest.
                if newest == nil || start >= (newest?.start ?? 0) { newest = (id, start) }
            }
        }
        // Its identifier.
        return newest?.id
    }
}

/// Which of the user's Shortcuts turns each mode on, and which turns Focus off.
///
/// Stored as lines "<mode id>\t<shortcut name>", with the mode id "off" for the off shortcut.
struct FocusShortcutMap: Equatable, Sendable {
    /// The key used for the off shortcut.
    static let offKey = "off"
    /// Mode id (or "off") → shortcut name.
    private(set) var names: [String: String] = [:]

    /// Creates an empty map.
    init() {}

    /// Reads stored lines; malformed lines are skipped.
    /// - Parameter lines: The stored lines.
    init(lines: [String]) {
        // Each line.
        for line in lines {
            // Split once at the tab.
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            // Both halves present.
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
            // Keep it.
            names[parts[0]] = parts[1]
        }
    }

    /// The lines to store, sorted so the setting doesn't churn.
    var lines: [String] {
        // "<key>\t<name>" per entry.
        names.map { "\($0.key)\t\($0.value)" }.sorted()
    }

    /// The shortcut for a mode (or `offKey`), if any.
    /// - Parameter key: The mode id or `offKey`.
    subscript(key: String) -> String? {
        // Read.
        get { names[key] }
        // Write; nil or empty removes it.
        set {
            // Empty means none.
            if let newValue, !newValue.isEmpty { names[key] = newValue } else { names[key] = nil }
        }
    }
}
