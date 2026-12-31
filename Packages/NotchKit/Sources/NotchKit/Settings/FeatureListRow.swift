// SwiftUI provides the view types.
import SwiftUI

/// What a list of features shows for one of them.
struct FeatureListItem: Identifiable {
    /// The row's ID, which is also the ID of the page it opens.
    let id: String
    /// The feature.
    let type: any Feature.Type
    /// The symbol of its page, or of its group if it has no page.
    let systemImage: String
    /// Whether it has a page to open.
    let hasPage: Bool

    /// Looks up a feature's page.
    /// - Parameters:
    ///   - type: The feature.
    ///   - featurePages: The features' own pages.
    @MainActor
    init(type: any Feature.Type, featurePages: [SettingsPage]) {
        // Kept.
        self.type = type
        // The same as its page's.
        let id = FeatureSettingsContext.pageID(for: type.id)
        // Kept.
        self.id = id
        // Its page, if it has one.
        let page = featurePages.first { $0.id == id }
        // The page's symbol, which the feature chose.
        systemImage = page?.systemImage ?? type.group.systemImage
        // Somewhere to go.
        hasPage = page != nil
    }

    /// Features by name, as the Finder would sort them. Always the same order, also while features are switched on and
    /// off, so everybody finds things where they were.
    /// - Parameter types: The features.
    @MainActor
    static func sorted(_ types: [any Feature.Type]) -> [any Feature.Type] {
        // In the user's language.
        types.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }
}

/// One feature in a list: its symbol, its name, a sentence and its switch. A click anywhere else opens its page.
///
/// The symbol has its group's color while the feature is on and is gray while it's off, so a look down the list shows
/// what's on.
struct FeatureListRow: View {
    /// The feature.
    let item: FeatureListItem
    /// Starts and stops it.
    let registry: FeatureRegistry
    /// Opens its page; missing where a row is only drawn.
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    /// The words, the switch and an arrow.
    var body: some View {
        // Side by side.
        HStack(spacing: 12) {
            // Without a page there's nothing to open.
            if item.hasPage {
                // Everything left of the switch.
                Button(action: openPage) { words }
                    // Looks like a row, not like a button.
                    .buttonStyle(.plain)
                    // What happens.
                    .accessibilityHint(Text("Shows its settings", bundle: .texts))
            } else {
                // Only words.
                words.accessibilityElement(children: .combine)
            }
            // The switch.
            Toggle(isOn: registry.binding(for: item.type)) {
                // Not drawn, but VoiceOver says it.
                Text(item.type.displayName)
            }
            // The name is there already.
            .labelsHidden()
            // Its room is there in every row, so all switches are in one column.
            RowArrow(isShown: item.hasPage)
                // Easier to hit than its strokes.
                .contentShape(.rect)
                // The same as a click on the words.
                .onTapGesture { openPage() }
        }
    }

    /// Shows the feature's page.
    private func openPage() {
        // Back leads here again.
        if item.hasPage { navigation?.follow(item.id) }
    }

    /// The symbol, the name and the sentence.
    private var words: some View {
        // Side by side.
        HStack(spacing: 10) {
            // In color while it's on.
            SettingsTile(
                systemImage: item.systemImage,
                tint: registry.isEnabled(item.type) ? item.type.group.tint : Color(nsColor: .systemGray).opacity(0.6),
                size: 26)
            // Two lines or more.
            VStack(alignment: .leading, spacing: 2) {
                // The name.
                Text(item.type.displayName)
                // What it does and, when relevant, what it waits for.
                if let detail = registry.detail(of: item.type) {
                    // The second line.
                    Text(detail)
                        // Small, as below a switch.
                        .font(.subheadline)
                        // Quiet.
                        .foregroundStyle(.secondary)
                        // All of it.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Up to the switch.
            Spacer(minLength: 0)
        }
        // Also between the words.
        .contentShape(.rect)
    }
}

/// A row that leads to another page: its symbol and its name.
struct PageLinkRow: View {
    /// Where it leads.
    let page: SettingsPage
    /// Opens it; missing where a row is only drawn.
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    /// All of it can be clicked.
    var body: some View {
        // The whole row.
        Button {
            // With a way back.
            navigation?.follow(page.id)
        } label: {
            // Side by side.
            HStack(spacing: 10) {
                // As in the sidebar.
                SettingsTile(systemImage: page.systemImage, tint: page.tint, size: 22)
                // The name.
                Text(page.title)
                // Pushed apart.
                Spacer(minLength: 0)
                // It leads somewhere.
                RowArrow()
            }
            // The gap too.
            .contentShape(.rect)
        }
        // Looks like a row, not like a button.
        .buttonStyle(.plain)
    }
}

/// The small arrow at the end of a row that leads somewhere, as in System Settings.
struct RowArrow: View {
    /// Whether there's an arrow; otherwise only its room is.
    var isShown = true

    /// The arrow, or as much room as it needs.
    var body: some View {
        // The symbol.
        Image(systemName: "chevron.forward")
            // Small.
            .font(.system(size: 11, weight: .semibold))
            // Quieter than the words.
            .foregroundStyle(.tertiary)
            // Only where it leads somewhere.
            .opacity(isShown ? 1 : 0)
            // The words are a button already.
            .accessibilityHidden(true)
    }
}

/// A white symbol on a colored tile, as in System Settings.
struct SettingsTile: View {
    /// The SF Symbol.
    let systemImage: String
    /// The color behind it.
    let tint: Color
    /// How wide and high it is.
    let size: CGFloat

    /// The symbol on its tile.
    var body: some View {
        // The color, a little lighter at the top.
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(tint.gradient)
            // As large as asked.
            .frame(width: size, height: size)
            // The symbol.
            .overlay {
                // From SF Symbols.
                Image(systemName: systemImage)
                    // Any shape has to fit.
                    .resizable().scaledToFit()
                    // Clear at a small size.
                    .fontWeight(.semibold)
                    // On every color.
                    .foregroundStyle(.white)
                    // Air around it.
                    .padding(size * 0.2)
            }
            // The name beside it says it all.
            .accessibilityHidden(true)
    }
}

/// The features that are on, under the names of their groups, for the page that Settings calls "Turned On".
struct TurnedOnList: View {
    /// The features, by name.
    let items: [FeatureListItem]
    /// Knows which ones are on.
    let registry: FeatureRegistry
    /// What was on since the page opened. It stays in the list when it's switched off, so nothing moves under the
    /// pointer, and a wrong click is undone with another one.
    @State private var seen: Set<String> = []

    /// What's in the list.
    /// - Returns: The groups that have something, in the sidebar's order.
    private var groups: [(group: FeatureGroup, items: [FeatureListItem])] {
        // Each group.
        FeatureGroup.allCases.compactMap { group in
            // On now, or a moment ago.
            let found = items.filter {
                $0.type.group == group && (seen.contains($0.id) || registry.isEnabled($0.type))
            }
            // No empty headings.
            return found.isEmpty ? nil : (group, found)
        }
    }

    /// A section for each group, and how to get more.
    var body: some View {
        // Read once.
        let groups = groups
        // Each group.
        ForEach(groups, id: \.group) { group, items in
            // Under its name.
            Section {
                // A row for each feature.
                ForEach(items) { FeatureListRow(item: $0, registry: registry).id($0.id) }
            } header: {
                // As in the sidebar.
                Text(group.title)
            }
        }
        // The last thing on the page, or the only one.
        Section {
            // Where the others are.
            groups.isEmpty
                ? Text("Nothing is turned on yet. Choose a group in the sidebar to see what there is.", bundle: .texts)
                : Text("To turn on more, choose a group in the sidebar.", bundle: .texts)
        }
        // Quiet.
        .foregroundStyle(.secondary)
        // Remembered from the start.
        .onAppear { seen = Set(items.filter { registry.isEnabled($0.type) }.map(\.id)) }
    }
}
