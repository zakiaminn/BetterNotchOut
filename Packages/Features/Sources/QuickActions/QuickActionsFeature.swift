// NotchKit provides the Feature protocol and Home cards.
import NotchKit
// SwiftUI provides the card's view.
import SwiftUI

/// A Home card of buttons that open links, app URLs, apps or shortcuts (HOME-07). Off by
/// default. The user edits the buttons in Settings; nothing runs until one is clicked.
@MainActor
final class QuickActionsFeature: Feature {
    /// Stable key; also names its on/off setting `feature.quickactions.enabled`.
    static let id: FeatureID = "quickactions"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Quick Actions", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A Home card of buttons that open links, apps and shortcuts.", bundle: .texts)
    }

    /// The card's ID.
    static let cardID = "quickactions.card"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Opens what the buttons point at.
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
    ///   - launcher: Opens what the buttons point at (a recorder in tests).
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
                id: Self.cardID, title: String(localized: "Quick Actions", bundle: .texts), systemImage: "bolt",
                order: 80, defaultSpan: .wide
            ) { [weak self, settings = context.settings] _ in
                // The buttons, read from the saved list each time the card draws.
                QuickActionsCardView(
                    actions: JSONList.decode(QuickAction.self, from: settings[QuickActionsSettings.actions])
                ) {
                    // Open the clicked one.
                    self?.open($0)
                }
            })
        // The same buttons in the palette, on knocks and in the launcher.
        context.addCommands { [weak self, settings = context.settings] in
            // As they are now.
            JSONList.decode(QuickAction.self, from: settings[QuickActionsSettings.actions]).map { action in
                // Does what the button does.
                IslandCommand(
                    id: "quickactions.\(action.id.uuidString)", title: action.displayTitle,
                    subtitle: action.kind.label, systemImage: action.systemImage, section: .links
                ) { self?.open(action) }
            }
        }
    }

    /// Removes the card.
    func stop() async {
        // Everything start() registered.
        context.resources.releaseAll()
    }

    /// Opens what an action points at; signals when it can't.
    /// - Parameter action: The clicked action.
    func open(_ action: QuickAction) {
        // Open it, when it points at something that can be opened.
        let opened = action.launch.map { launcher.open($0) } ?? false
        // Opened: nothing more to do.
        guard !opened else { return }
        // Let the user know.
        launcher.signalFailure()
        // Logged without the target, which is the user's own text.
        context.logger.notice("quick action couldn't open (\(action.kind.rawValue, privacy: .public))")
    }
}
