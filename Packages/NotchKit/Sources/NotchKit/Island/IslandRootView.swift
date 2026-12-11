// NotchUI provides the island shape, background, theme and motion system.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The island: a shape hanging from the top edge (or floating just below it), sized for the
/// current presentation, with the closed wings, the open panel or a popup inside it.
///
/// Nothing in here animates on its own and nothing uses SwiftUI animations: the island's pose
/// (outline, content fades, visibility) comes from the island's frame animator, one value per
/// display refresh while it moves. A closed island renders once and then sits idle; the only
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
        // This frame's pose.
        let pose = island.pose.current
        // This frame's outline.
        let outline = pose.outline
        // Its shape.
        let shape = IslandShape(
            topCornerRadius: outline.topRadius, bottomCornerRadius: outline.bottomRadius,
            flaresTop: layout.style == .notch)
        // Stack the fill and the content, anchored to the top edge.
        ZStack(alignment: .top) {
            // Black, glass or a custom fill.
            IslandBackground(theme: theme, shape: shape, expansion: pose.expansion)
            // The resting island's wings and clock, while resting or still fading.
            if presentation == .closed || presentation == .peek || IslandPose.isPresent(pose.wings) {
                // Laid out at this frame's size.
                ClosedIslandContent(
                    layout: layout, bodySize: pose.bodySize(style: layout.style),
                    flare: pose.flareWidth(style: layout.style), services: services
                )
                // Fades in and out with the pose.
                .opacity(pose.wings)
                // Takes clicks only while resting or peeking, not while fading out.
                .allowsHitTesting(presentation == .closed || presentation == .peek)
            }
            // The open panel, while open or still fading.
            if presentation == .open || IslandPose.isPresent(pose.open) {
                // Laid out at full open size and revealed by the clip as the shape grows.
                OpenPanelView(island: island, services: services, layout: layout)
                    // Fades with the pose.
                    .opacity(IslandPose.opacity(pose.open))
                    // And, without Reduce Motion, grows slightly from the top edge.
                    .scaleEffect(services.motion.contentScale(at: pose.open), anchor: .top)
                    // Takes clicks only while open, not while fading out.
                    .allowsHitTesting(presentation == .open)
            }
            // A popup's icon and text, while up or still fading.
            if presentation == .popup || IslandPose.isPresent(pose.popup), let popup = island.shownPopup {
                // Laid out at full popup size.
                PopupContentView(popup: popup, layout: layout)
                    // Fades with the pose.
                    .opacity(IslandPose.opacity(pose.popup))
                    // Same growth as the panel.
                    .scaleEffect(services.motion.contentScale(at: pose.popup), anchor: .top)
                    // Takes clicks only while up, not while fading out.
                    .allowsHitTesting(presentation == .popup)
            }
        }
        // This frame's size.
        .frame(width: outline.width, height: outline.height, alignment: .top)
        // Content never spills outside the outline.
        .clipShape(shape)
        // Hidden islands fade out; an invisible-until-hover pill keeps a trace that still takes hovers.
        .opacity(opacity(for: pose))
        // Island views and feature tabs read the theme from the environment.
        .environment(\.islandTheme, theme)
        // Fill the panel and pin the island to its top-center.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // VoiceOver sees one container named after the app.
        .accessibilityElement(children: .contain)
        // Its label.
        .accessibilityLabel(Text("BetterNotchOut island", bundle: .module))
    }

    /// How opaque the island is at a pose.
    /// - Parameter pose: This frame's pose.
    private func opacity(for pose: IslandPose) -> Double {
        // Shorthand.
        let settings = services.settings
        // Invisible until hover (BEH-01): status items count as activities and keep it visible.
        let fadesWhenClosed = settings[BehaviorSettings.invisibleUntilHover] && !services.status.hasItems
        // The resting pill dims to 1 %: not zero, or the pointer would fall through to the menu bar.
        let dimming = fadesWhenClosed ? 0.99 * IslandPose.opacity(pose.closed) : 0
        // Off screen when hidden, dimmed while resting invisibly, otherwise fully visible.
        return IslandPose.opacity(pose.visibility) * (1 - dimming)
    }
}

/// The resting island: status wings either side of the notch, and the clock on displays without
/// a notch (LOOK-05, CORE-10).
struct ClosedIslandContent: View {
    /// Sizes for this display.
    let layout: IslandLayout
    /// The island body's size this frame (inside the flares).
    let bodySize: CGSize
    /// Each top flare's width this frame.
    let flare: CGFloat
    /// The shared services.
    let services: IslandServices
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// Wing, middle, wing.
    var body: some View {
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
        .frame(width: bodySize.width, height: bodySize.height)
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
