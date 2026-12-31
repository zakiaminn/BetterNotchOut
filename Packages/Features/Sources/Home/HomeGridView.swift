// NotchKit provides the card registry and settings.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// Sizes that follow from the available width and the grid settings.
struct HomeGridMetrics: Equatable {
    /// How many columns there are.
    let columns: Int
    /// One column's width, in points.
    let cellWidth: CGFloat
    /// One row's height, in points.
    let rowHeight: CGFloat

    /// Works out the metrics.
    /// - Parameters:
    ///   - width: The width available.
    ///   - mode: Automatic or fixed columns.
    ///   - fixedCount: The count in fixed mode.
    ///   - minimumCellWidth: The narrowest column in automatic mode.
    ///   - rowHeight: One row's height.
    init(width: CGFloat, mode: HomeColumnMode, fixedCount: Int, minimumCellWidth: CGFloat, rowHeight: CGFloat) {
        // The column count.
        let columns = HomeGrid.columns(
            mode: mode, fixedCount: fixedCount, width: width, minimumCellWidth: minimumCellWidth)
        // Store it.
        self.columns = columns
        // The width left after the gaps, shared evenly.
        cellWidth = max((width - HomeGrid.spacing * CGFloat(columns - 1)) / CGFloat(columns), 1)
        // Store the row height.
        self.rowHeight = rowHeight
    }

    /// A placement's frame inside the grid.
    /// - Parameter placement: The card's cells.
    func frame(of placement: HomeGridPlacement) -> CGRect {
        // Left edge: whole columns plus their gaps.
        let x = CGFloat(placement.column) * (cellWidth + HomeGrid.spacing)
        // Top edge: whole rows plus their gaps.
        let y = CGFloat(placement.row) * (rowHeight + HomeGrid.spacing)
        // Width: the columns plus the gaps between them.
        let width = CGFloat(placement.span.columns) * cellWidth + CGFloat(placement.span.columns - 1) * HomeGrid.spacing
        // Height: the rows plus the gaps between them.
        let height = CGFloat(placement.span.rows) * rowHeight + CGFloat(placement.span.rows - 1) * HomeGrid.spacing
        // The frame.
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Where the pointer is, counted from the first column. SwiftUI mirrors the cards in languages that are read from
    /// the right, but tells the pointer's place from the left.
    /// - Parameters:
    ///   - point: The pointer in the grid.
    ///   - direction: Which way the language is read.
    func gridPoint(_ point: CGPoint, _ direction: LayoutDirection) -> CGPoint {
        // As it is.
        guard direction == .rightToLeft else { return point }
        // All columns with the gaps between them.
        let width = CGFloat(columns) * (cellWidth + HomeGrid.spacing) - HomeGrid.spacing
        // From the other side.
        return CGPoint(x: width - point.x, y: point.y)
    }

    /// The grid's total height for a number of rows.
    /// - Parameter rows: Rows in use.
    func height(rows: Int) -> CGFloat {
        // Rows plus the gaps between them.
        CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * HomeGrid.spacing
    }
}

/// Which edge of a card a resize drag moves.
enum HomeResizeEdge {
    /// The right edge: columns only.
    case trailing
    /// The bottom edge: rows only.
    case bottom
    /// The bottom-right corner: both.
    case corner
}

/// The Home tab: the cards of running features on a grid the user arranges (HOME-01).
///
/// Press and hold a card to drag it to a new place; drag its right or bottom edge, or its corner,
/// to resize it. Both are saved when the drag ends.
struct HomeGridView: View {
    /// The cards running features offer.
    let registry: HomeCardRegistry
    /// Typed preferences (the saved layout and grid settings).
    let settings: SettingsStore

    /// The grid's coordinate space, for drag locations.
    static let space = "home.grid"

    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// The system's Reduce Motion setting.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Which way the language is read.
    @Environment(\.layoutDirection) private var direction
    /// The layout being edited by a drag, shown live instead of the saved one.
    @State private var draft: HomeLayout?
    /// The card being dragged, if any.
    @State private var dragging: DragState?
    /// The card last picked up; it stays above the others while it settles into its place.
    @State private var raisedID: String?
    /// The card held long enough to move. SwiftUI clears it when the gesture ends in any way.
    @GestureState private var heldID: String?
    /// The card being resized, if any.
    @State private var resizing: ResizeState?

    /// A card being dragged.
    struct DragState {
        /// Its ID.
        let id: String
        /// Where the pointer grabbed it, from its top-left corner.
        let grabOffset: CGSize
        /// The pointer's location in the grid.
        var location: CGPoint
    }

    /// A card being resized.
    struct ResizeState {
        /// Its ID.
        let id: String
        /// Its size when the drag began.
        let startSpan: HomeCardSpan
        /// The size it would have now.
        var span: HomeCardSpan
    }

    /// The grid, or an explanation when there are no cards.
    var body: some View {
        // The saved layout, or the one being edited.
        let layout = draft ?? HomeLayout.decode(settings[HomeSettings.layout])
        // The cards to show, in order.
        let cards = layout.visibleCards(registry.cards)
        // Nothing to arrange yet.
        if cards.isEmpty {
            // Say how to get cards.
            HomeEmptyView()
        } else {
            // The width decides the columns.
            GeometryReader { proxy in
                // Columns, cell width and row height.
                let metrics = HomeGridMetrics(
                    width: proxy.size.width, mode: settings[HomeSettings.columnMode],
                    fixedCount: settings[HomeSettings.columns],
                    minimumCellWidth: settings[HomeSettings.minimumCardWidth],
                    rowHeight: settings[HomeSettings.rowHeight])
                // Where each card goes.
                let placements = HomeGrid.pack(
                    cards.map { card in (id: card.id, span: span(of: card, in: layout, columns: metrics.columns)) },
                    columns: metrics.columns)
                // Taller grids scroll.
                ScrollView(.vertical, showsIndicators: false) {
                    // Cards placed by offset from the top-left corner.
                    ZStack(alignment: .topLeading) {
                        // Where the card in hand will land.
                        if let slot = placements.first(where: { $0.id == dragging?.id }) {
                            // An empty outline that moves as the others make room.
                            HomeDropSlot(frame: metrics.frame(of: slot))
                        }
                        // One view per placed card.
                        ForEach(placements, id: \.id) { placement in
                            // The card, if it's still registered.
                            if let card = cards.first(where: { $0.id == placement.id }) {
                                // The card at its place.
                                cardView(card, placement: placement, metrics: metrics)
                            }
                        }
                    }
                    // The grid's full size, so the scroll view knows how far to go.
                    .frame(
                        width: proxy.size.width, height: metrics.height(rows: HomeGrid.rowCount(placements)),
                        alignment: .topLeading
                    )
                    // Drag locations are measured in the grid.
                    .coordinateSpace(name: Self.space)
                    // Reflow smoothly while arranging, unless Reduce Motion is on.
                    .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.15), value: placements)
                    // Let go of a card and it glides into its place.
                    .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.15), value: dragging?.id)
                }
                // Hold still while a card moves.
                .scrollDisabled(dragging != nil || resizing != nil)
                // The clip below replaces the scroll view's own.
                .scrollClipDisabled()
                // A little past the edges while a card is in hand, so its lifted edge and shadow aren't cut off.
                .clipShape(Rectangle().inset(by: heldID == nil && dragging == nil ? 0 : -HomeGrid.spacing))
                // Also when the gesture was taken away, which never reports an end.
                .onChange(of: heldID) { _, held in
                    // Let go.
                    if held == nil { finishMove() }
                }
            }
        }
    }

    /// A card's size right now: the live size while it's being resized, else the saved one.
    /// - Parameters:
    ///   - card: The card.
    ///   - layout: The layout in use.
    ///   - columns: The grid's columns.
    private func span(of card: HomeCard, in layout: HomeLayout, columns: Int) -> HomeCardSpan {
        // The live size during a resize.
        if let resizing, resizing.id == card.id {
            // Never wider than the grid.
            return HomeCardSpan(columns: min(resizing.span.columns, columns), rows: resizing.span.rows)
        }
        // Otherwise the saved size.
        return layout.span(of: card, columns: columns)
    }

    /// One card with its chrome, gestures and menu, at its place.
    /// - Parameters:
    ///   - card: The card.
    ///   - placement: Its cells.
    ///   - metrics: Grid sizes.
    private func cardView(_ card: HomeCard, placement: HomeGridPlacement, metrics: HomeGridMetrics) -> some View {
        // Its frame in the grid.
        let frame = metrics.frame(of: placement)
        // Whether this card follows the pointer.
        let isDragged = dragging?.id == card.id
        // Follow the pointer while dragged, else sit at its place.
        let origin =
            dragging.flatMap { state in
                // Only the dragged card moves with the pointer.
                state.id == card.id
                    ? CGPoint(
                        x: state.location.x - state.grabOffset.width, y: state.location.y - state.grabOffset.height)
                    : nil
            } ?? frame.origin
        // The card.
        return HomeCardChrome(card: card, span: placement.span, isLifted: isDragged || heldID == card.id) { edge in
            // Each edge strip resizes along its own axes.
            resizeGesture(card, edge: edge, metrics: metrics)
        }
        // Exactly its cells.
        .frame(width: frame.width, height: frame.height)
        // At its place, or under the pointer.
        .offset(x: origin.x, y: origin.y)
        // The card in hand floats above the others, also while it settles.
        .zIndex(raisedID == card.id || heldID == card.id ? 1 : 0)
        // The dragged card follows the pointer without lag.
        .transaction { transaction in
            // No animation for the card in hand.
            if isDragged { transaction.animation = nil }
        }
        // Press and hold, then drag, to move it.
        .gesture(moveGesture(card, placement: placement, metrics: metrics))
        // Right-click for sizes and removal.
        .contextMenu { cardMenu(card) }
    }

    /// Press and hold a card, then drag, to move it (HOME-01).
    /// - Parameters:
    ///   - card: The card.
    ///   - placement: Its cells.
    ///   - metrics: Grid sizes.
    private func moveGesture(
        _ card: HomeCard, placement: HomeGridPlacement, metrics: HomeGridMetrics
    ) -> some Gesture {
        // Its frame in the grid.
        let frame = metrics.frame(of: placement)
        // Hold first, so ordinary clicks and scrolls inside cards still work.
        return LongPressGesture(minimumDuration: 0.3)
            // Then drag, measured in the grid.
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            // Lift the card as soon as it can move, before the pointer does.
            .updating($heldID) { value, held, _ in
                // The hold succeeded.
                if case .second(true, _) = value { held = card.id }
            }
            // Follow the pointer.
            .onChanged { value in
                // Only once the hold succeeded and the drag has a location.
                guard case .second(true, let drag?) = value else { return }
                // Where the pointer is in the grid, and where it began.
                let (location, beginning) = (
                    metrics.gridPoint(drag.location, direction), metrics.gridPoint(drag.startLocation, direction)
                )
                // The first change starts the drag.
                if dragging?.id != card.id {
                    // Edit a copy of the saved layout.
                    draft = HomeLayout.decode(settings[HomeSettings.layout])
                    // Remember where the card was grabbed.
                    dragging = DragState(
                        id: card.id,
                        grabOffset: CGSize(
                            width: beginning.x - frame.minX, height: beginning.y - frame.minY),
                        location: location)
                    // Above the others from now on.
                    raisedID = card.id
                }
                // Follow the pointer.
                dragging?.location = location
                // Both were set above.
                guard let grab = dragging?.grabOffset, let layout = draft else { return }
                // The middle of the card where it's held.
                let center = CGPoint(
                    x: location.x - grab.width + frame.width / 2,
                    y: location.y - grab.height + frame.height / 2)
                // What's on Home, in the order so far.
                let items = layout.visibleCards(registry.cards).map { card in
                    // With the sizes on screen.
                    (id: card.id, span: layout.span(of: card, columns: metrics.columns))
                }
                // Its place in that order; gone if its feature was just turned off.
                guard let current = items.firstIndex(where: { $0.id == card.id }) else { return }
                // The place closest to where it's held.
                let index = HomeGrid.dropIndex(
                    of: items[current], at: center, among: items.filter { $0.id != card.id }, current: current,
                    metrics: metrics)
                // Make room there; does nothing when it's already there.
                draft?.place(card.id, at: index, cards: registry.cards)
            }
            // Save the new order.
            .onEnded { _ in finishMove() }
    }

    /// Saves the order as it looks now and lets go of the card. Safe to call twice.
    private func finishMove() {
        // Nothing in hand.
        guard dragging != nil else { return }
        // Persist the draft.
        if let draft { settings[HomeSettings.layout] = draft.encoded }
        // Back to the saved layout.
        draft = nil
        // Let go.
        dragging = nil
    }

    /// Drag an edge or the corner to resize a card (HOME-01).
    /// - Parameters:
    ///   - card: The card.
    ///   - edge: Which edge is dragged.
    ///   - metrics: Grid sizes.
    private func resizeGesture(_ card: HomeCard, edge: HomeResizeEdge, metrics: HomeGridMetrics) -> some Gesture {
        // A plain drag, measured in the grid.
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            // Grow or shrink by whole cells.
            .onChanged { value in
                // The saved layout.
                let layout = HomeLayout.decode(settings[HomeSettings.layout])
                // The size at the start of the drag.
                let start = resizing?.startSpan ?? layout.span(of: card, columns: metrics.columns)
                // Away from the card's beginning.
                let outward = direction == .rightToLeft ? -value.translation.width : value.translation.width
                // Whole columns dragged, unless only rows move.
                let columns =
                    edge == .bottom ? 0 : Int((outward / (metrics.cellWidth + HomeGrid.spacing)).rounded())
                // Whole rows dragged, unless only columns move.
                let rows =
                    edge == .trailing
                    ? 0 : Int((value.translation.height / (metrics.rowHeight + HomeGrid.spacing)).rounded())
                // The new size, within the card's limits and the grid's width.
                let span = HomeCardSpan(
                    columns: min(start.columns + columns, metrics.columns), rows: start.rows + rows
                ).clamped(minimum: card.minimumSpan, maximum: card.maximumSpan)
                // Show it live.
                resizing = ResizeState(id: card.id, startSpan: start, span: span)
            }
            // Save the new size.
            .onEnded { _ in
                // The size reached.
                if let resizing, resizing.id == card.id {
                    // The saved layout.
                    var layout = HomeLayout.decode(settings[HomeSettings.layout])
                    // Record the size.
                    layout.resize(card, to: resizing.span)
                    // Persist it.
                    settings[HomeSettings.layout] = layout.encoded
                }
                // Done.
                resizing = nil
            }
    }

    /// The right-click menu: preset sizes and "Remove from Home".
    /// - Parameter card: The card.
    @ViewBuilder
    private func cardMenu(_ card: HomeCard) -> some View {
        // Preset sizes the card allows.
        let presets = [HomeCardSpan.small, .wide, .tall, .large].filter {
            // Only sizes within its limits.
            $0.clamped(minimum: card.minimumSpan, maximum: card.maximumSpan) == $0
        }
        // Only offer a choice when there is one.
        if presets.count > 1 {
            // One button per size.
            ForEach(presets, id: \.self) { preset in
                // "Size 2×1".
                Button(String(localized: "Size \(preset.description)", bundle: .texts)) {
                    // The saved layout.
                    var layout = HomeLayout.decode(settings[HomeSettings.layout])
                    // Record the size.
                    layout.resize(card, to: preset)
                    // Persist it.
                    settings[HomeSettings.layout] = layout.encoded
                }
            }
            // Separate sizes from removal.
            Divider()
        }
        // Take the card off Home; Settings → Home brings it back.
        Button(String(localized: "Remove from Home", bundle: .texts)) {
            // The saved layout.
            var layout = HomeLayout.decode(settings[HomeSettings.layout])
            // Hide the card.
            layout.setShown(card, false)
            // Persist it.
            settings[HomeSettings.layout] = layout.encoded
        }
    }
}

/// A card's background, its content and the resize strips along its right and bottom edges.
struct HomeCardChrome<ResizeGesture: Gesture>: View {
    /// The card.
    let card: HomeCard
    /// Its current size.
    let span: HomeCardSpan
    /// Whether it's being dragged.
    let isLifted: Bool
    /// The resize gesture for an edge.
    let resizeGesture: (HomeResizeEdge) -> ResizeGesture

    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// The system's Reduce Motion setting.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the pointer is over the card, which shows the corner grip.
    @State private var isHovered = false

    /// The rounded card.
    var body: some View {
        // The card's own content.
        card.content(span)
            // Room inside the rounded edge.
            .padding(8)
            // Fill the cells.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // A faint panel behind the content, a little brighter in hand.
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(isLifted ? 0.13 : 0.07))
            )
            // Solid while in hand, so the cards underneath don't show through.
            .background {
                // The island's own black.
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandPalette.background)
                    // Only in hand: a resting card shows the island's own fill.
                    .opacity(isLifted ? 1 : 0)
                    // There at once, and gone only after the card has glided into its place.
                    .animation(isLifted || reduceMotion ? nil : .easeOut(duration: 0.15).delay(0.3), value: isLifted)
            }
            // A hairline edge.
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.subtle, lineWidth: 0.5))
            // Keep content inside the rounded shape.
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            // The right edge resizes columns.
            .overlay(alignment: .trailing) {
                // A thin invisible strip.
                Color.clear.frame(width: 6).contentShape(Rectangle()).highPriorityGesture(resizeGesture(.trailing))
            }
            // The bottom edge resizes rows.
            .overlay(alignment: .bottom) {
                // A thin invisible strip.
                Color.clear.frame(height: 6).contentShape(Rectangle()).highPriorityGesture(resizeGesture(.bottom))
            }
            // The corner resizes both and shows a grip on hover.
            .overlay(alignment: .bottomTrailing) {
                // Two short diagonal strokes.
                Image(systemName: "arrow.down.right")
                    // Tiny.
                    .font(.system(size: 8, weight: .bold))
                    // Faint.
                    .foregroundStyle(theme.secondary)
                    // A comfortable target.
                    .frame(width: 14, height: 14)
                    // Visible only on hover.
                    .opacity(isHovered ? 1 : 0)
                    // The whole square catches the drag.
                    .contentShape(Rectangle())
                    // Corner drags resize both ways.
                    .highPriorityGesture(resizeGesture(.corner))
                    // Named for VoiceOver.
                    .accessibilityLabel(Text("Resize \(card.title)", bundle: .texts))
            }
            // Lift the card in hand a little.
            .scaleEffect(isLifted ? 1.03 : 1)
            // With a soft shadow.
            .shadow(color: .black.opacity(isLifted ? 0.4 : 0), radius: 8, y: 3)
            // Up and down smoothly, unless Reduce Motion is on.
            .animation(reduceMotion ? nil : .spring(duration: 0.2), value: isLifted)
            // Track the pointer for the grip.
            .onHover { isHovered = $0 }
            // VoiceOver reads the card's name first.
            .accessibilityElement(children: .contain)
            // The name.
            .accessibilityLabel(Text(card.title))
    }
}

/// The empty outline where a dragged card will land.
struct HomeDropSlot: View {
    /// The slot's place in the grid.
    let frame: CGRect

    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A dashed, faintly filled card shape.
    var body: some View {
        // The same corners as a card.
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            // Soft dashes set it apart from real cards.
            .strokeBorder(theme.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            // Barely there.
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
            // Exactly the card's cells.
            .frame(width: frame.width, height: frame.height)
            // At its place.
            .offset(x: frame.minX, y: frame.minY)
            // Fades in and out with the drag.
            .transition(.opacity)
            // Never in the way of the pointer.
            .allowsHitTesting(false)
            // VoiceOver has nothing to say about it.
            .accessibilityHidden(true)
    }
}

/// What Home shows before any card is on it.
struct HomeEmptyView: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// An icon and two lines.
    var body: some View {
        // Centered column.
        VStack(spacing: 6) {
            // The Home symbol.
            Image(systemName: "rectangle.3.group")
                // Large and dim.
                .font(.system(size: 22, weight: .light))
                // Dimmed.
                .foregroundStyle(theme.secondary)
            // The headline.
            Text("Nothing on Home yet", bundle: .texts)
                // Body size, semibold.
                .font(theme.font(.body).weight(.semibold))
            // How to add cards.
            Text(
                "Cards appear here when you turn on features such as Calendar, Weather or World Clock. Click to choose them in Settings.",
                bundle: .texts
            )
            // Caption size.
            .font(theme.font(.caption))
            // Dimmed.
            .foregroundStyle(theme.secondary)
            // Centered lines.
            .multilineTextAlignment(.center)
        }
        // Fill the tab, centered.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Keep long lines off the edges.
        .padding(.horizontal, 24)
        // There.
        .opensSettings(at: HomeFeature.settingsPlace("cards"))
    }
}
