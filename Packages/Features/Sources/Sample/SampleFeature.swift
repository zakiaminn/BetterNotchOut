// AppKit provides NSWorkspace.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// NotchUI provides the island palette and type.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the tab's view.
import SwiftUI

/// A small feature that proves the registry end to end: discovered without being listed,
/// started from its Settings switch, adds an island tab, observes a notification through the
/// ledger, and leaves nothing behind when switched off. Off by default.
@MainActor
final class SampleFeature: Feature {
    /// Stable key; also names its on/off setting `feature.sample.enabled`.
    static let id: FeatureID = "sample"
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Sample", bundle: .module)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Adds a demo tab that counts app switches.", bundle: .module)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the tab shows.
    private let model = SampleModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds the tab and starts counting app switches.
    func start() async throws {
        // Start the count from zero each time the feature is switched on.
        model.appSwitches = 0
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(id: "sample", title: String(localized: "Sample", bundle: .module), systemImage: "sparkles") {
                [model] in
                // The tab's view reads the shared model.
                SampleTabView(model: model)
            })
        // Count app activations; the ledger removes the observer on stop.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter
        ) { [model] in
            // One more switch.
            model.appSwitches += 1
        }
        // Note the start in the feature's log.
        context.logger.info("sample feature started")
    }

    /// Releases everything start() acquired.
    func stop() async {
        // The tab and the observer, newest first.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("sample feature stopped")
    }
}

/// The sample tab's state.
@MainActor
@Observable
final class SampleModel {
    /// App activations seen since the feature started.
    var appSwitches = 0
}

/// The sample tab: a headline and a live counter.
struct SampleTabView: View {
    /// The shared state.
    let model: SampleModel

    /// Centered text.
    var body: some View {
        // A small column.
        VStack(spacing: 6) {
            // The headline.
            Text("Hello from a feature", bundle: .module)
                // Body size, semibold.
                .font(IslandTypography.body.weight(.semibold))
            // The counter.
            Text("App switches since enabled: \(model.appSwitches)", bundle: .module)
                // Caption size.
                .font(IslandTypography.caption)
                // Dimmed.
                .foregroundStyle(IslandPalette.secondary)
                // Digits don't jiggle.
                .monospacedDigit()
        }
    }
}
