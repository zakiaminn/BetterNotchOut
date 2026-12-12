// NotchKit provides the helper's notice and reading texts.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Charge Limit tab: the level, what it's doing, and the limit's few choices.
struct ChargeLimitTab: View {
    /// What to show.
    let model: ChargeLimitModel
    /// The choices.
    let settings: SettingsStore
    /// Reads the battery and the helper for as long as the tab is open.
    let follow: @MainActor () async -> Void
    /// Charges to 100 % once.
    let chargeFully: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The level on top, the choices below.
    var body: some View {
        // One of two.
        Group {
            // Desktop Macs have nothing to limit.
            if model.wasRead, model.battery == nil {
                // Said.
                IslandNote(Text("This Mac has no battery.", bundle: .module))
            } else {
                // Under each other.
                VStack(alignment: .leading, spacing: 9) {
                    // The level and the switch.
                    header
                    // Only while there's a limit.
                    if let wish = model.wish {
                        // Where it stops.
                        limit(wish)
                        // What else.
                        options
                    }
                    // What's in the way.
                    notices
                }
            }
        }
        // As every tab.
        .islandTabLayout()
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Up to date while it's open.
        .task { await follow() }
    }

    /// The level, what it's doing, and the switch.
    private var header: some View {
        // Side by side.
        HStack(spacing: 10) {
            // Limited or not.
            Image(systemName: model.wish == nil ? "battery.100percent" : "battery.75percent")
            // The level, with digits that don't jiggle.
            Text(verbatim: "\(model.battery?.percent ?? 0)%").font(theme.font(.header)).monospacedDigit()
            // What it's doing.
            Text(model.state).foregroundStyle(theme.secondary).lineLimit(1)
            // Apart.
            Spacer()
            // The switch.
            Toggle(
                String(localized: "Limit charging", bundle: .module), isOn: settings.binding(ChargeLimitSettings.isOn)
            )
            // Small.
            .toggleStyle(.switch).controlSize(.mini)
        }
    }

    /// Where charging stops.
    /// - Parameter wish: What the user wants.
    private func limit(_ wish: ChargeWish) -> some View {
        // Side by side.
        HStack(spacing: 8) {
            // What it is.
            Text("Stop at", bundle: .module).foregroundStyle(theme.secondary)
            // The slider.
            Slider(value: settings.binding(ChargeLimitSettings.percent), in: ChargeLimitSettings.range, step: 5)
                // Small.
                .controlSize(.small)
                // For VoiceOver.
                .accessibilityLabel(Text("Stop at", bundle: .module))
            // The value, with digits that don't jiggle.
            Text(verbatim: "\(wish.percent)%").monospacedDigit().frame(width: 36, alignment: .trailing)
        }
    }

    /// Drifting, running down and topping up.
    private var options: some View {
        // Side by side.
        HStack(spacing: 14) {
            // Drifting.
            Toggle(
                String(localized: "Drift before recharging", bundle: .module),
                isOn: settings.binding(ChargeLimitSettings.sails))
            // Running down.
            Toggle(
                String(localized: "Run down to it", bundle: .module),
                isOn: settings.binding(ChargeLimitSettings.discharges))
            // Apart.
            Spacer()
            // Before a trip.
            Button(String(localized: "Charge to 100% once", bundle: .module)) { chargeFully() }
                // Only with a limit in place.
                .disabled(model.needsHelper || model.battery?.isPluggedIn == false)
        }
        // Compact.
        .toggleStyle(.checkbox).controlSize(.small)
    }

    /// The missing helper, or why the limit doesn't work.
    @ViewBuilder private var notices: some View {
        // Nothing works without it.
        if model.needsHelper {
            // With its button.
            HelperNotice(controller: model.helper)
        } else if let problem = model.problem {
            // Why.
            IslandNote(Text(HelperController.text(for: problem)))
        }
    }
}
