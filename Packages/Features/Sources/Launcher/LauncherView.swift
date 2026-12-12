// NotchKit provides the command pictures.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The launcher's tab: everything pinned, as a grid to click (INP-06).
struct LauncherTabView: View {
    /// What to show.
    let model: LauncherModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The grid.
    var body: some View {
        // More than fit.
        ScrollView {
            // As many in a row as fit.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 4)], spacing: 6) {
                // Each one.
                ForEach(model.items) { item in
                    // Its button.
                    LauncherButton(item: item) { model.run(item) }
                }
            }
            // Away from the edges.
            .padding(.horizontal, 12)
            // A little less above and below.
            .padding(.vertical, 8)
        }
        // No bar.
        .scrollIndicators(.never)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// One pinned command: its icon over its name.
struct LauncherButton: View {
    /// The command.
    let item: SavedCommand
    /// Runs it.
    let action: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over it.
    @State private var isHovered = false

    /// The button.
    var body: some View {
        // Runs it.
        Button(action: action) {
            // Icon over name.
            VStack(spacing: 4) {
                // Its picture.
                CommandIcon(systemImage: item.systemImage, path: item.iconPath, size: 38)
                    // Symbols are bright.
                    .foregroundStyle(theme.primary)
                // Its name.
                Text(verbatim: item.title)
                    // Small.
                    .font(theme.font(.caption))
                    // Brighter when pointed at.
                    .foregroundStyle(isHovered ? theme.primary : theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // Inside the button.
            .padding(6)
            // Fills its place.
            .frame(maxWidth: .infinity)
            // Lit when pointed at.
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isHovered ? theme.subtle : .clear))
            // All of it is clickable.
            .contentShape(Rectangle())
        }
        // No button chrome.
        .buttonStyle(.plain)
        // Lights it.
        .onHover { isHovered = $0 }
    }
}
