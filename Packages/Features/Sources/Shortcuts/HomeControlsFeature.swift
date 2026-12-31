// NotchKit provides the Feature protocol and Home cards.
import NotchKit
// SwiftUI provides the card's view.
import SwiftUI

/// A Home card of buttons for the user's HomeKit scenes and accessories (HOME-03). Off by default.
///
/// macOS gives apps no HomeKit access, so each button runs one of the user's own shortcuts
/// (which can control the home); the user picks them in Settings and gives each a symbol and a
/// label. Nothing runs until a button is clicked.
@MainActor
final class HomeControlsFeature: Feature {
    /// Stable key; also names its on/off setting `feature.homecontrols.enabled`.
    static let id: FeatureID = "homecontrols"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Home Controls", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A Home card of buttons that run your scene and accessory shortcuts.", bundle: .texts)
    }

    /// The card's ID.
    static let cardID = "homecontrols.card"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Runs the shortcuts.
    private let runner: any ShortcutsRunning
    /// The run feedback, made on start.
    private(set) var runs: ShortcutRuns?

    /// Stores the context and uses the system's `shortcuts` command.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The shared runner.
        self.init(context: context, runner: SystemShortcutsRunner.shared)
    }

    /// Stores the context and a runner; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - runner: Runs the shortcuts (a fake in tests).
    init(context: FeatureContext, runner: any ShortcutsRunning) {
        // Keep the context.
        self.context = context
        // Keep the runner.
        self.runner = runner
    }

    /// Offers the card to Home.
    func start() async throws {
        // Runs go through the ledger, so stop() cancels them.
        let runs = ShortcutRuns(
            runner: runner,
            startTask: { [resources = context.resources] operation in
                // Owned by the ledger.
                resources.task(operation)
            }, logger: context.logger)
        // Keep it.
        self.runs = runs
        // The card, removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Home Controls", bundle: .texts), systemImage: "house",
                order: 70, defaultSpan: .wide
            ) { [settings = context.settings] _ in
                // The buttons, read from the saved list each time the card draws.
                HomeControlsCardView(
                    controls: HomeControlsStore.decode(settings[HomeControlsSettings.controls]), runs: runs)
            })
    }

    /// Removes the card and stops any run still going.
    func stop() async {
        // The card and every run.
        context.resources.releaseAll()
        // Forget the feedback.
        runs?.reset()
        // Made again on the next start.
        runs = nil
    }
}
