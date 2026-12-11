// Foundation provides Date and UUID.
import Foundation

/// A named list of saved clips and snippets (CLIP-09).
struct SavedList: Sendable, Identifiable, Equatable, Hashable, Codable {
    /// Row ID (local only).
    var id: Int64
    /// Stable identity across Macs, for sync.
    var uuid: String
    /// The list's name.
    var name: String
    /// Sort position.
    var position: Int
    /// Last change, for sync conflicts.
    var modifiedAt: Date
}

/// A saved clip or snippet in a list (CLIP-09). Snippets with an abbreviation also expand as
/// they're typed (CLIP-10).
struct SavedItem: Sendable, Identifiable, Equatable, Hashable {
    /// Row ID (local only).
    var id: Int64
    /// Stable identity across Macs, for sync.
    var uuid: String
    /// The list it's in.
    var listID: Int64
    /// An optional title shown instead of the text.
    var title: String?
    /// The text pasted (empty for saved images and files, which point at `clipID`).
    var text: String
    /// What to type to expand it, e.g. ";sig".
    var abbreviation: String?
    /// The history clip it was saved from, for non-text clips.
    var clipID: Int64?
    /// Sort position within the list.
    var position: Int
    /// Last change, for sync conflicts.
    var modifiedAt: Date

    /// What lists and menus show.
    var displayTitle: String {
        // The title when set, else the tidied text.
        if let title, !title.isEmpty { return title }
        // Tidied text.
        return ClipClassifier.tidy(text)
    }
}

/// The saved lists and text items as written to iCloud Drive for sync (CLIP-09).
struct SavedSnapshot: Sendable, Equatable, Codable {
    /// One list.
    struct List: Sendable, Equatable, Codable {
        /// Stable identity.
        var uuid: String
        /// Name.
        var name: String
        /// Sort position.
        var position: Int
        /// Last change.
        var modifiedAt: Date
    }

    /// One text item.
    struct Item: Sendable, Equatable, Codable {
        /// Stable identity.
        var uuid: String
        /// The list's identity.
        var listUUID: String
        /// Optional title.
        var title: String?
        /// The text.
        var text: String
        /// Optional abbreviation.
        var abbreviation: String?
        /// Sort position.
        var position: Int
        /// Last change.
        var modifiedAt: Date
    }

    /// Something deleted, so the deletion reaches the other Macs.
    struct Tombstone: Sendable, Equatable, Codable {
        /// The deleted list's or item's identity.
        var uuid: String
        /// When it was deleted.
        var deletedAt: Date
    }

    /// Format version, for future changes.
    var version = 1
    /// Every list.
    var lists: [List] = []
    /// Every text item.
    var items: [Item] = []
    /// Recent deletions.
    var tombstones: [Tombstone] = []
}
