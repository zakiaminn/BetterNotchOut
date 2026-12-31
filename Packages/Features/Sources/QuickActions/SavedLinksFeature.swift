// NotchKit provides the Feature protocol and Home cards.
import NotchKit
// SwiftUI provides the card's view.
import SwiftUI

/// A Home card listing the user's saved links, opened in the browser on click (HOME-07). Off by
/// default. Nothing is fetched for the links: no favicons, no previews, no network at all.
@MainActor
final class SavedLinksFeature: Feature {
    /// Stable key; also names its on/off setting `feature.savedlinks.enabled`.
    static let id: FeatureID = "savedlinks"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Saved Links", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A Home card of your favorite links, one click from the notch.", bundle: .texts)
    }

    /// The card's ID.
    static let cardID = "savedlinks.card"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Opens the links.
    private let launcher: any QuickLaunching

    /// Stores the context and opens through `NSWorkspace`.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real launcher.
        self.init(context: context, launcher: WorkspaceLauncher())
    }

    /// Stores the context and a launcher; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - launcher: Opens the links (a recorder in tests).
    init(context: FeatureContext, launcher: any QuickLaunching) {
        // Keep the context.
        self.context = context
        // Keep the launcher.
        self.launcher = launcher
    }

    /// Offers the card to Home.
    func start() async throws {
        // The card, removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Saved Links", bundle: .texts), systemImage: "link",
                order: 85, defaultSpan: .large
            ) { [weak self, settings = context.settings] _ in
                // The links, read from the saved list each time the card draws.
                SavedLinksCardView(links: JSONList.decode(SavedLink.self, from: settings[SavedLinksSettings.links])) {
                    // Open the clicked one.
                    self?.open($0)
                }
            })
        // The same links in the palette, on knocks and in the launcher.
        context.addCommands { [weak self, settings = context.settings] in
            // As they are now.
            JSONList.decode(SavedLink.self, from: settings[SavedLinksSettings.links]).map { link in
                // Opens in the browser.
                IslandCommand(
                    id: "savedlinks.\(link.id.uuidString)", title: link.displayTitle, subtitle: link.address,
                    systemImage: "link", section: .links
                ) { self?.open(link) }
            }
        }
    }

    /// Removes the card.
    func stop() async {
        // Everything start() registered.
        context.resources.releaseAll()
    }

    /// Opens a link in the browser; signals when it can't.
    /// - Parameter link: The clicked link.
    func open(_ link: SavedLink) {
        // Open it, when it's a web address.
        let opened = link.url.map { launcher.open(.url($0)) } ?? false
        // Opened: nothing more to do.
        guard !opened else { return }
        // Let the user know.
        launcher.signalFailure()
        // Logged without the address, which is the user's own text.
        context.logger.notice("saved link couldn't open")
    }
}
