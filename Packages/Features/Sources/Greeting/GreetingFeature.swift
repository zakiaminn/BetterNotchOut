// Foundation provides the user's languages.
import Foundation
// NotchKit provides the feature protocol and popups.
import NotchKit
// SwiftUI provides the settings row.
import SwiftUI

/// Says hello in a few languages when the app starts (CORE-13).
///
/// One popup, once per start. Nothing runs before or after it.
@MainActor
final class GreetingFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "greeting"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// Name in Settings.
    static var displayName: String {
        // Localized in this module.
        String(localized: "Greeting", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized in this module.
        String(localized: "Says hello in a few languages when BetterNotchOut starts.", bundle: .texts)
    }
    /// How many languages one greeting has.
    static let count = 5

    /// The running feature, for the button on its page.
    private(set) static weak var running: GreetingFeature?

    /// The services the registry gave us.
    private let context: FeatureContext

    /// Creates the feature.
    /// - Parameter context: The feature's services.
    init(context: FeatureContext) {
        // Kept.
        self.context = context
    }

    /// Says hello.
    func start() async throws {
        // The page's button uses it.
        Self.running = self
        // Right away.
        greet()
        // Note it.
        context.logger.info("greeting started")
    }

    /// There's nothing to stop but the popup, which ends by itself.
    func stop() async {
        // Nothing for the page's button.
        Self.running = nil
        // Whatever there is.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("greeting stopped")
    }

    /// Shows the greeting.
    func greet() {
        // Chance.
        var generator = SystemRandomNumberGenerator()
        // The user's language first.
        let words = GreetingWords.sequence(for: Locale.preferredLanguages, count: Self.count, using: &generator)
        // Hanging under the notch.
        let card = IslandPopupCard(size: GreetingView.size) { AnyView(GreetingView(words: words)) }
        // As long as the words take.
        context.showPopup(
            IslandPopup(
                systemImage: "hand.wave.fill", title: words[0].text, duration: GreetingView.duration(of: words.count),
                card: card))
    }

    /// The page: the switch and a button to see it.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "hand.wave",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Now.
                SettingsRow(
                    id: "play", title: String(localized: "See it now", bundle: .texts),
                    keywords: ["preview", "hello", "play"]
                ) {
                    // A row with a button.
                    LabeledContent {
                        // Only while it's on.
                        Button {
                            running?.greet()
                        } label: {
                            Text("Play", bundle: .texts)
                        }
                        // Nothing to play.
                        .disabled(!context.isEnabled)
                    } label: {
                        // What it does.
                        Text("See it now", bundle: .texts)
                    }
                },
            ])
    }
}
