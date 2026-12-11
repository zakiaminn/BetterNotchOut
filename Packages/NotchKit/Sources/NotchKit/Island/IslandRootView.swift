// NotchUI provides the island shape, background, theme and motion system.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The island: a shape hanging from the top edge (or floating just below it), sized for the
/// current presentation, with the closed wings, the open panel or a popup inside it.
///
/// Nothing in here animates on its own. The outline's size and corners come from the island's
/// outline animator, one value per display refresh while it moves; everything else arrives inside
/// the motion system's `withAnimation`. A closed island renders once and then sits idle; the only
/// timer is the pill clock's once-a-minute tick on displays without a notch.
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
        // The look from the Appearance settings.
        let theme = services.theme
        // Whether the background uses its expanded look.
        let isExpanded = presentation == .open || presentation == .popup
        // The fill and the content inside the moving outline.
        OutlinedIsland(animator: island.outline, flaresTop: layout.style == .notch) { shape in
            // Black, glass or a custom fill.
            IslandBackground(theme: theme, shape: shape, isExpanded: isExpanded)
        } content: {
            // The content, anchored to the top edge.
            content(presentation: presentation, layout: layout)
        }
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

    /// What sits inside the outline for a presentation.
    /// - Parameters:
    ///   - presentation: What's showing.
    ///   - layout: Sizes for this display.
    private func content(presentation: IslandPresentation, layout: IslandLayout) -> some View {
        // Stacked, anchored to the top edge.
        ZStack(alignment: .top) {
            // The resting island's wings and clock.
            if presentation == .closed || presentation == .peek {
                // Laid out at the current size.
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
                // Laid out at full popup size.
                PopupContentView(popup: popup, layout: layout)
                    // Same transition as the panel.
                    .transition(services.motion.contentTransition)
            }
        }
    }

    /// How opaque the island is for a presentation.
    /// - Parameter presentation: What's showing.
    private func opacity(for presentation: IslandPresentation) -> Double {
        // Shorthand.
        let settings = services.settings
        // Off screen.
        if presentation == .hidden { return 0 }
        // Invisible until hover (BEH-01): status items count as activities and keep it visible.
        if presentation == .closed && settings[BehaviorSettings.invisibleUntilHover] && !services.status.hasItems {
            // Not zero: fully clear pixels would let the pointer fall through to the menu bar.
            return 0.01
        }
        // Fully visible.
        return 1
    }
}

/// A background and content sized and clipped to the outline animator's current outline.
///
/// Only this view reads the animator, so while the outline moves SwiftUI re-evaluates just this
/// body and the background; the content was built by the parent and stays as it is.
struct OutlinedIsland<Background: View, Content: View>: View {
    /// Moves the outline frame by frame.
    let animator: OutlineAnimator
    /// Whether the top corners flare outward (notch style) rather than round inward (pill).
    let flaresTop: Bool
    /// Draws the fill for an outline.
    let background: (IslandShape) -> Background
    /// What sits inside.
    let content: Content

    /// Creates the view.
    /// - Parameters:
    ///   - animator: Moves the outline.
    ///   - flaresTop: Whether the top corners flare outward.
    ///   - background: Draws the fill for an outline.
    ///   - content: What sits inside.
    init(
        animator: OutlineAnimator, flaresTop: Bool, @ViewBuilder background: @escaping (IslandShape) -> Background,
        @ViewBuilder content: () -> Content
    ) {
        // Keep the animator.
        self.animator = animator
        // Keep the corner style.
        self.flaresTop = flaresTop
        // Keep the fill.
        self.background = background
        // Build the content once.
        self.content = content()
    }

    /// The fill and content at the current outline's size, clipped to it.
    var body: some View {
        // This frame's outline.
        let outline = animator.current
        // Its shape.
        let shape = IslandShape(
            topCornerRadius: outline.topRadius, bottomCornerRadius: outline.bottomRadius, flaresTop: flaresTop)
        // Fill under content, anchored to the top edge.
        ZStack(alignment: .top) {
            // The fill.
            background(shape)
            // The content.
            content
        }
        // This frame's size.
        .frame(width: outline.width, height: outline.height, alignment: .top)
        // Content never spills outside the outline.
        .clipShape(shape)
    }
}

/// The resting island: status wings either side of the notch, and the clock on displays without
/// a notch (LOOK-05, CORE-10).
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
        // Side by side.
        HStack(spacing: 0) {
            // The leading status item.
            StatusWingView(item: services.status.shown(on: .leading))
                // The wing's width.
                .frame(width: layout.statusWingWidth)
            // The middle: the notch, or the clock where there's none.
            middle
                // Takes what the wings leave.
                .frame(maxWidth: .infinity)
            // The trailing status item.
            StatusWingView(item: services.status.shown(on: .trailing))
                // The wing's width.
                .frame(width: layout.statusWingWidth)
        }
        // The body's size, with the content centered vertically.
        .frame(width: body.width, height: body.height)
        // Clear the flares.
        .padding(.horizontal, flare)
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
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// The layout that suits the display.
    var body: some View {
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
