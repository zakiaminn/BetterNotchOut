// Foundation provides UUID.
import Foundation
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides AnyView.
import SwiftUI

/// A card's size on the Home grid, counted in grid cells (HOME-01).
public struct HomeCardSpan: Hashable, Sendable, Codable, CustomStringConvertible {
    /// How many columns the card covers, at least 1.
    public var columns: Int
    /// How many rows the card covers, at least 1.
    public var rows: Int

    /// Creates a span; values below 1 become 1.
    /// - Parameters:
    ///   - columns: Columns covered.
    ///   - rows: Rows covered.
    public init(columns: Int, rows: Int) {
        // A card always covers at least one column.
        self.columns = max(1, columns)
        // And at least one row.
        self.rows = max(1, rows)
    }

    /// One cell.
    public static let small = HomeCardSpan(columns: 1, rows: 1)
    /// Two columns, one row.
    public static let wide = HomeCardSpan(columns: 2, rows: 1)
    /// One column, two rows.
    public static let tall = HomeCardSpan(columns: 1, rows: 2)
    /// Two columns, two rows.
    public static let large = HomeCardSpan(columns: 2, rows: 2)

    /// "2×1", for logs and menus.
    public var description: String {
        // Columns first, like the grid reads.
        "\(columns)×\(rows)"
    }

    /// This span kept between a smallest and a largest span, one dimension at a time.
    /// - Parameters:
    ///   - minimum: The smallest allowed span.
    ///   - maximum: The largest allowed span.
    public func clamped(minimum: HomeCardSpan, maximum: HomeCardSpan) -> HomeCardSpan {
        // Each dimension on its own, so a wide-only card can still grow taller.
        HomeCardSpan(
            columns: min(max(columns, minimum.columns), max(maximum.columns, minimum.columns)),
            rows: min(max(rows, minimum.rows), max(maximum.rows, minimum.rows)))
    }
}

/// One card that a running feature offers to the Home tab (HOME-01, HOME-02).
///
/// Cards are registered through `FeatureContext.addHomeCard(_:)`, so a card exists only while its
/// feature is on. The Home tab decides where it sits and how big it is; the user can drag, resize
/// and hide it.
public struct HomeCard: Identifiable {
    /// Stable key, unique across features (prefix it with the feature ID). Saved in the layout.
    public let id: String
    /// The card's name in Settings and its context menu.
    public let title: String
    /// SF Symbol for Settings.
    public let systemImage: String
    /// Where a card without a saved place goes; lower comes first.
    public let order: Int
    /// Whether the card is on Home until the user removes it. Cards that aren't wait in Settings →
    /// Home until the user adds them.
    public let showsByDefault: Bool
    /// The size a new card starts at.
    public let defaultSpan: HomeCardSpan
    /// The smallest size the user can resize it to.
    public let minimumSpan: HomeCardSpan
    /// The largest size the user can resize it to.
    public let maximumSpan: HomeCardSpan
    /// Builds the card's content for its current size. Called only while Home is visible.
    public let content: @MainActor (HomeCardSpan) -> AnyView

    /// Creates a card.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Name in Settings and menus.
    ///   - systemImage: SF Symbol.
    ///   - order: Default position; lower first.
    ///   - showsByDefault: Whether it's on Home until removed.
    ///   - defaultSpan: Starting size.
    ///   - minimumSpan: Smallest size.
    ///   - maximumSpan: Largest size.
    ///   - content: Builds the content for a size.
    public init(
        id: String,
        title: String,
        systemImage: String,
        order: Int = 100,
        showsByDefault: Bool = true,
        defaultSpan: HomeCardSpan = .wide,
        minimumSpan: HomeCardSpan = .small,
        maximumSpan: HomeCardSpan = HomeCardSpan(columns: 4, rows: 3),
        content: @escaping @MainActor (HomeCardSpan) -> some View
    ) {
        // Store the key.
        self.id = id
        // Store the name.
        self.title = title
        // Store the icon.
        self.systemImage = systemImage
        // Store the position.
        self.order = order
        // Store the default visibility.
        self.showsByDefault = showsByDefault
        // The starting size always respects the card's own limits.
        self.defaultSpan = defaultSpan.clamped(minimum: minimumSpan, maximum: maximumSpan)
        // Store the smallest size.
        self.minimumSpan = minimumSpan
        // Store the largest size.
        self.maximumSpan = maximumSpan
        // Erase the view type so cards from different features fit in one grid.
        self.content = { span in AnyView(content(span)) }
    }
}

/// The cards running features offer to the Home tab, shared by every display (HOME-02).
///
/// It lives in the core so features from any milestone (Now Playing, Focus Sounds, Batteries…) can
/// add cards without depending on the Home feature.
@MainActor
@Observable
public final class HomeCardRegistry {
    /// Registered cards, sorted by order then title.
    public private(set) var cards: [HomeCard] = []

    /// Handlers to run after the list of cards changes, by subscription ID.
    @ObservationIgnored private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates an empty registry.
    public init() {}

    /// The card with an ID, if registered.
    /// - Parameter id: The card's key.
    public func card(id: String) -> HomeCard? {
        // Linear search; there are a couple of dozen cards at most.
        cards.first { $0.id == id }
    }

    /// Adds a card, replacing any card with the same ID.
    /// - Parameter card: The card to add.
    public func add(_ card: HomeCard) {
        // Drop an older card with the same ID.
        cards.removeAll { $0.id == card.id }
        // Add the new one.
        cards.append(card)
        // Keep a stable order.
        cards.sort { ($0.order, $0.title) < ($1.order, $1.title) }
        // Tell subscribers.
        notifyChange()
    }

    /// Removes a card by ID; unknown IDs are ignored.
    /// - Parameter id: The card to remove.
    public func remove(id: String) {
        // Nothing to do for unknown cards.
        guard cards.contains(where: { $0.id == id }) else { return }
        // Filter it out.
        cards.removeAll { $0.id == id }
        // Tell subscribers.
        notifyChange()
    }

    /// Calls `handler` after cards are added or removed.
    /// - Parameter handler: Runs on the main actor.
    /// - Returns: A subscription; keep it and call `cancel()`.
    public func onChange(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A unique ID for this subscription.
        let id = UUID()
        // Store the handler.
        handlers[id] = handler
        // The subscription removes exactly this handler.
        return ChangeSubscription { [weak self] in
            // Remove the handler if the registry is still alive.
            self?.handlers[id] = nil
        }
    }

    /// Runs every change handler.
    private func notifyChange() {
        // Each handler re-reads what it needs.
        for handler in handlers.values {
            // Run it.
            handler()
        }
    }
}
