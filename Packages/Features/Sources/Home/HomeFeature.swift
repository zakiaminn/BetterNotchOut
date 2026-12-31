// NotchKit provides the Feature protocol and the card registry.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// The Home tab: a grid of cards from every running feature, arranged by the user (HOME-01,
/// HOME-02). On by default; with no cards it explains where they come from. Costs nothing while
/// the island is closed: the grid is built only while the tab shows.
@MainActor
final class HomeFeature: Feature {
    /// Stable key; also names its on/off setting `feature.home.enabled`.
    static let id: FeatureID = "home"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Home", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A grid of cards from your other features that you can drag and resize.", bundle: .texts)
    }
    /// Home is the island's first tab on a fresh install.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The services the registry gave us.
    private let context: FeatureContext

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds the Home tab.
    func start() async throws {
        // The registry and settings, captured for the tab's view.
        let registry = context.homeCards
        // Typed preferences.
        let settings = context.settings
        // The tab, first in the bar; removed automatically on stop.
        context.addTab(
            IslandTab(
                id: "home", title: String(localized: "Home", bundle: .texts), systemImage: "rectangle.3.group",
                order: 0, preferredHeight: 210
            ) {
                // The grid reads the registry and the saved layout.
                HomeGridView(registry: registry, settings: settings)
            })
    }

    /// Removes the tab.
    func stop() async {
        // Everything start() registered.
        context.resources.releaseAll()
    }
}
