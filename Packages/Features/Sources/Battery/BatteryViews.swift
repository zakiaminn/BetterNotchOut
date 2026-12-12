// NotchKit provides the card's size.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides battery readings.
import SystemBridge

/// The Home card: the level, the time left, and as many details as fit (BAT-01).
struct BatteryCard: View {
    /// What to show.
    let model: BatteryModel
    /// The card's size.
    let span: HomeCardSpan
    /// Reads again.
    let onUpdate: @MainActor () async -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The battery, or why there's none.
    var body: some View {
        // In one place.
        Group {
            // This Mac has one.
            if let battery = model.battery {
                // Everything that's reported.
                let rows = BatteryText.rows(battery)
                // Side by side when there's room, else under each other.
                let layout =
                    span.columns > 1
                    ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                // The level and the details.
                layout {
                    // The level.
                    summary(battery)
                    // The details, as many as fit.
                    if span != .small {
                        // Under each other.
                        VStack(spacing: 3) {
                            // Three per row of card height, less what the level above them takes.
                            ForEach(rows.prefix(span.rows * 3 - (span.columns > 1 ? 0 : 2)), id: \.title) {
                                IslandValueRow($0.title, value: $0.value)
                            }
                        }
                    }
                }
            } else {
                // A desktop Mac.
                IslandNote(Text("This Mac has no battery.", bundle: .module))
            }
        }
        // Power and temperature move even when the level doesn't.
        .whileVisible(every: .seconds(10)) { await onUpdate() }
    }

    /// The level in big digits, with the state and the time under it.
    /// - Parameter battery: The reading.
    private func summary(_ battery: BatteryDetails) -> some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 2) {
            // Symbol and level.
            HStack(spacing: 6) {
                // The battery.
                Image(systemName: BatteryText.symbol(battery))
                // The level.
                Text(ReadingText.percent(Double(battery.percent) / 100)).monospacedDigit()
            }
            // Big.
            .font(theme.font(.header)).foregroundStyle(theme.primary)
            // What it's doing.
            Text(BatteryText.state(battery)).font(theme.font(.caption)).foregroundStyle(theme.secondary)
            // For how long.
            if let time = BatteryText.time(battery) {
                // Small.
                Text(time).font(theme.font(.caption)).foregroundStyle(theme.secondary)
            }
        }
        // One line each.
        .lineLimit(1)
        // Read together.
        .accessibilityElement(children: .combine)
    }
}
