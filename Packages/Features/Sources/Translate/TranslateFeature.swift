// NotchKit provides the Feature protocol and context.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// A translate tab (HOME-10): on-device translation with Apple's Translation framework, from a
/// language it detects into one the user picks (remembered). Off by default. Needs macOS 15; on
/// macOS 14 the tab says so. Nothing leaves the Mac: macOS downloads the languages once and
/// translates locally.
@MainActor
final class TranslateFeature: Feature {
    /// Stable key; also names its on/off setting `feature.translate.enabled`.
    static let id: FeatureID = "translate"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Translate", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Translates text on this Mac, without sending it anywhere. Needs macOS 15.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "translate"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the tab shows.
    let model: TranslateModel

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
        // The model remembers the target in the same settings.
        self.model = TranslateModel(settings: context.settings)
    }

    /// Adds the tab; the language list and translations wait until the tab shows.
    func start() async throws {
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Translate", bundle: .texts), systemImage: "character.bubble",
                order: 64, preferredHeight: 150
            ) { [model] in
                // The translator, or why it isn't available.
                TranslateTabView(model: model)
            })
    }

    /// Removes the tab and forgets the text.
    func stop() async {
        // Everything start() registered.
        context.resources.releaseAll()
        // The text and its translation don't outlive the feature.
        model.clear()
        // The language list is fetched again next time.
        model.languages = []
    }
}
