// NotchUI provides the island's shape.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The picture of a month or a year: an island that hangs from the top edge and has all the numbers in it.
struct YearCard: View {
    /// The picture's size in points; twice that in pixels, which suits most places for pictures.
    static let size = CGSize(width: 540, height: 675)

    /// The numbers.
    let summary: YearSummary
    /// The most used apps; empty when the user wants to keep them out.
    let apps: [YearApp]
    /// What the period is called.
    let title: String

    /// The island and the app's name.
    var body: some View {
        // The numbers, six at most.
        let facts = YearFact.all(for: summary.totals).prefix(6)
        // On a colored ground.
        ZStack(alignment: .top) {
            // The ground.
            ShareBackdrop()
            // The island.
            VStack(alignment: .leading, spacing: 24) {
                // Whose period.
                VStack(alignment: .leading, spacing: 2) {
                    // Small.
                    Text("My time at the Mac", bundle: .module).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    // Large.
                    Text(verbatim: title).font(.system(size: 50, weight: .bold, design: .rounded))
                        // Long months get smaller.
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                // Two in a row.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2), spacing: 16)
                {
                    // Each number.
                    ForEach(facts) { YearFactTile(fact: $0, isLarge: true) }
                }
                // The year at a glance.
                if summary.period.isYear { YearBars(summary: summary, height: 84).foregroundStyle(.white) }
                // The apps.
                if !apps.isEmpty { appList }
            }
            // Below the edge.
            .padding(.top, 34).padding(.horizontal, 38).padding(.bottom, 40)
            // White on black.
            .foregroundStyle(.white)
            // As long as its contents, like the real one.
            .frame(width: 480)
            // The island's own shape.
            .background { IslandShape(topCornerRadius: 18, bottomCornerRadius: 44).fill(.black) }
            // Where it's from.
            VStack {
                // Down.
                Spacer()
                // A name, not translated.
                Text(verbatim: "BetterNotchOut").font(.system(size: 17, weight: .semibold, design: .rounded))
                    // On the ground.
                    .foregroundStyle(.white).padding(.bottom, 26)
            }
        }
    }

    /// The most used apps, one below the other.
    private var appList: some View {
        // Lines with a time at the end.
        VStack(spacing: 7) {
            // Each app.
            ForEach(apps) { app in
                // Name and time.
                HStack {
                    // Whole names if possible.
                    Text(verbatim: app.name).lineLimit(1)
                    // Apart.
                    Spacer()
                    // How long.
                    Text(verbatim: YearFact.time(app.seconds)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
                }
                // Readable on a phone.
                .font(.system(size: 17, weight: .medium))
            }
        }
    }
}

/// A symbol, a number and its name.
struct YearFactTile: View {
    /// The number.
    let fact: YearFact
    /// In the picture it's larger than on the island.
    var isLarge = false
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The number above its name.
    var body: some View {
        // Beside a symbol.
        HStack(spacing: isLarge ? 12 : 8) {
            // What it is.
            Image(systemName: fact.systemImage).font(.system(size: isLarge ? 21 : 14 * theme.layoutScale))
                // Lined up.
                .frame(width: isLarge ? 30 : 20)
                // Quiet in the picture, in the user's color on the island.
                .foregroundStyle(isLarge ? .white.opacity(0.6) : theme.accent)
            // Two lines.
            VStack(alignment: .leading, spacing: 1) {
                // How much.
                Text(verbatim: fact.value).font(isLarge ? .system(size: 24, weight: .semibold) : theme.font(.body))
                    // Digits in columns.
                    .monospacedDigit().fontWeight(.semibold)
                // Of what.
                Text(verbatim: fact.title).font(isLarge ? .system(size: 14) : theme.font(.caption))
                    // Quieter.
                    .foregroundStyle(isLarge ? .white.opacity(0.6) : theme.secondary)
            }
            // One line each.
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        // Read as one.
        .accessibilityElement(children: .combine)
    }
}

/// A bar for each month of a year.
struct YearBars: View {
    /// The year.
    let summary: YearSummary
    /// The tallest bar.
    let height: CGFloat

    /// What a month's bar stands for: time in apps, or keys when Screen Time never ran.
    /// - Parameters:
    ///   - totals: The month's sums.
    ///   - byTime: Whether there's time in apps.
    static func value(_ totals: YearTotals, byTime: Bool) -> Double {
        // One of the two.
        byTime ? totals.appSeconds : Double(totals.keystrokes)
    }

    /// The bars, with nothing where nothing was counted.
    var body: some View {
        // Which numbers.
        let byTime = summary.totals.appSeconds > 0
        // The tallest.
        let most = max(summary.months.values.map { Self.value($0, byTime: byTime) }.max() ?? 0, 1)
        // Side by side, on one line.
        HStack(alignment: .bottom, spacing: 8) {
            // Some calendars have thirteen months.
            ForEach(1...max(12, summary.months.keys.max() ?? 12), id: \.self) { month in
                // This month's share of the tallest.
                let share = summary.months[month].map { Self.value($0, byTime: byTime) / most } ?? 0
                // A bar, or a line for nothing.
                RoundedRectangle(cornerRadius: 4).opacity(share > 0 ? 1 : 0.25).frame(height: max(4, height * share))
            }
        }
        // All of them have the same room.
        .frame(height: height, alignment: .bottom)
        // The numbers above say it better.
        .accessibilityHidden(true)
    }
}
