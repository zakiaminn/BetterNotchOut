// NotchUI provides the island shape, background, theme and motion system.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The island: a shape hanging from the top edge (or floating just below it), sized for the
/// current presentation, with the closed wings, the open panel or a popup inside it.
///
/// Nothing in here animates on its own. Every change arrives inside the motion system's
/// `withAnimation`, so a closed island renders once and then sits idle; the only timer is the
/// pill clock's once-a-minute tick on displays without a notch.
struct IslandRootView: View {
    /// The island's state.
    let island: IslandController
    /// The shared services.
    let services: IslandServices

    /// The island, top-centered in the panel.
    var body: some View {
        // What to show.
        let presentation = island.presentation
        // Sizes and corners for this display.
        let layout = island.layout
        // The outline's size for this presentation.
        let size = layout.shapeSize(for: presentation)
        // The outline for this presentation.
        let shape = layout.shape(for: presentation)
        // The look from the Appearance settings.
        let theme = services.theme
        // Stack the fill and the content, anchored to the top edge.
        ZStack(alignment: .top) {
            // Black, glass or a custom fill.
            IslandBackground(theme: theme, shape: shape, isExpanded: presentation == .open || presentation == .popup)
            // An activity's hover view (CORE-09, MUS-02).
            if presentation == .peek, layout.expandedPeek != nil,
                let expanded = services.activities.arrangement.primary?.expanded
            {
                // Laid out at the hover size and revealed as the shape grows; clicks outside its
                // buttons open the island.
                ActivityPeekView(layout: layout, content: expanded, onOpen: { island.send(.click) })
                    // Same transition as the panel.
                    .transition(services.motion.contentTransition)
            } else if presentation == .closed || presentation == .peek {
                // The resting island's wings and clock, laid out at the current size.
                ClosedIslandContent(layout: layout, presentation: presentation, services: services)
            }
            // The open panel.
            if presentation == .open {
                // Laid out at full open size and revealed by the clip as the shape grows.
                OpenPanelView(island: island, services: services, layout: layout)
                    // Fades (and, without Reduce Motion, scales) in and out.
                    .transition(services.motion.contentTransition)
            }
            // A popup's icon and text.
            if presentation == .popup, let popup = island.popup {
                // Laid out at full popup size, with the covered activity's line when wanted.
                PopupContentView(popup: popup, layout: layout, coveredActivity: coveredActivityColor(theme: theme))
                    // Same transition as the panel.
                    .transition(services.motion.contentTransition)
            }
        }
        // The animated size.
        .frame(width: size.width, height: size.height, alignment: .top)
        // Content never spills outside the outline.
        .clipShape(shape)
        // Hidden islands fade out; an invisible-until-hover pill keeps a trace that still takes hovers.
        .opacity(opacity(for: presentation))
        // Island views and feature tabs read the theme from the environment.
        .environment(\.islandTheme, theme)
        // Fill the panel and pin the island to its top-center.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // VoiceOver sees one container named after the app.
        .accessibilityElement(children: .contain)
        // Its label.
        .accessibilityLabel(Text("BetterNotchOut island", bundle: .module))
    }

    /// How opaque the island is for a presentation.
    /// - Parameter presentation: What's showing.
    private func opacity(for presentation: IslandPresentation) -> Double {
        // Shorthand.
        let settings = services.settings
        // Off screen.
        if presentation == .hidden { return 0 }
        // Invisible until hover (BEH-01): status items and activities keep it visible.
        if presentation == .closed && settings[BehaviorSettings.invisibleUntilHover] && !services.hasClosedContent {
            // Not zero: fully clear pixels would let the pointer fall through to the menu bar.
            return 0.01
        }
        // Fully visible.
        return 1
    }
}

extension IslandRootView {
    /// The color of the line a popup leaves for the activity it covers, or nil for no line
    /// (CORE-09).
    /// - Parameter theme: The island's look.
    fileprivate func coveredActivityColor(theme: IslandTheme) -> Color? {
        // Only when wanted, and only when an activity is going on.
        guard services.settings[ActivitySettings.lineUnderPopups],
            let activity = services.activities.arrangement.primary
        else { return nil }
        // Monochrome keeps it white (LOOK-07); otherwise the activity's own color.
        guard !theme.monochrome, let accent = activity.accent else { return theme.primary }
        // The accent.
        return accent.color
    }
}

/// An activity's hover view below the notch row (CORE-09, MUS-02).
struct ActivityPeekView: View {
    /// Sizes for this display.
    let layout: IslandLayout
    /// Builds the activity's hover view.
    let content: @MainActor () -> AnyView
    /// Opens the island; called for clicks that miss the view's own buttons.
    let onOpen: @MainActor () -> Void

    /// The notch row left clear, then the view.
    var body: some View {
        // The hover body's size.
        let body = layout.bodySize(for: .peek)
        // The flares on each side of a notch-hugging island.
        let flare = layout.style == .notch ? layout.topRadius(for: .peek) : 0
        // Row above view.
        VStack(spacing: 0) {
            // The notch row stays empty: the camera sits there.
            Color.clear
                // Exactly the notch row's height.
                .frame(height: layout.notchRowHeight)
            // The activity's view fills the rest.
            content()
                // Fill the space below the notch row.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Always the full hover body size.
        .frame(width: body.width, height: body.height, alignment: .top)
        // Clicks anywhere in it count, not just on drawn pixels.
        .contentShape(Rectangle())
        // Clicks the view's buttons don't take open the island.
        .onTapGesture { onOpen() }
        // Clear the flares.
        .padding(.horizontal, flare)
    }
}

/// The resting island: live activities (CORE-09) or status items (CORE-10) on the wings either
/// side of the notch, and the clock on displays without a notch (LOOK-05).
struct ClosedIslandContent: View {
    /// Sizes for this display.
    let layout: IslandLayout
    /// Closed or peek.
    let presentation: IslandPresentation
    /// The shared services.
    let services: IslandServices
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// Wing, middle, wing.
    var body: some View {
        // The body's size (inside the flares).
        let body = layout.bodySize(for: presentation)
        // The flares on each side of a notch-hugging island.
        let flare = layout.style == .notch ? layout.topRadius(for: presentation) : 0
        // What the activities want shown.
        let arrangement = services.activities.arrangement
        // Side by side.
        HStack(spacing: 0) {
            // The leading wing.
            wing(.leading, arrangement: arrangement)
                // The wing's width.
                .frame(width: layout.statusWingWidth)
            // The middle: the notch, or the clock where there's none.
            middle
                // Takes what the wings leave.
                .frame(maxWidth: .infinity)
            // The trailing wing.
            wing(.trailing, arrangement: arrangement)
                // The wing's width.
                .frame(width: layout.statusWingWidth)
        }
        // The body's size, with the content centered vertically.
        .frame(width: body.width, height: body.height)
        // Clear the flares.
        .padding(.horizontal, flare)
    }

    /// One wing: an activity's view when one is going on, otherwise the side's status item.
    /// - Parameters:
    ///   - side: Which wing.
    ///   - arrangement: What the activities want shown.
    @ViewBuilder private func wing(_ side: StatusSide, arrangement: ActivityArrangement) -> some View {
        // Activities win over status items.
        if let primary = arrangement.primary {
            // Two activities split the wings; one takes both.
            if let secondary = arrangement.secondary {
                // The top activity on the left, the runner-up on the right.
                (side == .leading ? primary : secondary).minimal()
            } else {
                // The top activity's own view for this side.
                side == .leading ? primary.leading() : primary.trailing()
            }
        } else {
            // The side's status item, if any.
            StatusWingView(item: services.status.shown(on: side))
        }
    }

    /// The middle of the closed island.
    @ViewBuilder private var middle: some View {
        // Shorthand.
        let settings = services.settings
        // Only on displays without a camera housing, and only when wanted.
        if !layout.geometry.hasHardwareNotch && settings[AppearanceSettings.clockEnabled] {
            // The clock.
            PillClockView(
                hourCycle: settings[AppearanceSettings.clockHourCycle],
                dateStyle: settings[AppearanceSettings.clockDateStyle])
        } else {
            // Empty: the notch is there.
            Color.clear
        }
    }
}

/// One status item on a wing of the closed island (CORE-10).
struct StatusWingView: View {
    /// The item, or nil for an empty wing.
    let item: IslandStatusItem?
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// A symbol, a badge, or both.
    var body: some View {
        // Nothing posted: an empty wing.
        if let item {
            // Symbol and badge side by side.
            HStack(spacing: 2) {
                // The symbol, when the item has one.
                if let systemImage = item.systemImage {
                    // The symbol.
                    Image(systemName: systemImage)
                        // Pill text size.
                        .font(theme.font(.pill))
                        // Its own tint, unless monochrome.
                        .foregroundStyle(tint(for: item))
                }
                // The badge, when the item has one.
                if let badge = item.badge {
                    // Short text such as an unread count.
                    Text(badge)
                        // Pill text size.
                        .font(theme.font(.pill))
                        // Digits don't jump around.
                        .monospacedDigit()
                        // One line.
                        .lineLimit(1)
                }
            }
            // White unless tinted.
            .foregroundStyle(theme.primary)
            // Read as one element.
            .accessibilityElement(children: .ignore)
            // Its label.
            .accessibilityLabel(Text(item.accessibilityLabel))
        } else {
            // Keep the wing's space.
            Color.clear
        }
    }

    /// The color for an item's symbol.
    /// - Parameter item: The item.
    private func tint(for item: IslandStatusItem) -> Color {
        // Monochrome mode keeps everything white (LOOK-07).
        guard !theme.monochrome, let tint = item.tint else { return theme.primary }
        // The item's own color.
        return tint.color
    }
}

/// A popup. Beside a hardware notch: an icon on the left wing and its text in a strip below the
/// notch row. Without one there's no camera to avoid, so icon and text share one centered row.
struct PopupContentView: View {
    /// What to show.
    let popup: IslandPopup
    /// Sizes for this display.
    let layout: IslandLayout
    /// The color of the line for the activity the popup covers, or nil for none (CORE-09).
    var coveredActivity: Color?
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// The layout that suits the display, with the covered activity's line along the bottom.
    var body: some View {
        // The content.
        content
            // The line, centered at the bottom.
            .overlay(alignment: .bottom) {
                // Only while an activity is covered.
                if let coveredActivity {
                    // A short rounded bar.
                    Capsule()
                        // In the activity's color.
                        .fill(coveredActivity)
                        // Short and thin.
                        .frame(width: 32, height: 3)
                        // Clear of the rounded bottom edge.
                        .padding(.bottom, 4)
                        // Decoration only.
                        .accessibilityHidden(true)
                }
            }
    }

    /// The popup's icon and text.
    @ViewBuilder private var content: some View {
        // The popup body's size.
        let body = layout.bodySize(for: .popup)
        // Pick by whether a camera housing sits in the middle.
        if layout.geometry.hasHardwareNotch {
            // Icon beside the notch, text below.
            notchedBody(size: body)
        } else {
            // One centered row.
            HStack(spacing: 8) {
                // The icon.
                Image(systemName: popup.systemImage)
                    // Header size.
                    .font(theme.font(.header))
                // The text.
                Text(popup.title)
                    // Body size.
                    .font(theme.font(.body))
                    // One line.
                    .lineLimit(1)
            }
            // Inner padding so long text doesn't touch the rounded ends.
            .padding(.horizontal, 20)
            // Always the full popup body size, centered.
            .frame(width: body.width, height: body.height)
            // White on the island.
            .foregroundStyle(theme.primary)
            // Read as one announcement.
            .accessibilityElement(children: .combine)
        }
    }

    /// Icon row beside the notch plus a text strip below it.
    /// - Parameter body: The popup body's size.
    private func notchedBody(size body: CGSize) -> some View {
        // The flares on each side of a notch-hugging island.
        let flare = layout.style == .notch ? layout.topRadius(for: .popup) : 0
        // Row above strip.
        return VStack(spacing: 0) {
            // The row beside the notch.
            HStack {
                // The icon on the left wing.
                Image(systemName: popup.systemImage)
                    // Header size.
                    .font(theme.font(.header))
                // Keep the notch clear.
                Spacer(minLength: layout.headerGap)
            }
            // Exactly the notch row's height.
            .frame(height: layout.notchRowHeight)
            // Inner padding.
            .padding(.horizontal, 16)
            // The text strip.
            Text(popup.title)
                // Body size.
                .font(theme.font(.body))
                // One line.
                .lineLimit(1)
                // Fill the strip.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Always the full popup body size.
        .frame(width: body.width, height: body.height, alignment: .top)
        // Clear the flares.
        .padding(.horizontal, flare)
        // White on the island.
        .foregroundStyle(theme.primary)
        // Read as one announcement.
        .accessibilityElement(children: .combine)
    }
}
