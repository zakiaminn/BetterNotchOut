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
/// started from its Settings switch, adds an island tab, a header button and a status item beside
/// the notch, observes a notification through the ledger, and leaves nothing behind when switched
/// off. Off by default.
@MainActor
final class SampleFeature: Feature {
    /// Stable key; also names its on/off setting `feature.sample.enabled`.
    static let id: FeatureID = "sample"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Sample", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Adds a demo tab, button and status badge that count app switches.", bundle: .texts)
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
            IslandTab(
                id: "sample", title: String(localized: "Sample", bundle: .texts), systemImage: "sparkles",
                preferredHeight: 110
            ) { [model] in
                // The tab's view reads the shared model.
                SampleTabView(model: model)
            })
        // A header button that resets the count; the user adds it in Settings → Tabs.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "sample.reset", title: String(localized: "Reset Sample Count", bundle: .texts),
                systemImage: "arrow.counterclockwise", activeSystemImage: nil, isActive: { _ in false },
                action: { [weak self] _ in
                    // Back to zero.
                    self?.model.appSwitches = 0
                    // And the badge.
                    self?.updateBadge()
                }))
        // The count beside the notch.
        context.showStatus(badgeItem())
        // Count app activations; the ledger removes the observer on stop.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in
            // One more switch.
            self?.model.appSwitches += 1
            // Show it beside the notch.
            self?.updateBadge()
        }
        // Note the start in the feature's log.
        context.logger.info("sample feature started")
    }

    /// The status item showing the count.
    private func badgeItem() -> IslandStatusItem {
        // A sparkle and the count on the right of the notch.
        IslandStatusItem(
            id: "sample.count", systemImage: "sparkles", badge: "\(model.appSwitches)", side: .trailing,
            accessibilityLabel: String(localized: "App switches: \(model.appSwitches)", bundle: .texts))
    }

    /// Replaces the status item with the current count.
    private func updateBadge() {
        // Same ID, new badge.
        context.updateStatus(badgeItem())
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
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Centered text.
    var body: some View {
        // A small column.
        VStack(spacing: 6) {
            // The headline.
            Text("Hello from a feature", bundle: .texts)
                // Body size, semibold.
                .font(theme.font(.body).weight(.semibold))
            // The counter.
            Text("App switches since enabled: \(model.appSwitches)", bundle: .texts)
                // Caption size.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Digits don't jiggle.
                .monospacedDigit()
        }
    }
}
