// Foundation provides FileManager and JSON coding.
import Foundation

/// How a file got onto the shelf.
enum ShelfSource: String, Codable, Sendable {
    /// Dragged onto the island.
    case dropped
    /// Picked in the open panel.
    case browsed
    /// Appeared in a watched folder.
    case folder
    /// A new screenshot.
    case screenshot
    /// Arrived by AirDrop.
    case airDrop
    /// Arrived by LocalSend.
    case localSend
    /// Made by a shelf tool (converted, compressed, zipped…).
    case made
}

/// One file on the shelf: a copy in the app's own folder, never the original (FILE-01).
struct ShelfItem: Codable, Sendable, Identifiable, Equatable, Hashable {
    /// Stable identity.
    var id: UUID
    /// The file's name.
    var name: String
    /// The copy's path relative to the shelf folder ("<uuid>/<name>").
    var relativePath: String
    /// Where the original was, for "Show Original" (nil for received and made files).
    var originalPath: String?
    /// When it was added.
    var addedAt: Date
    /// How it got here.
    var source: ShelfSource
}

/// The shelf's files and their index. Copies live in their own folder under Application Support;
/// removing or clearing deletes only those copies, never anything outside that folder.
actor ShelfStore {
    /// Errors adding files.
    enum StoreError: Error, Equatable {
        /// The path would leave the shelf folder.
        case outsideShelf
    }

    /// The shelf folder (never changes, so readable from anywhere).
    nonisolated let root: URL
    /// The items, oldest first.
    private(set) var items: [ShelfItem] = []
    /// Whether the index was read.
    private var isLoaded = false

    /// The default folder: Application Support/BetterNotchOut/Shelf.
    static var defaultRoot: URL? {
        // Application Support.
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        // Ours.
        return support.appending(path: "BetterNotchOut/Shelf", directoryHint: .isDirectory)
    }

    /// Creates a store; nothing is read or written until first use.
    /// - Parameter root: The shelf folder (a temporary one in tests).
    init(root: URL) {
        // Standardized, so containment checks compare like with like.
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// The index file.
    private var indexURL: URL {
        // Next to the copies.
        root.appending(path: "index.json")
    }

    /// Reads the index (once) and drops entries whose copies are gone.
    /// - Returns: The items, oldest first.
    @discardableResult
    func load() -> [ShelfItem] {
        // Once.
        guard !isLoaded else { return items }
        // Loaded now.
        isLoaded = true
        // Read.
        guard let data = try? Data(contentsOf: indexURL),
            let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data)
        else { return items }
        // Only items whose copy still exists.
        items = decoded.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
        // Done.
        return items
    }

    /// The copy's location (needs only the root, so it's readable from anywhere).
    /// - Parameter item: The item.
    nonisolated func url(for item: ShelfItem) -> URL {
        // Under the root.
        root.appending(path: item.relativePath)
    }

    /// Copies files onto the shelf. Folders are copied whole (APFS clones when on the same disk).
    /// - Parameters:
    ///   - urls: The originals; never changed.
    ///   - source: How they came.
    /// - Returns: The new items.
    @discardableResult
    func add(_ urls: [URL], source: ShelfSource) throws -> [ShelfItem] {
        // The index first.
        load()
        // The new items.
        var added: [ShelfItem] = []
        // Each file.
        for url in urls {
            // A folder of its own, so equal names never clash.
            let folder = try newFolder()
            // The copy's location.
            let destination = folder.appending(path: url.lastPathComponent)
            // Copy (the original stays where it is).
            try FileManager.default.copyItem(at: url, to: destination)
            // Record it.
            let item = ShelfItem(
                id: UUID(), name: url.lastPathComponent, relativePath: relativePath(of: destination),
                originalPath: source == .airDrop || source == .localSend ? nil : url.path, addedAt: Date(),
                source: source)
            // Keep it.
            added.append(item)
        }
        // Append.
        items += added
        // Save.
        try save()
        // Done.
        return added
    }

    /// Moves a file that's already inside the shelf folder (a tool's output, a received file) onto
    /// the shelf.
    /// - Parameters:
    ///   - url: The file, inside `root`.
    ///   - source: How it came.
    @discardableResult
    func adopt(_ url: URL, source: ShelfSource) throws -> ShelfItem {
        // Only files inside the shelf folder.
        guard Self.isInside(url, root: root) else { throw StoreError.outsideShelf }
        // The index first.
        load()
        // Record it.
        let item = ShelfItem(
            id: UUID(), name: url.lastPathComponent, relativePath: relativePath(of: url), originalPath: nil,
            addedAt: Date(), source: source)
        // Append.
        items.append(item)
        // Save.
        try save()
        // Done.
        return item
    }

    /// A new empty folder inside the shelf folder, for a copy or a tool's output.
    func newFolder() throws -> URL {
        // A unique name.
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        // Make it (and the root on first use).
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Done.
        return folder
    }

    /// Removes items and deletes their copies.
    /// - Parameter ids: The items.
    func remove(_ ids: Set<UUID>) throws {
        // The index first.
        load()
        // Each item to remove.
        for item in items where ids.contains(item.id) {
            // Delete its copy and folder.
            deleteCopy(of: item)
        }
        // Drop them.
        items.removeAll { ids.contains($0.id) }
        // Save.
        try save()
    }

    /// Removes every item and deletes every copy. Originals are never touched.
    func clear() throws {
        // The index first.
        load()
        // Each item.
        for item in items {
            // Delete its copy.
            deleteCopy(of: item)
        }
        // None left.
        items = []
        // Save.
        try save()
    }

    /// Deletes an item's copy and its folder, but only inside the shelf folder.
    /// - Parameter item: The item.
    private func deleteCopy(of item: ShelfItem) {
        // The copy.
        let copy = url(for: item)
        // Its own folder ("<uuid>/").
        let folder = copy.deletingLastPathComponent()
        // Never outside the root, and never the root itself.
        guard Self.isInside(folder, root: root) else { return }
        // Delete the folder with the copy.
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes the index.
    private func save() throws {
        // Make the root on first use.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Encode.
        let data = try JSONEncoder().encode(items)
        // Write atomically.
        try data.write(to: indexURL, options: .atomic)
    }

    /// A path relative to the root.
    /// - Parameter url: A file inside the root.
    private func relativePath(of url: URL) -> String {
        // The resolved path.
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        // Strip the root and the slash.
        return String(path.dropFirst(root.path.count + 1))
    }

    /// Whether `url` is strictly inside `root` (not the root itself), after resolving `..` and
    /// symbolic links.
    /// - Parameters:
    ///   - url: The path to check.
    ///   - root: The folder.
    static func isInside(_ url: URL, root: URL) -> Bool {
        // Resolved path.
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        // Resolved root with a trailing slash, so "/Shelf2" doesn't count as inside "/Shelf".
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        // Strictly inside.
        return path.hasPrefix(prefix) && path.count > prefix.count
    }
}
