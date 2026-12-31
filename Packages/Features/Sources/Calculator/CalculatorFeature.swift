// NotchKit provides the Feature protocol and context.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// A calculator tab (HOME-08): sums with the usual precedence, pocket-calculator percentages,
/// functions, a live result while typing and a history that Return adds to. Off by default. Costs
/// nothing while the island is closed: it works only when the user types.
@MainActor
final class CalculatorFeature: Feature {
    /// Stable key; also names its on/off setting `feature.calculator.enabled`.
    static let id: FeatureID = "calculator"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Calculator", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A calculator tab with percentages, functions and a history.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "calculator"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the tab shows.
    let model: CalculatorModel

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
        // The model reads and writes the same settings.
        self.model = CalculatorModel(settings: context.settings)
    }

    /// Loads the history and adds the tab.
    func start() async throws {
        // The saved history (and with it `ans`).
        model.reloadHistory()
        // Settings → Calculator can clear the history while the tab is open.
        context.onSettingChange(CalculatorSettings.history) { [weak self] _ in
            // Read it again.
            self?.model.reloadHistory()
        }
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Calculator", bundle: .texts),
                systemImage: "plus.forwardslash.minus", order: 60, preferredHeight: 170
            ) { [model] in
                // The field and history.
                CalculatorTabView(model: model)
            })
    }

    /// Removes the tab and the history subscription.
    func stop() async {
        // Everything start() registered.
        context.resources.releaseAll()
        // An unfinished sum doesn't survive switching off.
        model.input = ""
    }
}
