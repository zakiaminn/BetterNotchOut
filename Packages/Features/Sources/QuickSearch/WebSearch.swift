// Foundation provides URL.
import Foundation
// NotchKit provides the settings.
import NotchKit

/// A web search for other features (the palette, text actions), with the engines and keywords the
/// user set up in Quick Search. Works whether or not Quick Search is turned on.
package struct WebSearch: Equatable, Sendable {
    /// The engine's name.
    package let engine: String
    /// What it searches for, without the keyword.
    package let query: String
    /// The page with the results.
    package let url: URL
    /// Whether a keyword picked the engine, as in "yt cats".
    package let usedKeyword: Bool

    /// Plans a search, or gives nil when there's nothing to search for.
    /// - Parameters:
    ///   - text: What the user typed or selected.
    ///   - settings: Where the engines live.
    ///   - allowsKeyword: Whether a first word like "yt" may pick the engine.
    @MainActor package init?(_ text: String, settings: SettingsStore, allowsKeyword: Bool = true) {
        // The same rules as the Quick Search tab.
        let model = QuickSearchModel(settings: settings)
        // Something to look for.
        guard let fallback = model.defaultEngine else { return nil }
        // With or without keywords.
        let plan =
            allowsKeyword
            ? SearchEngines.plan(for: text, engines: model.engines, defaultEngine: fallback)
            : SearchPlan(
                engine: fallback, query: text.trimmingCharacters(in: .whitespacesAndNewlines), usedKeyword: false)
        // A query that makes a page.
        guard let plan, let url = SearchEngines.url(for: plan.query, template: plan.engine.template) else {
            return nil
        }
        // Its engine.
        engine = plan.engine.name
        // Its query.
        query = plan.query
        // Its page.
        self.url = url
        // How it was picked.
        usedKeyword = plan.usedKeyword
    }
}
