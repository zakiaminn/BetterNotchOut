// AppKit provides app icons.
import AppKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Menu Icons tab: a button per icon.
struct NotchIconsTab: View {
    /// What to show.
    let model: NotchIconsModel
    /// Looks for icons.
    let onOpen: @MainActor () async -> Void
    /// Clicks an icon.
    let onPress: @MainActor (ListedIcon) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The icons, or why there are none.
    var body: some View {
        // One of four.
        Group {
            // Can't look.
            if !model.isAllowed {
                // Where to fix it.
                IslandNote(
                    Text(
                        "Click to allow Accessibility in Settings, to find menu bar icons.",
                        bundle: .texts)
                )
                // There.
                .opensSettings(at: NotchIconsFeature.settingsPlace("permission.accessibility"))
            } else if let icons = model.icons {
                // Looked already.
                // None.
                if icons.isEmpty {
                    // Good news.
                    IslandNote(Text("Every menu bar icon is visible.", bundle: .texts))
                } else {
                    // Any number of them.
                    ScrollView {
                        // As many as fit in a row.
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 6) {
                            // Each icon.
                            ForEach(icons) { button(for: $0) }
                        }
                    }
                }
            } else {
                // A moment.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        // As every tab.
        .islandTabLayout()
        // Look when it opens, and again once allowed.
        .task(id: model.isAllowed) { if model.isAllowed { await onOpen() } }
    }

    /// One icon's button.
    /// - Parameter listed: The icon.
    private func button(for listed: ListedIcon) -> some View {
        // The whole row clicks.
        Button {
            // Its menu opens.
            onPress(listed)
        } label: {
            // The app's icon and a name.
            HStack(spacing: 6) {
                // The app's.
                Image(nsImage: NSRunningApplication(processIdentifier: listed.icon.processID)?.icon ?? NSImage())
                    // Small.
                    .resizable().frame(width: 18, height: 18)
                    // The name says it.
                    .accessibilityHidden(true)
                // The name.
                Text(listed.title).lineLimit(1)
                // To the left.
                Spacer(minLength: 0)
            }
            // The space counts too.
            .contentShape(Rectangle())
        }
        // Bare.
        .buttonStyle(.plain)
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
    }
}
