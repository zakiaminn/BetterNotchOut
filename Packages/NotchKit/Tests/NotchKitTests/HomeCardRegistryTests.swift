// Foundation provides UserDefaults.
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
// SwiftUI provides Text for the test cards.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The Home card registry and the context method features add cards through (HOME-02).
@MainActor
@Suite("Home cards")
struct HomeCardRegistryTests {
    /// A card with an ID and an order, and plain text content.
    /// - Parameters:
    ///   - id: The card's key.
    ///   - order: Its default position.
    func card(_ id: String, order: Int = 100) -> HomeCard {
        // A small card that just names itself.
        HomeCard(id: id, title: id, systemImage: "square", order: order) { _ in Text(id) }
    }

    /// Cards sort by order, replace same-ID cards and go away on remove.
    @Test func addsSortsReplacesAndRemoves() {
        // An empty registry.
        let registry = HomeCardRegistry()
        // Count change notifications.
        var changes = 0
        // Subscribe.
        let subscription = registry.onChange { changes += 1 }
        // Two cards, added out of order.
        registry.add(card("b", order: 20))
        // The earlier one.
        registry.add(card("a", order: 10))
        // Sorted by order.
        #expect(registry.cards.map(\.id) == ["a", "b"])
        // Re-adding "a" replaces it instead of duplicating.
        registry.add(card("a", order: 30))
        // Still two, now "b" first.
        #expect(registry.cards.map(\.id) == ["b", "a"])
        // Removing works.
        registry.remove(id: "b")
        // Only "a" is left.
        #expect(registry.cards.map(\.id) == ["a"])
        // Removing an unknown card changes nothing and doesn't notify.
        registry.remove(id: "zzz")
        // Four real changes were announced.
        #expect(changes == 4)
        // Clean up.
        subscription.cancel()
    }

    /// Spans clamp each dimension to the card's limits and never drop below one cell.
    @Test func spansClamp() {
        // Zero becomes one.
        #expect(HomeCardSpan(columns: 0, rows: -2) == .small)
        // Too big is cut to the maximum.
        #expect(HomeCardSpan(columns: 9, rows: 9).clamped(minimum: .small, maximum: .large) == .large)
        // Too small is raised to the minimum.
        #expect(HomeCardSpan.small.clamped(minimum: .wide, maximum: .large) == .wide)
        // A card's starting size respects its limits.
        let wideOnly = HomeCard(
            id: "w", title: "w", systemImage: "square", defaultSpan: .small, minimumSpan: .wide, maximumSpan: .wide
        ) { _ in Text("w") }
        // Raised to the minimum.
        #expect(wideOnly.defaultSpan == .wide)
    }

    /// A card added through a feature's context disappears when the feature releases its resources.
    @Test func contextCardsGoAwayOnRelease() {
        // Settings of its own, in memory only.
        let defaults = MemoryDefaults()
        // The shared registry.
        let registry = HomeCardRegistry()
        // A context wired to it.
        let context = FeatureContext(
            featureID: "test.home", settings: SettingsStore(defaults: defaults), permissions: PermissionsCenter(),
            tabs: TabRegistry(), homeCards: registry)
        // Offer a card.
        context.addHomeCard(card("test.home.card"))
        // It's registered.
        #expect(registry.card(id: "test.home.card") != nil)
        // The ledger holds one registration.
        #expect(context.resources.count(of: .registration) == 1)
        // Stopping releases everything.
        context.resources.releaseAll()
        // The card is gone.
        #expect(registry.cards.isEmpty)
    }
}
