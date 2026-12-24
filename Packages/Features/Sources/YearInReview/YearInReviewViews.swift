// NotchKit provides settings and app names.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Review tab: a period, its numbers and its picture.
struct YearInReviewTab: View {
    /// The numbers.
    let model: YearModel
    /// Whether apps go into the picture.
    let settings: SettingsStore
    /// Reads fresh numbers.
    let onUpdate: @MainActor () async -> Void
    /// Opens the settings page, where the picture has a preview.
    let openSettings: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The periods above the numbers.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 12) {
            // The controls.
            HStack(spacing: 8) {
                // Each period.
                ForEach(model.summaries, id: \.period) { summary in
                    // Chosen by a click.
                    Button {
                        model.selected = summary.period
                    } label: {
                        // "December 2026".
                        Text(verbatim: summary.period.title(calendar: .current))
                    }
                    // The open one stands out.
                    .buttonStyle(IslandPillButtonStyle(isProminent: summary.period == model.current?.period))
                    // VoiceOver knows too.
                    .accessibilityAddTraits(summary.period == model.current?.period ? .isSelected : [])
                }
                // To the other side.
                Spacer(minLength: 0)
                // Only with something to share.
                if let summary = model.current, !summary.totals.isEmpty {
                    // Straight to the clipboard.
                    Button {
                        YearPictures.picture(of: summary, settings: settings).copy()
                    } label: {
                        // What it does.
                        Text("Copy Image", bundle: .module)
                    }
                    // Like the others.
                    .buttonStyle(IslandPillButtonStyle())
                    // With a preview, to save or share.
                    Button(action: openSettings) { Image(systemName: "square.and.arrow.up") }
                        // Like the others.
                        .buttonStyle(IslandPillButtonStyle())
                        // The symbol alone isn't enough.
                        .accessibilityLabel(Text("Share…", bundle: .module))
                }
            }
            // The numbers.
            if let summary = model.current, !summary.totals.isEmpty {
                // Filled in.
                numbers(summary)
            } else {
                // Nothing yet, and what to do about it.
                IslandNote(
                    Text(
                        "Nothing counted yet. This fills up while Activity, Screen Time, Network History or Song ID is on.",
                        bundle: .module))
            }
        }
        // Like every tab.
        .islandTabLayout()
        // Fresh once a minute while it's open.
        .whileVisible(every: .seconds(60)) { await onUpdate() }
    }

    /// A period's numbers.
    /// - Parameter summary: The period.
    @ViewBuilder private func numbers(_ summary: YearSummary) -> some View {
        // Three in a row, six at most.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 12) {
            // Each number.
            ForEach(YearFact.all(for: summary.totals).prefix(6)) { YearFactTile(fact: $0) }
        }
        // White.
        .foregroundStyle(theme.primary)
        // A year has its months, a month has its favorite apps.
        if summary.period.isYear {
            // Bars.
            YearBars(summary: summary, height: 40).foregroundStyle(theme.accent)
        } else {
            // The first three.
            let apps = YearApp.top(summary.totals, count: 3) { SystemAppDirectory.shared.name(of: $0) }
            // In one line.
            if !apps.isEmpty {
                // "Xcode 40 hr · Safari 12 hr".
                Text(verbatim: apps.map { "\($0.name) \(YearFact.time($0.seconds))" }.joined(separator: " · "))
                    // Quiet.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(1)
            }
        }
    }
}

/// Says that a year is ready.
struct YearReadyCard: View {
    /// The card's size.
    static let size = CGSize(width: 380, height: 58)

    /// The year.
    let title: String
    /// Opens the tab.
    let open: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A line and a button.
    var body: some View {
        // Side by side.
        HStack(spacing: 12) {
            // The words.
            Text("Your \(title) is ready to look at.", bundle: .module)
                // Strong.
                .font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(2)
            // Between them.
            Spacer(minLength: 0)
            // To the tab.
            Button(action: open) { Text("Open", bundle: .module) }
                // Like the others on the island.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
        }
        // Off the edges.
        .padding(.horizontal, 18).padding(.bottom, 6)
        // In the middle of the card.
        .frame(maxHeight: .infinity)
    }
}

/// Makes the pictures from what the user chose.
@MainActor
enum YearPictures {
    /// The view of a period's picture.
    /// - Parameters:
    ///   - summary: The period.
    ///   - settings: Whether apps go into it.
    static func card(of summary: YearSummary, settings: SettingsStore) -> YearCard {
        // Four apps in a month, three in a year, which has bars as well.
        let count = summary.period.isYear ? 3 : 4
        // Only if the user wants them.
        let apps =
            settings[YearSettings.showsApps]
            ? YearApp.top(summary.totals, count: count) { SystemAppDirectory.shared.name(of: $0) } : []
        // The picture.
        return YearCard(summary: summary, apps: apps, title: summary.period.title(calendar: .current))
    }

    /// A period's picture.
    /// - Parameters:
    ///   - summary: The period.
    ///   - settings: Whether apps go into it.
    static func picture(of summary: YearSummary, settings: SettingsStore) -> SharePicture {
        // Named after its period.
        SharePicture(name: "BetterNotchOut \(summary.period.key)") {
            // Drawn when it's needed.
            SharePicture.png(of: card(of: summary, settings: settings), size: YearCard.size)
        }
    }
}
