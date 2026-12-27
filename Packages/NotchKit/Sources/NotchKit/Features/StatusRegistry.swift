// NotchUI provides RGBAColor.
import NotchUI
// Observation provides the @Observable macro.
import Observation

/// Which side of the notch a status item sits on (CORE-10).
public enum StatusSide: String, Sendable, CaseIterable {
    /// Left of the notch.
    case leading
    /// Right of the notch.
    case trailing
}

/// A small indicator beside the closed island: a Focus symbol, a camera-in-use dot, an unread
/// badge, activity rings (CORE-10). Features post them; the island shows the most important one on
/// each side.
public struct IslandStatusItem: Identifiable, Equatable, Sendable {
    /// Stable key, unique across features.
    public let id: String
    /// SF Symbol name; nil draws a plain dot.
    public var systemImage: String?
    /// The tint; nil uses the island's primary color.
    public var tint: RGBAColor?
    /// A short count or word shown after the symbol (an unread count); nil for none.
    public var badge: String?
    /// Which side of the notch.
    public var side: StatusSide
    /// Higher wins when several items want the same side.
    public var priority: Int
    /// What VoiceOver reads.
    public var accessibilityLabel: String

    /// Creates a status item.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - systemImage: SF Symbol name, or nil for a dot.
    ///   - tint: The tint, or nil for the primary color.
    ///   - badge: A short count or word.
    ///   - side: Which side of the notch.
    ///   - priority: Higher wins.
    ///   - accessibilityLabel: What VoiceOver reads.
    public init(
        id: String,
        systemImage: String? = nil,
        tint: RGBAColor? = nil,
        badge: String? = nil,
        side: StatusSide = .trailing,
        priority: Int = 0,
        accessibilityLabel: String
    ) {
        // Store the key.
        self.id = id
        // Store the symbol.
        self.systemImage = systemImage
        // Store the tint.
        self.tint = tint
        // Store the badge.
        self.badge = badge
        // Store the side.
        self.side = side
        // Store the priority.
        self.priority = priority
        // Store the label.
        self.accessibilityLabel = accessibilityLabel
    }
}

/// The status items currently posted, shared by every display (CORE-10).
@MainActor
@Observable
public final class StatusRegistry {
    /// Every posted item.
    public private(set) var items: [IslandStatusItem] = []
    /// Whether the island is on the lock screen, where the icons and their counts aren't shown.
    public internal(set) var isLocked = false

    /// Creates an empty registry.
    public init() {}

    /// Posts an item, or updates the one with the same ID.
    /// - Parameter item: The item.
    public func set(_ item: IslandStatusItem) {
        // Update in place when it exists.
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            // Only write real changes, so views don't redraw for nothing.
            if items[index] != item { items[index] = item }
        } else {
            // Add new items.
            items.append(item)
        }
    }

    /// Removes an item by ID; unknown IDs are ignored.
    /// - Parameter id: The item to remove.
    public func remove(id: String) {
        // Filter it out.
        items.removeAll { $0.id == id }
    }

    /// The item shown on one side: the highest priority, then the earliest posted.
    /// - Parameter side: Which side.
    public func shown(on side: StatusSide) -> IslandStatusItem? {
        // Not on the lock screen.
        guard !isLocked else { return nil }
        // Items on that side.
        let candidates = items.filter { $0.side == side }
        // Walk them keeping the best so far, so the first of equal priorities stays.
        return candidates.reduce(nil) { best, item in
            // Replace only when strictly higher.
            guard let best else { return item }
            // Keep the earlier one on ties.
            return item.priority > best.priority ? item : best
        }
    }

    /// What the closed island shows, left then right. Its wings are as wide as these need.
    public var shownItems: [IslandStatusItem] {
        // The most important one of each side that has any.
        StatusSide.allCases.compactMap { shown(on: $0) }
    }

    /// Whether anything is posted that may be shown; the closed island grows wings only then.
    public var hasItems: Bool {
        // Any item counts, except on the lock screen.
        !items.isEmpty && !isLocked
    }
}
