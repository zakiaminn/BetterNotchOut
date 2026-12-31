// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The Shortcuts tab: a search field, a refresh button and a grid of the user's shortcuts; a
/// click runs one (HOME-04).
struct ShortcutsTabView: View {
    /// The cached list.
    let library: ShortcutsLibrary
    /// The run feedback.
    let runs: ShortcutRuns
    /// The folder the list is limited to, or empty for all.
    let folder: String

    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// What the user typed in the search field.
    @State private var query = ""

    /// Search row above the list.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 8) {
            // Search and refresh.
            HStack(spacing: 6) {
                // The search field.
                ShortcutsSearchField(query: $query)
                // Lists the shortcuts again.
                Button {
                    // Ask the CLI again.
                    library.refresh(folder: folder)
                } label: {
                    // A spinner while listing, else the refresh arrow.
                    if library.isLoading {
                        // Small spinner.
                        ProgressView().controlSize(.mini)
                    } else {
                        // The arrow.
                        Image(systemName: "arrow.clockwise")
                    }
                }
                // No bezel, like the island's other buttons.
                .buttonStyle(.plain)
                // White.
                .foregroundStyle(theme.primary)
                // A steady hit area.
                .frame(width: 22, height: 22)
                // VoiceOver and hover name.
                .help(Text("Refresh", bundle: .texts))
                // Not while a list runs.
                .disabled(library.isLoading)
            }
            // The list, or why there isn't one.
            content
            // An error that arrived while an older list stays on screen.
            if let error = library.errorMessage, !library.shortcuts.isEmpty {
                // One line.
                Text(error)
                    // Small.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
        }
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // List the shortcuts the first time the tab shows; later visits use the cache.
        .onAppear { library.loadIfNeeded(folder: folder) }
    }

    /// The grid, or a message when there's nothing to show.
    @ViewBuilder private var content: some View {
        // The shortcuts matching the search.
        let matches = ShortcutsSearch.filter(library.shortcuts, query: query)
        // First load still running.
        if !library.hasLoaded && library.isLoading {
            // Say so.
            ShortcutsMessage(
                systemImage: "hourglass", text: String(localized: "Loading your shortcuts…", bundle: .texts))
        } else if !library.hasLoaded, let error = library.errorMessage {
            // The first load failed: say why, with a retry.
            VStack(spacing: 6) {
                // Why.
                ShortcutsMessage(systemImage: "exclamationmark.triangle", text: error)
                // Try again.
                Button(String(localized: "Try Again", bundle: .texts)) { library.refresh(folder: folder) }
                    // Small.
                    .controlSize(.small)
            }
            // Centered.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if library.hasLoaded && library.shortcuts.isEmpty {
            // Nothing to list.
            ShortcutsMessage(
                systemImage: "square.2.layers.3d",
                text: folder.isEmpty
                    ? String(localized: "No shortcuts yet. Make one in the Shortcuts app.", bundle: .texts)
                    : String(localized: "No shortcuts in the folder “\(folder)”.", bundle: .texts))
        } else if matches.isEmpty && !query.isEmpty {
            // Nothing matches.
            ShortcutsMessage(
                systemImage: "magnifyingglass",
                text: String(localized: "No shortcuts match “\(query)”.", bundle: .texts))
        } else {
            // Taller lists scroll.
            ScrollView(.vertical, showsIndicators: false) {
                // As many columns as fit.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 6)], spacing: 6) {
                    // One tile per shortcut.
                    ForEach(matches) { shortcut in
                        // Runs it on click.
                        ShortcutTile(shortcut: shortcut, state: runs.state(of: shortcut.id)) { runs.run(shortcut) }
                    }
                }
            }
        }
    }
}

/// The search field at the top of the Shortcuts tab.
struct ShortcutsSearchField: View {
    /// What the user typed.
    @Binding var query: String

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A magnifying glass, the field and a clear button on a faint capsule.
    var body: some View {
        // In a row.
        HStack(spacing: 4) {
            // The glass.
            Image(systemName: "magnifyingglass")
                // Dimmed.
                .foregroundStyle(theme.secondary)
            // The field.
            TextField(text: $query) {
                // Placeholder.
                Text("Search shortcuts", bundle: .texts)
            }
            // No bezel on the dark island.
            .textFieldStyle(.plain)
            // Body text.
            .font(theme.font(.body))
            // White text.
            .foregroundStyle(theme.primary)
            // Clears the search.
            if !query.isEmpty {
                // The clear button.
                Button {
                    // Empty it.
                    query = ""
                } label: {
                    // A small cross.
                    Image(systemName: "xmark.circle.fill")
                }
                // No bezel.
                .buttonStyle(.plain)
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // VoiceOver name.
                .accessibilityLabel(Text("Clear Search", bundle: .texts))
            }
        }
        // Room inside the capsule.
        .padding(.horizontal, 8)
        // A steady height.
        .frame(height: 24)
        // The faint capsule.
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }
}

/// One shortcut in the grid: its name and, while it runs and for a moment after, how it went.
struct ShortcutTile: View {
    /// The shortcut.
    let shortcut: ShortcutInfo
    /// Its latest run, if recent.
    let state: ShortcutRunState?
    /// Runs it.
    let action: () -> Void

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A rounded button.
    var body: some View {
        // Runs on click.
        Button(action: action) {
            // Icon, then name and status.
            HStack(spacing: 6) {
                // Play, a spinner, a check or a warning.
                ShortcutStateIcon(state: state, idleSymbol: "play.fill")
                    // A steady width so names line up.
                    .frame(width: 14)
                // Name over status.
                VStack(alignment: .leading, spacing: 0) {
                    // The name.
                    Text(shortcut.name)
                        // Body text.
                        .font(theme.font(.body))
                        // White.
                        .foregroundStyle(theme.primary)
                        // One line.
                        .lineLimit(1)
                    // "Running…", "Done" or "Failed" while it applies.
                    if let state {
                        // The word.
                        Text(ShortcutStateIcon.label(for: state))
                            // Small.
                            .font(theme.font(.caption))
                            // Dimmed.
                            .foregroundStyle(theme.secondary)
                    }
                }
                // Push the content left.
                Spacer(minLength: 0)
            }
            // Room inside the tile.
            .padding(.horizontal, 8)
            // A steady height whether or not a status shows.
            .frame(height: 36)
            // The whole tile is clickable.
            .contentShape(Rectangle())
            // A faint panel.
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
        }
        // No system bezel.
        .buttonStyle(.plain)
        // The failure's reason on hover.
        .help(Self.helpText(for: state))
        // VoiceOver reads the name and the status.
        .accessibilityLabel(Text(shortcut.name))
        // The status, when there is one.
        .accessibilityValue(state.map { Text(ShortcutStateIcon.label(for: $0)) } ?? Text(verbatim: ""))
    }

    /// The tooltip: the failure's reason, or nothing.
    /// - Parameter state: The latest run.
    static func helpText(for state: ShortcutRunState?) -> String {
        // Only failures explain themselves.
        if case .failed(let message) = state { return message }
        // Nothing to add.
        return ""
    }
}

/// A run's state as a small icon: a symbol while idle, a spinner while running, then a check or
/// a warning.
struct ShortcutStateIcon: View {
    /// The latest run, if recent.
    let state: ShortcutRunState?
    /// The symbol while idle.
    let idleSymbol: String

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The icon for the state.
    var body: some View {
        // Pick by state.
        switch state {
        case .none:
            // The idle symbol.
            Image(systemName: idleSymbol)
                // White.
                .foregroundStyle(theme.primary)
        case .running:
            // A spinner.
            ProgressView().controlSize(.mini)
        case .succeeded:
            // A check.
            Image(systemName: "checkmark.circle.fill")
                // Green unless the island is monochrome.
                .foregroundStyle(theme.levelColor(1))
        case .failed:
            // A warning.
            Image(systemName: "exclamationmark.triangle.fill")
                // Red unless the island is monochrome.
                .foregroundStyle(theme.levelColor(0))
        }
    }

    /// "Running…", "Done" or "Failed".
    /// - Parameter state: The run's state.
    static func label(for state: ShortcutRunState) -> String {
        // One word per state.
        switch state {
        // Still going.
        case .running: String(localized: "Running…", bundle: .texts)
        // Finished.
        case .succeeded: String(localized: "Done", bundle: .texts)
        // Went wrong.
        case .failed: String(localized: "Failed", bundle: .texts)
        }
    }
}

/// A centered icon and line of text for loading, empty and error states.
struct ShortcutsMessage: View {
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

/// The Home controls card: one button per chosen shortcut (HOME-03).
struct HomeControlsCardView: View {
    /// The chosen controls, in order.
    let controls: [HomeControl]
    /// The run feedback.
    let runs: ShortcutRuns

    /// The buttons, or how to add some.
    var body: some View {
        // Nothing chosen yet.
        if controls.isEmpty {
            // Point to Settings.
            ShortcutsMessage(
                systemImage: "house",
                text: String(localized: "Click to choose shortcuts in Settings.", bundle: .texts)
            )
            // There.
            .opensSettings(at: HomeControlsFeature.settingsPlace("controls"))
        } else {
            // Taller lists scroll.
            ScrollView(.vertical, showsIndicators: false) {
                // As many buttons per row as fit.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], spacing: 6) {
                    // One button per control.
                    ForEach(controls) { control in
                        // Runs its shortcut.
                        HomeControlButton(control: control, state: runs.state(of: control.shortcut.id)) {
                            // Run it.
                            runs.run(control.shortcut)
                        }
                    }
                }
            }
        }
    }
}

/// One Home control: its symbol over its label, with the run's state in place of the symbol.
struct HomeControlButton: View {
    /// The control.
    let control: HomeControl
    /// Its latest run, if recent.
    let state: ShortcutRunState?
    /// Runs it.
    let action: () -> Void

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A rounded square button.
    var body: some View {
        // Runs on click.
        Button(action: action) {
            // Symbol over label.
            VStack(spacing: 3) {
                // The symbol, or the run's state.
                ShortcutStateIcon(state: state, idleSymbol: control.systemImage)
                    // Body size.
                    .font(theme.font(.body))
                    // A steady height.
                    .frame(height: 16)
                // The label.
                Text(control.displayTitle)
                    // Small.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // Room inside.
            .padding(.horizontal, 4)
            // Fill the column, at a steady height.
            .frame(maxWidth: .infinity, minHeight: 40)
            // The whole button is clickable.
            .contentShape(Rectangle())
            // A faint panel.
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
        }
        // No system bezel.
        .buttonStyle(.plain)
        // The failure's reason on hover.
        .help(ShortcutTile.helpText(for: state))
        // VoiceOver reads the label.
        .accessibilityLabel(Text(control.displayTitle))
        // And the status, when there is one.
        .accessibilityValue(state.map { Text(ShortcutStateIcon.label(for: $0)) } ?? Text(verbatim: ""))
    }
}
