// NotchKit provides the Feature protocol and context.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// A quick search tab (HOME-09): type a query and press Return to search the default engine, or
/// start with a keyword ("yt cats") for another one. Comes with nine engines; more can be added
/// in Settings. Off by default, and nothing is sent anywhere until Return opens the search in the
/// browser.
@MainActor
final class QuickSearchFeature: Feature {
    /// Stable key; also names its on/off setting `feature.quicksearch.enabled`.
    static let id: FeatureID = "quicksearch"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Quick Search", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "A search field that opens Google, YouTube, GitHub or your own engines by keyword.",
            bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "quicksearch"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the tab shows.
    let model: QuickSearchModel

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
        // The model reads the engines from the same settings.
        self.model = QuickSearchModel(settings: context.settings)
    }

    /// Adds the tab.
    func start() async throws {
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Search", bundle: .texts), systemImage: "magnifyingglass",
                order: 62, preferredHeight: 104
            ) { [model] in
                // The field and engines.
                QuickSearchTabView(model: model)
            })
    }

    /// Removes the tab.
    func stop() async {
        // Everything start() registered.
        context.resources.releaseAll()
        // A half-typed query doesn't survive switching off.
        model.input = ""
    }
}
