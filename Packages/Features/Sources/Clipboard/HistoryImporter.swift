// Foundation provides FileManager and URL.
import Foundation
// GRDB reads the other apps' SQLite files.
import GRDB

/// Another clipboard manager whose history can be imported (CLIP-03).
enum ImportSource: String, Sendable, CaseIterable, Identifiable {
    /// Maccy (open source; Core Data / SwiftData store).
    case maccy
    /// Alfred's clipboard history.
    case alfred

    /// Stable identity for lists.
    var id: String {
        // The raw value.
        rawValue
    }

    /// The app's name.
    var displayName: String {
        // Proper names aren't translated.
        switch self {
        // Maccy.
        case .maccy: return "Maccy"
        // Alfred.
        case .alfred: return "Alfred"
        }
    }

    /// Where the app keeps its history, most likely first.
    /// - Parameter home: The user's home folder.
    func candidatePaths(home: URL) -> [URL] {
        // Per app.
        switch self {
        // Maccy: sandboxed builds use their container; older builds used Application Support.
        case .maccy:
            // Both places.
            return [
                home.appending(
                    path: "Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy/Storage.sqlite"),
                home.appending(path: "Library/Application Support/Maccy/Storage.sqlite"),
            ]
        // Alfred: one place.
        case .alfred:
            // The clipboard database.
            return [home.appending(path: "Library/Application Support/Alfred/Databases/clipboard.alfdb")]
        }
    }

    /// The first history file that exists, or nil when the app's history isn't on this Mac.
    /// - Parameter home: The user's home folder.
    func existingPath(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        // First existing candidate.
        candidatePaths(home: home).first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Reads another clipboard manager's history without touching it (CLIP-03).
///
/// The database (and its WAL files) is copied to a temporary folder and the copy is opened
/// read-only, so the other app's files are never written, locked or migrated.
enum HistoryImporter {
    /// Import failures.
    enum ImportError: Error, Equatable {
        /// The file isn't the expected kind of database.
        case unrecognizedFormat
    }

    /// Reads every importable clip from a history database.
    /// - Parameters:
    ///   - source: Which app wrote it.
    ///   - url: The database file.
    ///   - policy: Privacy rules applied to imported clips too.
    static func read(_ source: ImportSource, at url: URL, policy: ClipboardPrivacyPolicy) throws -> [ClipCapture] {
        // A private temporary folder.
        let temp = FileManager.default.temporaryDirectory.appending(path: "bno-import-\(UUID().uuidString)")
        // Make it.
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        // Remove it afterwards whatever happens.
        defer { try? FileManager.default.removeItem(at: temp) }
        // The copy's path.
        let copy = temp.appending(path: url.lastPathComponent)
        // Copy the database and any WAL companions.
        for suffix in ["", "-wal", "-shm"] {
            // The companion's path.
            let companion = URL(fileURLWithPath: url.path + suffix)
            // Copy it when it exists.
            if FileManager.default.fileExists(atPath: companion.path) {
                // Into the temporary folder.
                try FileManager.default.copyItem(at: companion, to: URL(fileURLWithPath: copy.path + suffix))
            }
        }
        // Read-only configuration.
        var configuration = Configuration()
        // Never write.
        configuration.readonly = true
        // Open the copy.
        let queue = try DatabaseQueue(path: copy.path, configuration: configuration)
        // Read per format.
        let clips = try queue.read { db in
            // Dispatch.
            switch source {
            // Maccy.
            case .maccy: return try readMaccy(db)
            // Alfred (its image files sit next to the original, not the copy).
            case .alfred: return try readAlfred(db, dataFolder: URL(fileURLWithPath: url.path + ".data"))
            }
        }
        // Apply the privacy rules to what came over.
        return clips.filter { clip in
            // The clip's types.
            let types = Set(clip.representations.map(\.type))
            // Keep only what would have been kept live.
            return policy.skipReason(types: types, sourceBundleID: clip.sourceBundleID) == nil
        }
    }

    /// Reads Maccy's store: `ZHISTORYITEM` rows with their `ZHISTORYITEMCONTENT` rows.
    /// - Parameter db: The open database.
    static func readMaccy(_ db: Database) throws -> [ClipCapture] {
        // Both tables must exist.
        guard try db.tableExists("ZHISTORYITEM"), try db.tableExists("ZHISTORYITEMCONTENT") else {
            // Not a Maccy store.
            throw ImportError.unrecognizedFormat
        }
        // Columns present (the model gained some over time).
        let itemColumns = Set(try db.columns(in: "ZHISTORYITEM").map { $0.name.uppercased() })
        // Date column: last copied when present.
        let dateColumn = itemColumns.contains("ZLASTCOPIEDAT") ? "ZLASTCOPIEDAT" : "ZFIRSTCOPIEDAT"
        // Application column, when present.
        let appColumn = itemColumns.contains("ZAPPLICATION") ? "ZAPPLICATION" : "NULL"
        // Items.
        let items = try Row.fetchAll(
            db, sql: "SELECT Z_PK, \(dateColumn) AS date, \(appColumn) AS app FROM ZHISTORYITEM")
        // Contents grouped by item.
        var contents: [Int64: [ClipRepresentation]] = [:]
        // Every content row.
        for row in try Row.fetchAll(db, sql: "SELECT ZITEM, ZTYPE, ZVALUE FROM ZHISTORYITEMCONTENT ORDER BY Z_PK") {
            // Owner.
            guard let item: Int64 = row["ZITEM"], let type: String = row["ZTYPE"], let data: Data = row["ZVALUE"]
            else { continue }
            // Only types we store, and not oversized.
            guard ClipTypes.stored.contains(type), data.count <= ClipTypes.maxRepresentationBytes else { continue }
            // Maccy keeps one item per row group; file lists repeat the type, so number them.
            let index = contents[item, default: []].filter { $0.type == type }.count
            // Append.
            contents[item, default: []].append(ClipRepresentation(item: index, type: type, data: data))
        }
        // Build captures.
        return items.compactMap { row in
            // Primary key.
            guard let key: Int64 = row["Z_PK"], let representations = contents[key], !representations.isEmpty else {
                return nil
            }
            // Core Data stores dates as seconds since 2001.
            let seconds: Double = row["date"] ?? 0
            // The capture.
            return ClipCapture(
                representations: representations, sourceBundleID: row["app"],
                date: Date(timeIntervalSinceReferenceDate: seconds))
        }
    }

    /// Reads Alfred's clipboard table: text (type 0), images (1) and files (2).
    /// - Parameters:
    ///   - db: The open database.
    ///   - dataFolder: Where Alfred keeps image files.
    static func readAlfred(_ db: Database, dataFolder: URL) throws -> [ClipCapture] {
        // The table must exist.
        guard try db.tableExists("clipboard") else { throw ImportError.unrecognizedFormat }
        // Every row.
        return try Row.fetchAll(db, sql: "SELECT item, ts, apppath, dataType FROM clipboard").compactMap { row in
            // The text or file name.
            guard let item: String = row["item"], !item.isEmpty else { return nil }
            // Timestamp; Alfred's are seconds since 2001, but accept Unix time too.
            let ts: Double = row["ts"] ?? 0
            // Large values are Unix seconds.
            let date = ts > 1_200_000_000 ? Date(timeIntervalSince1970: ts) : Date(timeIntervalSinceReferenceDate: ts)
            // The source app's bundle ID, from its path, when it's still installed.
            let source = (row["apppath"] as String?).flatMap { Bundle(path: $0)?.bundleIdentifier }
            // Per data type.
            let representations: [ClipRepresentation]
            // Switch on the type.
            switch (row["dataType"] as Int?) ?? 0 {
            // Files: one path per line.
            case 2:
                // One file-url representation per path.
                representations = item.split(separator: "\n").enumerated().map { index, path in
                    // file:// URL string.
                    ClipRepresentation(
                        item: index, type: ClipTypes.fileURL,
                        data: Data(URL(fileURLWithPath: String(path)).absoluteString.utf8))
                }
            // Images: the file sits in the data folder.
            case 1:
                // Its path (names only; never follow a path out of the folder).
                let file = dataFolder.appending(path: (item as NSString).lastPathComponent)
                // Read it, if it's there.
                guard let data = try? Data(contentsOf: file), data.count <= ClipTypes.maxRepresentationBytes else {
                    return nil
                }
                // Alfred saves TIFF or PNG.
                let type = file.pathExtension.lowercased() == "png" ? ClipTypes.png : ClipTypes.tiff
                // One representation.
                representations = [ClipRepresentation(item: 0, type: type, data: data)]
            // Text.
            default:
                // Plain text.
                representations = [ClipRepresentation(item: 0, type: ClipTypes.plainText, data: Data(item.utf8))]
            }
            // The capture.
            return ClipCapture(representations: representations, sourceBundleID: source, date: date)
        }
    }
}
