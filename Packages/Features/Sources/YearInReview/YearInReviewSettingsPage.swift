// NotchKit provides the settings catalog.
import NotchKit
// SwiftUI provides the rows.
import SwiftUI

extension YearInReviewFeature {
    /// The page: the switch, what it reads, both pictures and a fresh start.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Typed preferences.
        let settings = context.settings
        // The island, for its look and its tabs.
        let island = context.island
        // The section with the pictures.
        let pictures = String(localized: "Pictures", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "calendar.badge.clock",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The January popup.
                SettingsRow(
                    id: "announces", title: String(localized: "Say when a year is ready", bundle: .module),
                    keywords: ["popup", "january", "notification"]
                ) {
                    // Once a year.
                    SettingToggleRow(
                        settings: settings, key: YearSettings.announces,
                        title: String(localized: "Say when a year is ready", bundle: .module),
                        detail: String(localized: "One popup in January.", bundle: .module))
                },
                // Where the numbers come from.
                SettingsRow(
                    id: "sources", title: String(localized: "Where the numbers come from", bundle: .module),
                    section: String(localized: "Numbers", bundle: .module),
                    keywords: ["activity", "screen time", "network", "song", "source"]
                ) {
                    // Each feature with its state.
                    YearSourcesRow(settings: settings) { island.activities.settingsHandler?($0) }
                },
                // Starting over.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear history", bundle: .module),
                    section: String(localized: "Numbers", bundle: .module),
                    keywords: ["delete", "clear", "reset", "history"]
                ) {
                    // Asks first.
                    ConfirmedClearRow(
                        detail: String(
                            localized:
                                "Deletes the monthly totals and counts from today. Everything stays on this Mac. The features above keep their own history, which you can delete on their pages.",
                            bundle: .module),
                        isAvailable: { context.isEnabled },
                        clear: { NotificationCenter.default.post(name: cleared, object: nil) })
                },
                // Apps in the picture.
                SettingsRow(
                    id: "showsApps", title: String(localized: "Show my most used apps", bundle: .module),
                    section: pictures, keywords: ["privacy", "apps", "image"]
                ) {
                    // Some would rather not.
                    SettingToggleRow(
                        settings: settings, key: YearSettings.showsApps,
                        title: String(localized: "Show my most used apps", bundle: .module),
                        detail: String(localized: "In the picture of your month or year.", bundle: .module))
                },
                // The numbers as a picture.
                SettingsRow(
                    id: "year", title: String(localized: "Share my month or year", bundle: .module),
                    section: pictures, keywords: ["picture", "image", "photo", "stats"]
                ) { YearPictureRow(settings: settings) },
                // The island as a picture.
                SettingsRow(
                    id: "notch", title: String(localized: "Share my notch", bundle: .module), section: pictures,
                    keywords: ["picture", "image", "photo", "screenshot", "island", "theme"]
                ) { NotchPictureRow(island: island) },
            ])
    }
}

/// The features the numbers come from, and which of them are on.
private struct YearSourcesRow: View {
    /// Tells which are on.
    let settings: SettingsStore
    /// Opens a page.
    let open: @MainActor (String) -> Void

    /// A feature's name, as its own page writes it.
    /// - Parameter source: The feature.
    private static func name(_ source: YearSource) -> String {
        // One each.
        switch source {
        // The rings.
        case .activity: String(localized: "Activity", bundle: .module)
        // The apps.
        case .screenTime: String(localized: "Screen Time", bundle: .module)
        // The network.
        case .networkHistory: String(localized: "Network History", bundle: .module)
        // The songs.
        case .songID: String(localized: "Song ID", bundle: .module)
        }
    }

    /// One line per feature.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 8) {
            // Each feature.
            ForEach(YearSource.allCases, id: \.self) { source in
                // Whether it counts.
                let isOn = settings[SettingKey<Bool>("feature.\(source.rawValue).enabled", default: false)]
                // A line.
                HStack {
                    // On or off, for the eye.
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        // Green is good.
                        .foregroundStyle(isOn ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                        // And for VoiceOver.
                        .accessibilityLabel(isOn ? Text("On", bundle: .module) : Text("Off", bundle: .module))
                    // Its name.
                    Text(verbatim: Self.name(source))
                    // To the other side.
                    Spacer()
                    // Its page.
                    Button {
                        open(FeatureSettingsContext.pageID(for: FeatureID(source.rawValue)))
                    } label: {
                        // Where to turn it on.
                        Text("Settings", bundle: .module)
                    }
                    // Which one, for VoiceOver.
                    .accessibilityHint(Text(verbatim: Self.name(source)))
                }
            }
            // What to expect.
            Text(
                "Only what these features counted is in the review, so turn them on early in the year. Screen Time's days are kept for five weeks; their monthly totals stay.",
                bundle: .module
            )
            // Quiet.
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The picture of a month or a year.
private struct YearPictureRow: View {
    /// Whether apps go into it.
    let settings: SettingsStore
    /// The periods with numbers.
    @State private var summaries: [YearSummary] = []
    /// The chosen one.
    @State private var period: YearPeriod?

    /// A picker above the picture.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 10) {
            // The chosen one, or the newest.
            if let summary = summaries.first(where: { $0.period == period }) ?? summaries.first {
                // Which period.
                Picker(
                    selection: Binding {
                        summary.period
                    } set: {
                        period = $0
                    }
                ) {
                    // Each with its name.
                    ForEach(summaries, id: \.period) {
                        // "December 2026".
                        Text(verbatim: $0.period.title(calendar: .current)).tag($0.period)
                    }
                } label: {
                    // What the row is.
                    Text("Share my month or year", bundle: .module)
                }
                // The picture itself.
                SharePictureRow(
                    picture: YearPictures.picture(of: summary, settings: settings), size: YearCard.size,
                    preview: YearPictures.card(of: summary, settings: settings))
            } else {
                // What the row is.
                Text("Share my month or year", bundle: .module)
                // Nothing yet.
                Text("There's nothing to show yet.", bundle: .module).font(.callout).foregroundStyle(.secondary)
            }
        }
        // Whenever the page opens.
        .task { await read() }
    }

    /// Reads the numbers without writing anything, so the page works while the feature is off.
    private func read() async {
        // The user's calendar.
        let calendar = Calendar.current
        // The time.
        let now = Date()
        // This year.
        let year = YearPeriod.year(of: now, calendar: calendar)
        // This month, this year, last year.
        let periods = [.month(of: now, calendar: calendar), year, year.previousYear]
        // Off the main thread.
        summaries = await Task.detached { YearKeeper.look(at: periods, calendar: calendar) }.value
            // Only with numbers.
            .filter { !$0.totals.isEmpty }
    }
}

/// The picture of the user's island.
private struct NotchPictureRow: View {
    /// The island's look and its tabs.
    let island: IslandServices

    /// What's in it, and the picture.
    var body: some View {
        // As it is right now.
        let card = NotchCard(theme: island.theme, tabs: island.arrangement().bar.map(\.systemImage))
        // One below the other.
        VStack(alignment: .leading, spacing: 10) {
            // What the row is.
            Text("Share my notch", bundle: .module)
            // What people will see.
            Text(
                "Your colors, your font and your tabs. The cards are made up, so nothing private is in it.",
                bundle: .module
            )
            // Quiet.
            .font(.callout).foregroundStyle(.secondary)
            // The picture itself.
            SharePictureRow(
                picture: SharePicture(name: String(localized: "My notch", bundle: .module)) {
                    // Drawn when it's needed.
                    SharePicture.png(of: card, size: NotchCard.size)
                }, size: NotchCard.size, preview: card)
        }
    }
}
