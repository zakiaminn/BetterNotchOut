// AppKit provides NSApp, for the click count.
import AppKit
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
            // An activity's own hover view (CORE-09, MUS-02), when hovering shows one instead of
            // the grown wings.
            let activityPeek = layout.expandedPeek != nil ? services.activities.arrangement.primary?.expanded : nil
            // The wings fade with the resting weight alone when the activity's view takes the peek.
            let wingsWeight = activityPeek == nil ? pose.wings : IslandPose.opacity(pose.closed)
            // Whether the wings are what's resting or peeking now.
            let wingsAreLive = presentation == .closed || (presentation == .peek && activityPeek == nil)
            // The resting island's wings and clock, while resting or still fading.
            if wingsAreLive || IslandPose.isPresent(wingsWeight) {
                // Laid out at this frame's size.
                ClosedIslandContent(
                    layout: layout, bodySize: pose.bodySize(style: layout.style),
                    flare: pose.flareWidth(style: layout.style), services: services
                )
                // Fades in and out with the pose.
                .opacity(wingsWeight)
                // Takes clicks only while resting or peeking, not while fading out.
                .allowsHitTesting(wingsAreLive)
            }
            // The activity's hover view, while peeking or still fading.
            if let activityPeek, presentation == .peek || IslandPose.isPresent(pose.peek) {
                // Laid out at full hover size and revealed by the clip as the shape grows; clicks
                // outside its buttons open the island.
                ActivityPeekView(
                    layout: layout, content: activityPeek,
                    onOpen: { clicks in
                        // Under the island's own click rules.
                        island.openFromHoverView(clickCount: clicks)
                    }
                )
                // Fades with the pose.
                .opacity(IslandPose.opacity(pose.peek))
                // Same growth as the panel.
                .scaleEffect(services.motion.contentScale(at: pose.peek), anchor: .top)
                // Takes clicks only while peeking, not while fading out.
                .allowsHitTesting(presentation == .peek)
            }
            // The open panel, while open or still fading.
            if !island.isLocked, presentation == .open || IslandPose.isPresent(pose.open) {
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
                // A card, or an icon and text with the covered activity's line when wanted.
                popupContent(popup, layout: layout, theme: theme)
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
        // Files dragged over the island open the feature that takes them (FILE-01).
        .onDrop(of: [.fileURL], delegate: IslandFileDropDelegate(island: island, activities: services.activities))
        // Hidden islands fade out; an invisible-until-hover pill keeps a trace that still takes hovers.
        .opacity(opacity(for: pose))
        // Island views and feature tabs read the theme from the environment.
        .environment(\.islandTheme, theme)
        // And their hints lead to the settings. The stored action itself, which is the same in every frame.
        .environment(\.openSettingsPlace, services.actions.openSettings)
        // Fill the panel and pin the island to its top-center.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // VoiceOver sees one container named after the app.
        .accessibilityElement(children: .contain)
        // Its label.
        .accessibilityLabel(Text("BetterNotchOut island", bundle: .texts))
    }

    /// How opaque the island is at a pose.
    /// - Parameter pose: This frame's pose.
    private func opacity(for pose: IslandPose) -> Double {
        // Shorthand.
        let settings = services.settings
        // Invisible until hover (BEH-01): status items and live activities keep it visible.
        let fadesWhenClosed = settings[BehaviorSettings.invisibleUntilHover] && !services.hasClosedContent
        // The resting pill dims to 1 %: not zero, or the pointer would fall through to the menu bar.
        let dimming = fadesWhenClosed ? 0.99 * IslandPose.opacity(pose.closed) : 0
        // Off screen when hidden, dimmed while resting invisibly, otherwise fully visible.
        return IslandPose.opacity(pose.visibility) * (1 - dimming)
    }
}

extension IslandRootView {
    /// A popup's content: its card once there's room for it, otherwise its icon and text.
    /// - Parameters:
    ///   - popup: The popup.
    ///   - layout: Sizes for this display.
    ///   - theme: The island's look.
    @ViewBuilder fileprivate func popupContent(_ popup: IslandPopup, layout: IslandLayout, theme: IslandTheme)
        -> some View
    {
        // The card, when the layout has room for it.
        if let card = popup.card, layout.popupCard != nil {
            // Its own view.
            PopupCardView(popup: popup, card: card, layout: layout)
                // A new card is a new view, so text typed in one never shows up in the next.
                .id(popup.id)
        } else {
            // Laid out at full popup size.
            PopupContentView(popup: popup, layout: layout, coveredActivity: coveredActivityColor(theme: theme))
        }
    }

    /// The color of the line a popup leaves for the activity it covers, or nil for no line
    /// (CORE-09).
    /// - Parameter theme: The island's look.
    fileprivate func coveredActivityColor(theme: IslandTheme) -> Color? {
        // Only when wanted, and only when an activity is going on. A level over a full-screen app covers none:
        // the island is hidden there, activities and all.
        guard services.settings[ActivitySettings.lineUnderPopups], island.state != .hidden,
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
    /// Opens the island; called with the click count for clicks that miss the view's own buttons.
    let onOpen: @MainActor (Int) -> Void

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
        .onTapGesture {
            // Pass the click count, so double-click to open still applies.
            onOpen(NSApp.currentEvent?.clickCount ?? 1)
        }
        // Clear the flares.
        .padding(.horizontal, flare)
    }
}

/// The resting island: live activities (CORE-09) or status items (CORE-10) on the wings either
/// side of the notch, and the clock on displays without a notch (LOOK-05).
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
        // What the activities want shown.
        let arrangement = services.activities.arrangement
        // The top activity's strip under the notch row, when the layout makes room for it.
        let below = layout.activityBelowHeight > 0 ? arrangement.primary?.below : nil
        // Its height this frame: all of it at rest, less while the body is still growing.
        let belowHeight = below == nil ? 0 : min(layout.activityBelowHeight, bodySize.height)
        // The wings' row above the strip.
        VStack(spacing: 0) {
            // The notch row.
            row(arrangement: arrangement)
                // What's left above the strip.
                .frame(height: max(0, bodySize.height - belowHeight))
            // The strip.
            if let below {
                // The activity's view.
                below()
                    // Its height.
                    .frame(width: bodySize.width, height: belowHeight)
                    // Never spills while the body grows or shrinks.
                    .clipped()
            }
        }
        // The body's size.
        .frame(width: bodySize.width, height: bodySize.height)
        // Clear the flares.
        .padding(.horizontal, flare)
    }

    /// Wing, middle, wing.
    /// - Parameter arrangement: What the activities want shown.
    private func row(arrangement: ActivityArrangement) -> some View {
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
        // The body's width, with the content centered vertically in the row.
        .frame(width: bodySize.width)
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
                // Beside the camera housing, not behind it, on an island set smaller than the notch.
                .padding(side == .leading ? .trailing : .leading, layout.coveredWingWidth)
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
            // All of it, also in the moment before the wing has grown for a longer number: never "…".
            .fixedSize()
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

/// Measures status items the way they're drawn, so a wing can be as wide as its item needs.
///
/// SwiftUI measures the real view. A sum of letters and symbols would have to follow every typeface, text size
/// and language, and would be wrong as soon as the view changes.
@MainActor
final class StatusWingRuler {
    /// The last answer and what it was for: layouts are made more often than the items or the look change.
    private var last: (items: [IslandStatusItem], theme: IslandTheme, width: CGFloat)?

    /// The width of the widest item, without any space around it; 0 without items.
    /// - Parameters:
    ///   - items: What the wings show.
    ///   - theme: The look, with the typeface and the text size.
    func width(of items: [IslandStatusItem], theme: IslandTheme) -> CGFloat {
        // Measured already.
        if let last, last.items == items, last.theme == theme { return last.width }
        // Each one on its own.
        let widths = items.map { item in
            // The view of the wing, in the island's look.
            NSHostingController(rootView: StatusWingView(item: item).environment(\.islandTheme, theme))
                // It takes the size it needs, whatever it's offered.
                .sizeThatFits(in: .zero).width
        }
        // The widest one.
        let width = widths.max() ?? 0
        // For the next layout.
        last = (items, theme, width)
        // The answer.
        return width
    }
}

/// A popup card: its small view on the left wing, and its own view below the notch row.
struct PopupCardView: View {
    /// The popup it belongs to.
    let popup: IslandPopup
    /// The card.
    let card: IslandPopupCard
    /// Sizes for this display.
    let layout: IslandLayout
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// The notch row, then the card's view.
    var body: some View {
        // The popup body's size.
        let body = layout.bodySize(for: .popup)
        // The flares on each side of a notch-hugging island.
        let flare = layout.style == .notch ? layout.topRadius(for: .popup) : 0
        // Row above view.
        VStack(spacing: 0) {
            // The row beside the notch.
            HStack {
                // The app's icon, or the popup's symbol.
                PopupLeadingView(popup: popup)
                // Keep the notch clear.
                Spacer(minLength: layout.headerGap)
            }
            // Exactly the notch row's height.
            .frame(height: layout.notchRowHeight)
            // Inner padding.
            .padding(.horizontal, 16)
            // The card's view fills the rest.
            card.content()
                // All of the space below the notch row.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Always the full popup body size.
        .frame(width: body.width, height: body.height, alignment: .top)
        // Clear the flares.
        .padding(.horizontal, flare)
        // White on the island.
        .foregroundStyle(theme.primary)
    }
}

/// What a popup shows beside the notch: its card's own small view, or its symbol.
struct PopupLeadingView: View {
    /// The popup.
    let popup: IslandPopup
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// The view or the symbol.
    var body: some View {
        // The card's own.
        if let leading = popup.card?.leading {
            // As it is.
            leading()
        } else {
            // The symbol.
            Image(systemName: popup.systemImage)
                // Header size.
                .font(theme.font(.header))
        }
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
                PopupLeadingView(popup: popup)
                // The level bar, or the text.
                detail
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

    /// The level bar when the popup has a level, else its text.
    @ViewBuilder private var detail: some View {
        // A HUD.
        if let level = popup.level {
            // The bar, read aloud as the title.
            PopupLevelBar(level: level, steps: popup.steps, isDimmed: popup.isDimmed, color: theme.primary)
                // Short enough to sit in the strip.
                .frame(height: 6)
                // VoiceOver reads the title ("Volume 50%").
                .accessibilityLabel(popup.title)
        } else {
            // The text.
            Text(popup.title)
                // Body size.
                .font(theme.font(.body))
                // One line.
                .lineLimit(1)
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
                PopupLeadingView(popup: popup)
                // Keep the notch clear.
                Spacer(minLength: layout.headerGap)
            }
            // Exactly the notch row's height.
            .frame(height: layout.notchRowHeight)
            // Inner padding.
            .padding(.horizontal, 16)
            // The text strip, or the level bar.
            detail
                // Clear of the rounded ends.
                .padding(.horizontal, popup.level == nil ? 0 : 20)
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

/// A HUD's level: a smooth capsule, or a row of segments like the macOS volume overlay.
struct PopupLevelBar: View {
    /// From 0 to 1.
    let level: Double
    /// Segments, or nil for a smooth bar.
    let steps: Int?
    /// Drawn dimmed (muted).
    let isDimmed: Bool
    /// The fill color.
    let color: Color

    /// The bar.
    var body: some View {
        // Dimmed bars fade the fill.
        let fill = color.opacity(isDimmed ? 0.35 : 1)
        // The empty part.
        let track = color.opacity(0.2)
        // Pick the style.
        if let steps {
            // How many segments are lit, rounding to the nearest (macOS shows a quarter as part).
            let lit = (level * Double(steps)).rounded()
            // One segment per step.
            HStack(spacing: 2) {
                // Each segment.
                ForEach(0..<steps, id: \.self) { index in
                    // Lit up to the level.
                    Capsule().fill(Double(index) < lit ? fill : track)
                }
            }
        } else {
            // A track with the level drawn over it.
            GeometryReader { proxy in
                // Left-aligned fill over the track.
                ZStack(alignment: .leading) {
                    // The track.
                    Capsule().fill(track)
                    // The fill, as wide as the level.
                    Capsule().fill(fill).frame(width: proxy.size.width * level)
                }
            }
        }
    }
}
