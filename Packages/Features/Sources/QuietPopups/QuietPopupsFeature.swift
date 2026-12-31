// Foundation provides URL.
import Foundation
// NotchKit provides the Feature protocol, popups and the Focus state.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the summary's view.
import SwiftUI

/// The settings for quiet popups (NOTI-10).
enum QuietPopupsSettings {
    /// Say what was held once the Focus ends.
    static let summary = SettingKey<Bool>("quietPopups.summary", default: true)
}

/// Holds popups that can wait while a Focus is on, and sums them up afterwards (NOTI-10). Calls,
/// timers, warnings and answers to what the user does still show.
@MainActor
final class QuietPopupsFeature: Feature {
    /// Stable key; also names its settings (`quietPopups.*`).
    static let id: FeatureID = "quietPopups"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The Focus state is behind Full Disk Access.
    static var requiredPermissions: Set<Permission> {
        // Reading ~/Library/DoNotDisturb needs it.
        [.fullDiskAccess]
    }
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Quiet Popups", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Holds popups that can wait while a Focus is on.", bundle: .texts)
    }
    /// How many held popups are remembered; the oldest go first.
    static let limit = 20

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Whether a Focus is on.
    private let focus: SystemFocus
    /// Where the Focus database is.
    private let directory: URL
    /// What was held, oldest first.
    private(set) var held: [IslandPopup] = []

    /// Creates the feature with the real Focus state.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // The shared one.
        self.init(context: context, focus: .shared, directory: FocusDatabase.directory)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - focus: Whether a Focus is on.
    ///   - directory: Where the Focus database is.
    init(context: FeatureContext, focus: SystemFocus, directory: URL) {
        // Kept.
        self.context = context
        // Kept.
        self.focus = focus
        // Kept.
        self.directory = directory
    }

    /// Follows the Focus and looks at every popup.
    func start() async throws {
        // Know when one ends.
        context.resources.own(
            focus.follow(directory: directory) { [weak self] isOn in
                // Over, or unknown.
                if isOn != true { self?.release() }
            })
        // Every popup asks first.
        context.holdPopups(
            PopupHold(
                holds: { [weak self] in self?.holds($0) ?? false }, keep: { [weak self] in self?.keep($0) },
                drop: { [weak self] id in self?.held.removeAll { $0.id == id } }))
        // Noted.
        context.logger.info("quiet popups started")
    }

    /// Lets everything through again and forgets what was held.
    func stop() async {
        // The filter and the Focus.
        context.resources.releaseAll()
        // Nothing is kept.
        held = []
        // Noted.
        context.logger.info("quiet popups stopped")
    }

    /// Whether popups have to wait now.
    /// - Parameter importance: How much they matter.
    private func holds(_ importance: PopupImportance) -> Bool {
        // Only news that can wait, and only while a Focus is known to be on.
        focus.wantsQuiet && importance == .notice
    }

    /// Keeps a popup for later.
    /// - Parameter popup: The popup.
    private func keep(_ popup: IslandPopup) {
        // Kept, once per group: only the last of a series says how things are.
        held.removeAll { popup.group != nil && $0.group == popup.group }
        // The newest last.
        held.append(popup)
        // Not endlessly.
        if held.count > Self.limit { held.removeFirst() }
    }

    /// Says what was held, now that the Focus is over.
    private func release() {
        // What there is.
        let popups = held
        // Forgotten.
        held = []
        // Nothing, or nobody wants to know.
        guard let last = popups.last, context.settings[QuietPopupsSettings.summary] else { return }
        // Just one: show it as it was.
        guard popups.count > 1 else { return context.showPopup(last) }
        // Several: a list.
        let card = IslandPopupCard(size: QuietSummaryView.size(for: popups.count)) {
            // The newest first.
            QuietSummaryView(popups: popups.reversed())
        }
        // Long enough to read; it was asked for, so nothing holds it.
        context.showPopup(
            IslandPopup(
                systemImage: "moon.zzz.fill",
                title: String(localized: "\(popups.count) alerts during your Focus", bundle: .texts), duration: 8,
                card: card))
    }

    /// The page: the summary and the permission.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The heading.
        let after = String(localized: "Afterwards", bundle: .texts)
        // The row's name.
        let title = String(localized: "Say what was held when the Focus ends", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "moon.zzz",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The summary.
                SettingsRow(id: "summary", title: title, section: after, keywords: ["focus", "summary", "held"]) {
                    // With what still shows.
                    SettingToggleRow(
                        settings: context.settings, key: QuietPopupsSettings.summary, title: title,
                        detail: String(
                            localized: "Calls, timers, warnings and volume or brightness levels always show.",
                            bundle: .texts))
                },
            ]
                + context.permissionRows(
                    [.fullDiskAccess], section: String(localized: "Permission", bundle: .texts)))
    }
}

/// What was held, as a list.
struct QuietSummaryView: View {
    /// How many lines there are at most.
    static let lines = 5

    /// The popups, newest first.
    let popups: [IslandPopup]
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The card's size for a number of popups.
    /// - Parameter count: How many.
    static func size(for count: Int) -> CGSize {
        // A heading, and a line each.
        CGSize(width: 420, height: 34 + CGFloat(min(count, lines)) * 19)
    }

    /// Heading over lines.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // What this is.
            Text("While your Focus was on", bundle: .texts)
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            // The newest few.
            ForEach(popups.prefix(Self.lines)) { popup in
                // As it would have been.
                Label {
                    Text(verbatim: popup.title)
                } icon: {
                    Image(systemName: popup.systemImage).frame(width: 16)
                }
                // One line.
                .font(theme.font(.caption)).lineLimit(1)
            }
        }
        // Bright.
        .foregroundStyle(theme.primary)
        // Away from the edges.
        .padding(.horizontal, 18).padding(.vertical, 6)
        // From the top left.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
