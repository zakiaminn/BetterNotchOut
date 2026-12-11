// NotchUI provides the island shape, palette and motion system.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The island: a black shape hanging from the top edge, sized for the current presentation,
/// with the open panel or a popup inside it.
///
/// Nothing in here animates on its own. Every change arrives inside the motion system's
/// `withAnimation`, so a closed island renders once and then sits idle.
struct IslandRootView: View {
    /// The island's state.
    let island: IslandController
    /// The available tabs.
    let tabs: TabRegistry
    /// The shared motion system (for content transitions).
    let motion: MotionSystem
    /// App-level actions for buttons.
    let actions: IslandActions

    /// The island, top-centered in the panel.
    var body: some View {
        // What to show.
        let presentation = island.presentation
        // Sizes and corners for this display.
        let layout = island.layout
        // The outline's size for this presentation.
        let size = layout.shapeSize(for: presentation)
        // The outline for this presentation.
        let shape = IslandShape(
            topCornerRadius: layout.topRadius(for: presentation),
            bottomCornerRadius: layout.bottomRadius(for: presentation))
        // Stack the fill and the content, anchored to the top edge.
        ZStack(alignment: .top) {
            // The black body.
            shape.fill(IslandPalette.background)
            // The open panel's tab scaffold.
            if presentation == .open {
                // Laid out at full open size and revealed by the clip as the shape grows.
                TabScaffoldView(island: island, tabs: tabs, actions: actions, layout: layout)
                    // Fades (and, without Reduce Motion, scales) in and out.
                    .transition(motion.contentTransition)
            }
            // A popup's icon and text.
            if presentation == .popup, let popup = island.popup {
                // Laid out at full popup size.
                PopupContentView(popup: popup, layout: layout)
                    // Same transition as the panel.
                    .transition(motion.contentTransition)
            }
        }
        // The animated size.
        .frame(width: size.width, height: size.height, alignment: .top)
        // Content never spills outside the outline.
        .clipShape(shape)
        // A hidden island fades out instead of vanishing.
        .opacity(presentation == .hidden ? 0 : 1)
        // Fill the panel and pin the island to its top-center.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // VoiceOver sees one container named after the app.
        .accessibilityElement(children: .contain)
        // Its label.
        .accessibilityLabel(Text("BetterNotchOut island", bundle: .module))
    }
}

/// The open panel's frame: a tab bar beside the notch and a content area below it.
///
/// M0 ships no tabs of its own; features add theirs through `FeatureContext.addTab`. With none
/// enabled the content area explains how to get some.
struct TabScaffoldView: View {
    /// The island (holds the selected tab).
    let island: IslandController
    /// The available tabs.
    let tabs: TabRegistry
    /// App-level actions.
    let actions: IslandActions
    /// Sizes for this display.
    let layout: IslandLayout

    /// Header row plus content.
    var body: some View {
        // The notch's size: the header row is exactly as tall as the notch.
        let notch = layout.geometry.notchRect.size
        // The open outline's size.
        let size = layout.shapeSize(for: .open)
        // Side padding clears the flares plus a margin.
        let sidePadding = layout.topRadius(for: .open) + 18
        // The tab to show.
        let selected = tabs.tabs.first { $0.id == island.selectedTabID } ?? tabs.tabs.first
        // Header above content.
        VStack(spacing: 0) {
            // The header row, split around the notch.
            HStack(spacing: 4) {
                // One button per tab on the left wing.
                ForEach(tabs.tabs) { tab in
                    // A compact icon button.
                    TabButton(tab: tab, isSelected: tab.id == selected?.id) {
                        // Switch tabs.
                        island.selectedTabID = tab.id
                    }
                }
                // Keep the notch area clear.
                Spacer(minLength: notch.width + 24)
                // Settings on the right wing.
                IslandIconButton(systemImage: "gearshape", label: String(localized: "Settings", bundle: .module)) {
                    // Open the Settings window.
                    actions.openSettings()
                }
            }
            // Exactly the notch's height.
            .frame(height: notch.height)
            // Clear the flares.
            .padding(.horizontal, sidePadding)
            // The content area.
            Group {
                // A selected tab shows its own view.
                if let selected {
                    // Built only while visible.
                    selected.content()
                } else {
                    // Nothing enabled yet.
                    EmptyTabsView(actions: actions)
                }
            }
            // Take the remaining space.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Clear the flares.
            .padding(.horizontal, sidePadding)
            // Breathing room above the rounded bottom.
            .padding(.bottom, 14)
        }
        // Always the full open size, so nothing reflows while the shape animates.
        .frame(width: size.width, height: size.height, alignment: .top)
        // White content on black.
        .foregroundStyle(IslandPalette.primary)
    }
}

/// One tab in the header row.
struct TabButton: View {
    /// The tab.
    let tab: IslandTab
    /// Whether it's the one showing.
    let isSelected: Bool
    /// Selects it.
    let action: () -> Void

    /// An icon in a capsule when selected.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // The tab's symbol.
            Image(systemName: tab.systemImage)
                // Header type size.
                .font(IslandTypography.header)
                // A comfortable hit target.
                .frame(width: 30, height: 24)
                // The selected tab gets a subtle capsule.
                .background(Capsule().fill(isSelected ? IslandPalette.subtle : .clear))
                // Dim the others.
                .foregroundStyle(isSelected ? IslandPalette.primary : IslandPalette.secondary)
                // The whole frame is clickable.
                .contentShape(Rectangle())
        }
        // No system button chrome.
        .buttonStyle(.plain)
        // The tab name on hover.
        .help(tab.title)
        // And for VoiceOver.
        .accessibilityLabel(Text(tab.title))
    }
}

/// A small icon button for the header row.
struct IslandIconButton: View {
    /// SF Symbol name.
    let systemImage: String
    /// Tooltip and VoiceOver label.
    let label: String
    /// What it does.
    let action: () -> Void

    /// A plain icon.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // The symbol.
            Image(systemName: systemImage)
                // Header type size.
                .font(IslandTypography.header)
                // Dimmer than tab icons.
                .foregroundStyle(IslandPalette.secondary)
                // A comfortable hit target.
                .frame(width: 28, height: 24)
                // The whole frame is clickable.
                .contentShape(Rectangle())
        }
        // No system button chrome.
        .buttonStyle(.plain)
        // Tooltip.
        .help(label)
        // VoiceOver label.
        .accessibilityLabel(Text(label))
    }
}

/// What the content area shows before any feature adds a tab.
struct EmptyTabsView: View {
    /// App-level actions.
    let actions: IslandActions

    /// A short explanation and a way into Settings.
    var body: some View {
        // Centered column.
        VStack(spacing: 6) {
            // A quiet placeholder glyph.
            Image(systemName: "square.grid.2x2")
                // Light and large.
                .font(.system(size: 22, weight: .light))
                // Dimmed.
                .foregroundStyle(IslandPalette.secondary)
                // Space below it.
                .padding(.bottom, 2)
            // The headline.
            Text("No tabs yet", bundle: .module)
                // Semibold body.
                .font(IslandTypography.body.weight(.semibold))
            // The explanation.
            Text("Turn on features in Settings and their tabs show up here.", bundle: .module)
                // Small.
                .font(IslandTypography.caption)
                // Dimmed.
                .foregroundStyle(IslandPalette.secondary)
            // The way into Settings.
            Button {
                // Open the Settings window.
                actions.openSettings()
            } label: {
                // Label text.
                Text("Open Settings", bundle: .module)
                    // Small and semibold.
                    .font(IslandTypography.caption.weight(.semibold))
                    // Pill padding.
                    .padding(.horizontal, 12)
                    // Pill padding.
                    .padding(.vertical, 5)
                    // A subtle pill.
                    .background(Capsule().fill(IslandPalette.subtle))
                    // Clickable everywhere in the pill.
                    .contentShape(Capsule())
            }
            // No system button chrome.
            .buttonStyle(.plain)
            // Space above it.
            .padding(.top, 6)
        }
        // Center the text lines.
        .multilineTextAlignment(.center)
    }
}

/// A popup: an icon on the left wing and its text in a strip below the notch.
struct PopupContentView: View {
    /// What to show.
    let popup: IslandPopup
    /// Sizes for this display.
    let layout: IslandLayout

    /// Icon row plus text strip.
    var body: some View {
        // The notch's size.
        let notch = layout.geometry.notchRect.size
        // The popup outline's size.
        let size = layout.shapeSize(for: .popup)
        // Row above strip.
        VStack(spacing: 0) {
            // The row beside the notch.
            HStack {
                // The icon on the left wing.
                Image(systemName: popup.systemImage)
                    // Header size.
                    .font(IslandTypography.header)
                // Keep the notch clear.
                Spacer(minLength: notch.width)
            }
            // Exactly the notch's height.
            .frame(height: notch.height)
            // Clear the flare.
            .padding(.horizontal, layout.topRadius(for: .popup) + 16)
            // The text strip.
            Text(popup.title)
                // Body size.
                .font(IslandTypography.body)
                // One line.
                .lineLimit(1)
                // Fill the strip.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Always the full popup size.
        .frame(width: size.width, height: size.height, alignment: .top)
        // White on black.
        .foregroundStyle(IslandPalette.primary)
        // Read as one announcement.
        .accessibilityElement(children: .combine)
    }
}
