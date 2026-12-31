// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The Quick Actions card: one button per action, symbol over label (HOME-07).
struct QuickActionsCardView: View {
    /// The actions, in order.
    let actions: [QuickAction]
    /// Opens a clicked action.
    let open: (QuickAction) -> Void

    /// The buttons, or how to add some.
    var body: some View {
        // Nothing added yet.
        if actions.isEmpty {
            // Point to Settings.
            QuickCardMessage(
                systemImage: "bolt",
                text: String(localized: "Click to add links, apps and shortcuts in Settings.", bundle: .texts)
            )
            // There.
            .opensSettings(at: QuickActionsFeature.settingsPlace("actions"))
        } else {
            // Taller lists scroll.
            ScrollView(.vertical, showsIndicators: false) {
                // As many buttons per row as fit.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], spacing: 6) {
                    // One button per action.
                    ForEach(actions) { action in
                        // Opens it.
                        QuickActionButton(action: action) { open(action) }
                    }
                }
            }
        }
    }
}

/// One quick action: its symbol over its label.
struct QuickActionButton: View {
    /// The action.
    let action: QuickAction
    /// Opens it.
    let perform: () -> Void

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A rounded square button.
    var body: some View {
        // Opens on click.
        Button(action: perform) {
            // Symbol over label.
            VStack(spacing: 3) {
                // The symbol.
                Image(systemName: action.systemImage)
                    // Body size.
                    .font(theme.font(.body))
                    // White.
                    .foregroundStyle(theme.primary)
                    // A steady height.
                    .frame(height: 16)
                // The label.
                Text(action.displayTitle)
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
        // The label on hover, in full.
        .help(action.displayTitle)
        // VoiceOver reads the label.
        .accessibilityLabel(Text(action.displayTitle))
    }
}

/// The Saved Links card: one row per link, title over host, opened on click (HOME-07).
struct SavedLinksCardView: View {
    /// The links, in order.
    let links: [SavedLink]
    /// Opens a clicked link.
    let open: (SavedLink) -> Void

    /// The rows, or how to add some.
    var body: some View {
        // Nothing saved yet.
        if links.isEmpty {
            // Point to Settings.
            QuickCardMessage(
                systemImage: "link", text: String(localized: "Click to save links in Settings.", bundle: .texts)
            )
            // There.
            .opensSettings(at: SavedLinksFeature.settingsPlace("links"))
        } else {
            // Longer lists scroll.
            ScrollView(.vertical, showsIndicators: false) {
                // One row per link.
                VStack(spacing: 2) {
                    // Each link.
                    ForEach(links) { link in
                        // Opens it.
                        SavedLinkRow(link: link) { open(link) }
                    }
                }
            }
        }
    }
}

/// One saved link: a globe, its title and its host.
struct SavedLinkRow: View {
    /// The link.
    let link: SavedLink
    /// Opens it.
    let perform: () -> Void

    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over the row, which highlights it.
    @State private var isHovered = false

    /// A full-width row button.
    var body: some View {
        // Opens on click.
        Button(action: perform) {
            // Icon, then title and host.
            HStack(spacing: 8) {
                // A plain globe; no favicon is fetched.
                Image(systemName: "globe")
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                // Title over host.
                VStack(alignment: .leading, spacing: 0) {
                    // The title.
                    Text(link.displayTitle)
                        // Body text.
                        .font(theme.font(.body))
                        // White.
                        .foregroundStyle(theme.primary)
                        // One line.
                        .lineLimit(1)
                    // The host, when it adds something.
                    if let url = link.url, QuickLinks.displayHost(url) != link.displayTitle {
                        // e.g. "github.com".
                        Text(QuickLinks.displayHost(url))
                            // Small.
                            .font(theme.font(.caption))
                            // Dimmed.
                            .foregroundStyle(theme.secondary)
                            // One line.
                            .lineLimit(1)
                    }
                }
                // Push the content left.
                Spacer(minLength: 0)
            }
            // Room inside the highlight.
            .padding(.horizontal, 6)
            // A little height around the text.
            .padding(.vertical, 3)
            // The whole row is clickable.
            .contentShape(Rectangle())
            // A faint highlight under the pointer.
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(isHovered ? 0.08 : 0)))
        }
        // No system bezel.
        .buttonStyle(.plain)
        // Track the pointer for the highlight.
        .onHover { isHovered = $0 }
        // The full address on hover.
        .help(link.url?.absoluteString ?? link.address)
        // VoiceOver reads the title.
        .accessibilityLabel(Text(link.displayTitle))
    }
}

/// A centered icon and line of text for empty cards.
struct QuickCardMessage: View {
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
