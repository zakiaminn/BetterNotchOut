// NotchKit provides HomeCardSpan.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The Sales card: a ring toward the daily goal, today's total, the order count and when it was
/// last updated (HOME-06). Tells the feature when it comes on screen and goes, which is what
/// starts and stops refreshing.
struct SalesCardView: View {
    /// What to show.
    let model: SalesModel
    /// The daily goal, in whole units of the shown currency.
    let goal: Double
    /// The locale amounts are written in.
    let locale: Locale
    /// The card's size.
    let span: HomeCardSpan
    /// Told when the card appears (true) and disappears (false).
    let onVisibilityChange: (Bool) -> Void
    /// Refreshes now.
    let onRefresh: () -> Void

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The card's content for its state.
    var body: some View {
        // The content.
        content
            // Fill the card.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // On screen: start refreshing.
            .onAppear { onVisibilityChange(true) }
            // Off screen: stop.
            .onDisappear { onVisibilityChange(false) }
    }

    /// A setup hint, a waiting state, or the numbers.
    @ViewBuilder private var content: some View {
        // No store has a key yet.
        if model.stores.isEmpty {
            // Point to Settings.
            SalesMessage(
                systemImage: "chart.line.uptrend.xyaxis",
                text: String(localized: "Click to add a store's API key in Settings.", bundle: .texts)
            )
            // There, at the first store.
            .opensSettings(at: SalesFeature.settingsPlace("key.stripe"))
        } else if let summary = model.summary {
            // The numbers.
            numbers(summary)
        } else if let error = model.errors.values.first {
            // The first refresh failed.
            SalesMessage(systemImage: "exclamationmark.triangle", text: error)
        } else {
            // The first refresh is running.
            SalesMessage(systemImage: "hourglass", text: String(localized: "Checking today's sales…", bundle: .texts))
        }
    }

    /// The ring beside the total, the goal, the count and the status line; just the ring and the
    /// total on a one-column card.
    /// - Parameter summary: Today's total.
    @ViewBuilder private func numbers(_ summary: SalesSummary) -> some View {
        // The goal in the smallest unit of the shown currency.
        let goalMinor = SalesMoney.minor(fromMajor: goal, currency: summary.currency)
        // How far along.
        let progress = SalesMoney.progress(total: summary.total, goal: goalMinor)
        // The total as money.
        let total = SalesMoney.format(minor: summary.total, currency: summary.currency, locale: locale)
        // One column: stacked and small.
        if span.columns == 1 {
            // Ring over total.
            VStack(spacing: 4) {
                // The ring.
                SalesRing(progress: progress, hasGoal: goalMinor > 0)
                    // Small.
                    .frame(width: 30, height: 30)
                // The total.
                Text(total)
                    // Body size, bold.
                    .font(theme.font(.body).weight(.semibold))
                    // White.
                    .foregroundStyle(theme.primary)
                    // Shrinks rather than truncating.
                    .minimumScaleFactor(0.6)
                    // One line.
                    .lineLimit(1)
            }
            // Centered.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // Ring beside the text.
            HStack(spacing: 10) {
                // The ring.
                SalesRing(progress: progress, hasGoal: goalMinor > 0)
                    // As tall as the text beside it.
                    .frame(width: 40, height: 40)
                // Total, goal and status.
                VStack(alignment: .leading, spacing: 1) {
                    // The total.
                    Text(total)
                        // Header size, bold.
                        .font(theme.font(.header).weight(.bold))
                        // White.
                        .foregroundStyle(theme.primary)
                        // Digits don't jiggle between refreshes.
                        .monospacedDigit()
                        // One line.
                        .lineLimit(1)
                    // "4 orders · goal $500.00".
                    Text(detailLine(summary, goalMinor: goalMinor))
                        // Small.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                        // One line.
                        .lineLimit(1)
                    // An error, else when it was updated.
                    Text(statusLine)
                        // Small.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                        // One line.
                        .lineLimit(1)
                }
                // Push the button right.
                Spacer(minLength: 0)
                // Refresh now.
                Button(action: onRefresh) {
                    // A spinner while refreshing, else the arrow.
                    if model.isRefreshing {
                        // Small spinner.
                        ProgressView().controlSize(.mini)
                    } else {
                        // The arrow.
                        Image(systemName: "arrow.clockwise")
                    }
                }
                // No bezel.
                .buttonStyle(.plain)
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Pinned to the top.
                .frame(maxHeight: .infinity, alignment: .top)
                // Not while refreshing.
                .disabled(model.isRefreshing)
                // VoiceOver and hover name.
                .help(Text("Refresh", bundle: .texts))
            }
        }
    }

    /// "3 orders · goal $500.00", with other currencies noted.
    /// - Parameters:
    ///   - summary: Today's total.
    ///   - goalMinor: The goal in the smallest unit.
    private func detailLine(_ summary: SalesSummary, goalMinor: Int) -> String {
        // "3 orders".
        var parts = [String(localized: "\(summary.orderCount) orders", bundle: .texts)]
        // The goal, when there is one.
        if goalMinor > 0 {
            // "goal $500.00".
            let goal = SalesMoney.format(minor: goalMinor, currency: summary.currency, locale: locale)
            // Add it.
            parts.append(String(localized: "goal \(goal)", bundle: .texts))
        }
        // Orders the total leaves out.
        if summary.otherCurrencyOrders > 0 {
            // "+2 in other currencies".
            parts.append(String(localized: "+\(summary.otherCurrencyOrders) in other currencies", bundle: .texts))
        }
        // Joined with dots.
        return parts.joined(separator: " · ")
    }

    /// The first store error, else "Updated 3:05 PM".
    private var statusLine: String {
        // A store that failed, by name.
        if let (store, error) = model.errors.sorted(by: { $0.key.rawValue < $1.key.rawValue }).first {
            // "Stripe: The API key was refused."
            return String(localized: "\(store.displayName): \(error)", bundle: .texts)
        }
        // When it was last updated.
        guard let updated = model.lastUpdated else { return "" }
        // The time, in the locale's short style.
        let time = updated.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        // "Updated 3:05 PM".
        return String(localized: "Updated \(time)", bundle: .texts)
    }
}

/// A ring that fills toward the daily goal. Static: it never animates at rest.
struct SalesRing: View {
    /// How far along, 0…1.
    let progress: Double
    /// Whether there's a goal to fill toward.
    let hasGoal: Bool

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The track, the filled arc and the percentage.
    var body: some View {
        // Layered.
        ZStack {
            // The empty track.
            Circle()
                // A thin faint ring.
                .stroke(theme.subtle, lineWidth: 4)
            // The filled part, from the top, clockwise.
            Circle()
                // Only as much as reached.
                .trim(from: 0, to: hasGoal ? progress : 0)
                // Round ends, in the level color (green when the goal is met).
                .stroke(theme.levelColor(progress), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                // Start at twelve o'clock.
                .rotationEffect(.degrees(-90))
            // The percentage, or a dash without a goal.
            Text(hasGoal ? progress.formatted(.percent.precision(.fractionLength(0))) : "–")
                // Tiny.
                .font(theme.font(.caption).weight(.semibold))
                // White.
                .foregroundStyle(theme.primary)
                // Shrinks to fit inside.
                .minimumScaleFactor(0.5)
                // One line.
                .lineLimit(1)
                // Inside the ring.
                .padding(5)
        }
        // VoiceOver reads it as one value.
        .accessibilityElement(children: .ignore)
        // "Goal progress".
        .accessibilityLabel(Text("Goal progress", bundle: .texts))
        // "42 percent".
        .accessibilityValue(Text(progress.formatted(.percent.precision(.fractionLength(0)))))
    }
}

/// A centered icon and line of text for setup, waiting and error states.
struct SalesMessage: View {
    /// The SF Symbol.
    let systemImage: String
    /// The text.
    let text: String

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Icon over text, centered.
    var body: some View {
        // Stacked.
        VStack(spacing: 6) {
            // The icon.
            Image(systemName: systemImage)
                // Header size.
                .font(theme.font(.header))
            // The text.
            Text(text)
                // Caption size.
                .font(theme.font(.caption))
                // Centered lines.
                .multilineTextAlignment(.center)
        }
        // Dimmed.
        .foregroundStyle(theme.secondary)
        // Centered in the space.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
