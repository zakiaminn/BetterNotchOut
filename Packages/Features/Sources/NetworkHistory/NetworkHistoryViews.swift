// NotchKit provides reading texts.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the views.
import SwiftUI

/// The log, for the views.
@MainActor
@Observable
final class NetworkHistoryModel {
    /// The history as last counted.
    var log = TrafficLog()
}

/// The Data tab: today, this month and this year by kind of connection, over the last two weeks as
/// bars (SYS-02).
struct NetworkHistoryTab: View {
    /// How many days the bars show.
    static let shownDays = 14

    /// The history.
    let model: NetworkHistoryModel
    /// Counts again.
    let onUpdate: @MainActor () async -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The totals over the bars.
    var body: some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 10) {
            // The totals.
            NetworkTotals(log: model.log)
            // The last days.
            bars
        }
        // As every tab.
        .islandTabLayout()
        // Up to date while open.
        .whileVisible(every: .seconds(5)) { await onUpdate() }
    }

    /// A bar per day.
    private var bars: some View {
        // The days.
        let days = model.log.recent(Self.shownDays, until: Date(), calendar: .current)
        // The tallest one.
        let most = max(days.map(\.traffic.all.all).max() ?? 0, 1)
        // Side by side.
        return HStack(alignment: .bottom, spacing: 5) {
            // Each day.
            ForEach(days, id: \.date) { day in
                // The bar over its weekday.
                VStack(spacing: 3) {
                    // As tall as its share.
                    RoundedRectangle(cornerRadius: 2).fill(theme.accent)
                        // Never invisible.
                        .frame(height: max(2, 50 * Double(day.traffic.all.all) / Double(most)))
                    // Its weekday's letter.
                    Text(day.date, format: .dateTime.weekday(.narrow))
                        // Small and dim.
                        .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                }
                // Equal widths, standing on the same line.
                .frame(maxWidth: .infinity, maxHeight: 68, alignment: .bottom)
                // The amount, on hover and for VoiceOver.
                .help(ReadingText.data(day.traffic.all.all))
                // One thing.
                .accessibilityElement(children: .ignore)
                // The day.
                .accessibilityLabel(Text(day.date, format: .dateTime.month().day()))
                // Its amount.
                .accessibilityValue(Text(ReadingText.data(day.traffic.all.all)))
            }
        }
    }
}

/// The Home card: today, this month and this year, by kind of connection where that fits.
struct NetworkHistoryCard: View {
    /// The history.
    let model: NetworkHistoryModel
    /// The card's size.
    let span: HomeCardSpan

    /// The table, or a line for each span.
    var body: some View {
        // The table needs three columns and two rows.
        if span.columns > 2, span.rows > 1 {
            // All of it.
            NetworkTotals(log: model.log)
        } else {
            // Under each other.
            VStack(spacing: 3) {
                // Each span.
                ForEach(NetworkTotals.spans, id: \.0) { title, component in
                    // Everything that went over any connection.
                    let totals = model.log.total(of: component, containing: Date(), calendar: .current).all
                    // Both directions, or their sum where only that fits.
                    IslandValueRow(
                        title, value: span.columns > 1 ? NetworkTotals.text(for: totals) : ReadingText.data(totals.all))
                }
            }
        }
    }
}

/// Today, this month and this year, by kind of connection.
struct NetworkTotals: View {
    /// The history.
    let log: TrafficLog
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The spans and their names.
    static var spans: [(String, Calendar.Component)] {
        // From short to long.
        [
            (String(localized: "Today", bundle: .module), .day),
            (String(localized: "This month", bundle: .module), .month),
            (String(localized: "This year", bundle: .module), .year),
        ]
    }

    /// A small table.
    var body: some View {
        // Aligned in columns.
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            // The headings.
            GridRow {
                // Above the spans.
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                // Wi-Fi.
                Text("Wi-Fi", bundle: .module)
                // A cable.
                Text("Ethernet", bundle: .module)
            }
            // Dim.
            .foregroundStyle(theme.secondary)
            // Each span.
            ForEach(Self.spans, id: \.0) { title, span in
                // Its traffic.
                let traffic = log.total(of: span, containing: Date(), calendar: .current)
                // One line.
                GridRow {
                    // Its name.
                    Text(title).foregroundStyle(theme.secondary)
                    // Over Wi-Fi.
                    Text(Self.text(for: traffic.wifi)).frame(maxWidth: .infinity, alignment: .leading)
                    // Over a cable.
                    Text(Self.text(for: traffic.ethernet)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        // Digits that don't jiggle.
        .monospacedDigit()
        // One line each.
        .lineLimit(1)
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
    }

    /// Both directions as text.
    /// - Parameter totals: The bytes.
    static func text(for totals: TrafficTotals) -> String {
        // Nothing gets a dash.
        totals.all == 0 ? "–" : "↓ \(ReadingText.data(totals.received))  ↑ \(ReadingText.data(totals.sent))"
    }
}
