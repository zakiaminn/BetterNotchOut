// AppKit provides the pointer location for corner dragging.
import AppKit
// NotchUI provides the theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The open panel: the notch row (tabs or title on the left, header buttons on the right), an
/// optional tab row above or below the content, and the selected tab's content (CORE-07, CORE-08).
struct OpenPanelView: View {
    /// The island (selected tab, pinning, resizing).
    let island: IslandController
    /// The shared services.
    let services: IslandServices
    /// Sizes for this display.
    let layout: IslandLayout
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// Rows stacked top to bottom.
    var body: some View {
        // How the bar divides the width.
        let bar = services.tabBarGeometry(for: layout)
        // Which tabs go where.
        let arrangement = services.arrangement(barCapacity: bar.capacity)
        // The tab to show.
        let selectedID = Self.resolvedSelection(island.selectedTabID, in: arrangement)
        // The body's size (inside the flares).
        let body = layout.bodySize(for: .open)
        // The flares on each side of a notch-hugging island.
        let flare = layout.style == .notch ? layout.topRadius(for: .open) : 0
        // Top to bottom.
        VStack(spacing: 0) {
            // The notch row.
            HStack(spacing: 0) {
                // The left wing: the tabs beside the notch, or the tab's name.
                Group {
                    // Tabs beside the notch.
                    if bar.placement == .besideNotch {
                        // The bar.
                        tabBar(arrangement, selectedID: selectedID, geometry: bar)
                    } else {
                        // The current tab's name.
                        Text(title(of: selectedID, in: arrangement))
                            // Header type.
                            .font(theme.font(.header))
                            // Dimmed.
                            .foregroundStyle(theme.secondary)
                            // One line.
                            .lineLimit(1)
                    }
                }
                // The wing's width, content to the left.
                .frame(width: bar.wingWidth, alignment: .leading)
                // The notch gap.
                Spacer(minLength: layout.headerGap)
                // The right wing: header buttons.
                HeaderButtonsView(island: island, services: services, geometry: bar)
                    // The wing's width, content to the right.
                    .frame(width: bar.wingWidth, alignment: .trailing)
            }
            // Exactly the notch row's height.
            .frame(height: layout.notchRowHeight)
            // Inner padding.
            .padding(.horizontal, TabBarGeometry.sidePadding)
            // The tab row under the notch row.
            if bar.placement == .header {
                // Centered tabs.
                tabBar(arrangement, selectedID: selectedID, geometry: bar)
                    // The row's height.
                    .frame(height: layout.tabBarRowHeight)
            }
            // The content.
            content(selectedID: selectedID, arrangement: arrangement)
                // Take the remaining space.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Inner padding.
                .padding(.horizontal, TabBarGeometry.sidePadding)
                // Breathing room above the rounded bottom, less when the dock is below.
                .padding(.bottom, bar.placement == .dock ? 2 : TabBarGeometry.bottomPadding)
            // The dock along the bottom.
            if bar.placement == .dock {
                // Centered tabs.
                tabBar(arrangement, selectedID: selectedID, geometry: bar)
                    // The row's height.
                    .frame(height: layout.tabBarRowHeight)
                    // Clear the rounded bottom.
                    .padding(.bottom, TabBarGeometry.dockPadding)
            }
        }
        // Always the full open body size, so nothing reflows while the shape animates.
        .frame(width: body.width, height: body.height, alignment: .top)
        // The corner handle for sizing this tab (CORE-07).
        .overlay(alignment: .bottomTrailing) {
            // Drag to resize; double-click to reset.
            PanelResizeHandle(
                island: island, services: services, layout: layout, tabID: selectedID,
                // Only the space no tab uses.
                margin: CGSize(
                    width: TabBarGeometry.sidePadding,
                    height: bar.placement == .dock ? TabBarGeometry.dockPadding : TabBarGeometry.bottomPadding))
        }
        // Clear the flares.
        .padding(.horizontal, flare)
        // White content on the island.
        .foregroundStyle(theme.primary)
    }

    /// The tab bar for the current arrangement.
    /// - Parameters:
    ///   - arrangement: Which tabs go where.
    ///   - selectedID: The tab showing.
    ///   - geometry: Button sizes.
    private func tabBar(_ arrangement: TabArrangement, selectedID: String?, geometry: TabBarGeometry) -> some View {
        // The bar.
        TabBarView(
            tabs: arrangement.bar, showsAllTools: arrangement.showsAllTools, selectedID: selectedID,
            showLabels: services.settings[TabSettings.showLabels], buttonWidth: geometry.buttonWidth,
            services: services, select: { island.selectTab($0) })
    }

    /// The selected tab's content, the All Tools grid, or the empty state.
    /// - Parameters:
    ///   - selectedID: The tab showing.
    ///   - arrangement: Which tabs go where.
    @ViewBuilder
    private func content(selectedID: String?, arrangement: TabArrangement) -> some View {
        // The All Tools grid.
        if selectedID == TabArrangement.allToolsID {
            // Every tab not in the bar.
            AllToolsView(tabs: arrangement.allTools, services: services, select: { island.selectTab($0) })
        } else if let tab = arrangement.ordered.first(where: { $0.id == selectedID }) {
            // Built only while visible.
            tab.content()
        } else {
            // Nothing enabled yet.
            EmptyTabsView(actions: services.actions)
        }
    }

    /// The name shown in the notch row when the tabs live in their own row.
    /// - Parameters:
    ///   - selectedID: The tab showing.
    ///   - arrangement: Which tabs go where.
    private func title(of selectedID: String?, in arrangement: TabArrangement) -> String {
        // All Tools has its own name.
        if selectedID == TabArrangement.allToolsID { return String(localized: "All Tools", bundle: .texts) }
        // Otherwise the tab's title, or nothing.
        return arrangement.ordered.first { $0.id == selectedID }?.title ?? ""
    }

    /// The tab to show: the island's choice when it's still in the island, else the first bar tab.
    /// - Parameters:
    ///   - selectedID: The island's choice.
    ///   - arrangement: Which tabs go where.
    static func resolvedSelection(_ selectedID: String?, in arrangement: TabArrangement) -> String? {
        // All Tools is valid while it shows.
        if selectedID == TabArrangement.allToolsID && arrangement.showsAllTools { return selectedID }
        // A tab still in the island.
        if let selectedID, arrangement.ordered.contains(where: { $0.id == selectedID }) { return selectedID }
        // The first bar tab, then All Tools, then nothing.
        return arrangement.bar.first?.id ?? (arrangement.showsAllTools ? TabArrangement.allToolsID : nil)
    }
}

/// A row of tab buttons, with All Tools at the end when it has tabs (CORE-07).
struct TabBarView: View {
    /// The bar's tabs.
    let tabs: [IslandTab]
    /// Whether to add the All Tools button.
    let showsAllTools: Bool
    /// The tab showing.
    let selectedID: String?
    /// Whether buttons show names.
    let showLabels: Bool
    /// One button's width.
    let buttonWidth: CGFloat
    /// The shared services, for the right-click menu.
    let services: IslandServices
    /// Selects a tab.
    let select: (String) -> Void

    /// The buttons side by side.
    var body: some View {
        // Side by side.
        HStack(spacing: TabBarGeometry.spacing) {
            // One button per tab.
            ForEach(tabs) { tab in
                // The button.
                TabBarButton(
                    title: tab.title, systemImage: tab.systemImage, isSelected: tab.id == selectedID,
                    showLabel: showLabels, width: buttonWidth
                ) {
                    // Show the tab.
                    select(tab.id)
                }
                // Right-click: move it to All Tools or the menu bar.
                .contextMenu { TabContextMenu(tabID: tab.id, services: services) }
            }
            // All Tools last.
            if showsAllTools {
                // Highlighted while it or one of its tabs shows.
                let isSelected =
                    selectedID == TabArrangement.allToolsID
                    || (selectedID.map { id in !tabs.contains { $0.id == id } } ?? false)
                // The button.
                TabBarButton(
                    title: String(localized: "All Tools", bundle: .texts), systemImage: "square.grid.2x2",
                    isSelected: isSelected, showLabel: showLabels, width: buttonWidth
                ) {
                    // Show the grid.
                    select(TabArrangement.allToolsID)
                }
            }
        }
    }
}

/// The right-click menu on a tab (CORE-07).
struct TabContextMenu: View {
    /// The tab.
    let tabID: String
    /// The shared services.
    let services: IslandServices

    /// Favorite toggle and Move to Menu Bar.
    var body: some View {
        // In or out of the bar.
        if services.isFavorite(tabID) {
            // Move it to All Tools.
            Button(String(localized: "Move to All Tools", bundle: .texts)) {
                // Save.
                services.setFavorite(tabID, false)
            }
        } else {
            // Move it to the bar.
            Button(String(localized: "Add to Favorites", bundle: .texts)) {
                // Save.
                services.setFavorite(tabID, true)
            }
        }
        // Out of the island into its own menu bar item.
        Button(String(localized: "Move to Menu Bar", bundle: .texts)) {
            // Save.
            services.setInMenuBar(tabID, true)
        }
    }
}

/// One tab button: an icon, or an icon and a name.
struct TabBarButton: View {
    /// The tab's name.
    let title: String
    /// SF Symbol name.
    let systemImage: String
    /// Whether it's the one showing.
    let isSelected: Bool
    /// Whether to show the name.
    let showLabel: Bool
    /// The button's width.
    let width: CGFloat
    /// Selects it.
    let action: () -> Void
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// An icon (and name) in a capsule when selected.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // Icon and name.
            HStack(spacing: 4) {
                // The symbol.
                Image(systemName: systemImage)
                // The name, when wanted.
                if showLabel {
                    // One line.
                    Text(title).lineLimit(1)
                }
            }
            // Header type.
            .font(theme.font(.header))
            // A comfortable hit target.
            .frame(width: width, height: 24 * theme.layoutScale)
            // The selected tab gets a subtle capsule.
            .background(Capsule().fill(isSelected ? theme.subtle : .clear))
            // Dim the others.
            .foregroundStyle(isSelected ? theme.primary : theme.secondary)
            // The whole frame is clickable.
            .contentShape(Rectangle())
        }
        // No system button chrome.
        .buttonStyle(.plain)
        // The name on hover when it isn't shown.
        .help(showLabel ? "" : title)
        // VoiceOver label.
        .accessibilityLabel(Text(title))
        // VoiceOver knows which one is showing.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The header buttons on the right wing (CORE-08).
struct HeaderButtonsView: View {
    /// The island the buttons act on.
    let island: IslandController
    /// The shared services.
    let services: IslandServices
    /// How much room there is.
    let geometry: TabBarGeometry

    /// The chosen buttons in order, and a menu with those that don't fit.
    var body: some View {
        // What a button acts on.
        let context = IslandButtonContext(island: island, actions: services.actions)
        // Whether to show names on hover.
        let hoverLabels = services.settings[TabSettings.headerHoverLabels]
        // The chosen ones.
        let buttons = services.visibleHeaderButtons
        // Those with a place of their own.
        let shown = geometry.headerButtonsShown(of: buttons.count)
        // Side by side.
        HStack(spacing: TabBarGeometry.headerButtonSpacing) {
            // One per chosen button.
            ForEach(buttons.prefix(shown)) { button in
                // The button.
                HeaderButtonView(button: button, context: context, showsHoverLabel: hoverLabels)
            }
            // The others.
            if shown < buttons.count {
                // In a menu.
                MoreButtonsMenu(buttons: Array(buttons.dropFirst(shown)), context: context)
            }
        }
    }
}

/// The header buttons that don't fit beside the notch, in a menu at the end of the row.
struct MoreButtonsMenu: View {
    /// The buttons.
    let buttons: [IslandHeaderButton]
    /// What they act on.
    let context: IslandButtonContext
    /// Whether the pointer is over it.
    @State private var isHovering = false
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// Three dots that open the menu.
    var body: some View {
        // Whether something in it is on.
        let active = buttons.contains { $0.isActive(context) }
        // The system's menu.
        Menu {
            // One item per button.
            ForEach(buttons) { button in
                // Checked while it's on, and the same as a click on the button.
                Toggle(isOn: Binding(get: { button.isActive(context) }, set: { _ in button.action(context) })) {
                    // Icon and name.
                    Label(button.title, systemImage: button.systemImage)
                }
            }
        } label: {
            // Three dots.
            Image(systemName: "ellipsis")
                // Header type.
                .font(theme.font(.header))
                // Like the buttons beside it.
                .foregroundStyle(active ? theme.accent : (isHovering ? theme.primary : theme.secondary))
                // As large as they are.
                .frame(
                    width: TabBarGeometry.headerButtonWidth * theme.layoutScale, height: 24 * theme.layoutScale
                )
                // The whole frame is clickable.
                .contentShape(Rectangle())
        }
        // Drawn as it is, without a bezel.
        .menuStyle(.button).buttonStyle(.plain)
        // Without an arrow.
        .menuIndicator(.hidden)
        // No wider than its label.
        .fixedSize()
        // Track the pointer.
        .onHover { isHovering = $0 }
        // The name on hover.
        .help(Text("More buttons", bundle: .texts))
        // VoiceOver label.
        .accessibilityLabel(Text("More buttons", bundle: .texts))
    }
}

/// One header button, with its name under it while hovered (CORE-08).
struct HeaderButtonView: View {
    /// The button.
    let button: IslandHeaderButton
    /// What it acts on.
    let context: IslandButtonContext
    /// Whether to show the name on hover.
    let showsHoverLabel: Bool
    /// Whether the pointer is over it.
    @State private var isHovering = false
    /// Set when the button has been held long enough to run its hold action on release.
    @State private var didHold = false
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// An icon, highlighted when active.
    var body: some View {
        // Whether it's on (a pinned pin).
        let active = button.isActive(context)
        // A plain button.
        Button {
            // Released after a hold: run the hold action instead of the click.
            if didHold, let holdAction = button.holdAction {
                // Ready for the next click.
                didHold = false
                // Run it.
                holdAction(context)
                // Skip the click.
                return
            }
            // Run it.
            button.action(context)
        } label: {
            // The symbol, or its active variant.
            Image(systemName: active ? (button.activeSystemImage ?? button.systemImage) : button.systemImage)
                // Header type.
                .font(theme.font(.header))
                // Accent when active, dimmed otherwise, brighter on hover.
                .foregroundStyle(active ? theme.accent : (isHovering ? theme.primary : theme.secondary))
                // A comfortable hit target.
                .frame(width: TabBarGeometry.headerButtonWidth * theme.layoutScale, height: 24 * theme.layoutScale)
                // The whole frame is clickable.
                .contentShape(Rectangle())
        }
        // No system button chrome.
        .buttonStyle(.plain)
        // Holding a button that has a hold action arms it for the release.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                // Only buttons with a hold action.
                didHold = button.holdAction != nil
            }
        )
        // Track the pointer; leaving disarms a hold released elsewhere.
        .onHover { hovering in
            // Remember the hover.
            isHovering = hovering
            // A hold released outside the button shouldn't fire on the next click.
            if !hovering { didHold = false }
        }
        // The name, just under the button, while hovered.
        .overlay(alignment: .bottom) {
            // Only when wanted.
            if showsHoverLabel && isHovering {
                // The name.
                Text(button.title)
                    // Caption type.
                    .font(theme.font(.caption))
                    // One line.
                    .lineLimit(1)
                    // Fixed to its own width.
                    .fixedSize()
                    // Pill padding.
                    .padding(.horizontal, 6)
                    // Pill padding.
                    .padding(.vertical, 2)
                    // A dark pill behind it.
                    .background(Capsule().fill(Color.black.opacity(0.85)))
                    // Below the button.
                    .offset(y: 20 * theme.layoutScale)
                    // Never steals clicks.
                    .allowsHitTesting(false)
            }
        }
        // VoiceOver label.
        .accessibilityLabel(Text(button.title))
        // VoiceOver knows when it's on.
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Every tab that isn't in the bar, as a grid (CORE-07).
struct AllToolsView: View {
    /// The tabs.
    let tabs: [IslandTab]
    /// The shared services, for the right-click menu.
    let services: IslandServices
    /// Selects a tab.
    let select: (String) -> Void
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// A scrolling grid of icons with names.
    var body: some View {
        // Scrolls when there are many.
        ScrollView {
            // As many columns as fit.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76 * theme.layoutScale), spacing: 8)], spacing: 8) {
                // One cell per tab.
                ForEach(tabs) { tab in
                    // A plain button.
                    Button {
                        // Show the tab.
                        select(tab.id)
                    } label: {
                        // Icon over name.
                        VStack(spacing: 4) {
                            // The symbol.
                            Image(systemName: tab.systemImage)
                                // A little larger than header icons.
                                .font(.system(size: 18 * theme.layoutScale))
                            // The name.
                            Text(tab.title)
                                // Caption type.
                                .font(theme.font(.caption))
                                // One line.
                                .lineLimit(1)
                        }
                        // Fill the cell.
                        .frame(maxWidth: .infinity, minHeight: 54 * theme.layoutScale)
                        // A subtle tile.
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.subtle))
                        // The whole tile is clickable.
                        .contentShape(Rectangle())
                    }
                    // No system button chrome.
                    .buttonStyle(.plain)
                    // Right-click: back to favorites or to the menu bar.
                    .contextMenu { TabContextMenu(tabID: tab.id, services: services) }
                }
            }
            // Space from the edges.
            .padding(.vertical, 6)
        }
        // No scroll indicators on the island.
        .scrollIndicators(.never)
    }
}

/// The corner handle that sizes the panel for the current tab (CORE-07).
///
/// It follows the pointer's screen position rather than the gesture's own translation, because the
/// window grows around the handle while it's dragged. It only takes clicks in the margin around the
/// tab's content, so it never covers a button in the tab's corner.
struct PanelResizeHandle: View {
    /// The island being resized.
    let island: IslandController
    /// The shared services.
    let services: IslandServices
    /// Sizes for this display.
    let layout: IslandLayout
    /// The tab whose size is saved.
    let tabID: String?
    /// The space between a tab's content and the panel's right and bottom edges.
    let margin: CGSize
    /// The pointer position and panel size when the drag began.
    @State private var dragStart: (pointer: CGPoint, size: CGSize)?
    /// Whether the pointer is over the handle.
    @State private var isHovering = false
    /// The theme.
    @Environment(\.islandTheme) private var theme
    /// Which way the language is read.
    @Environment(\.layoutDirection) private var direction

    /// A short curve along the rounded corner.
    var body: some View {
        // The grip.
        GripShape(cornerRadius: layout.bottomRadius(for: .open))
            // A thin, round-ended stroke.
            .stroke(
                isHovering ? theme.primary : theme.secondary.opacity(0.6),
                style: StrokeStyle(lineWidth: 2, lineCap: .round)
            )
            // Far enough along both edges to grab easily.
            .frame(width: 44, height: 44)
            // Only the margin is draggable.
            .contentShape(CornerMargin(margin: margin))
            // Track the pointer.
            .onHover { isHovering = $0 }
            // A double-click goes back to the default size.
            .onTapGesture(count: 2) { reset() }
            // Dragging resizes.
            .gesture(DragGesture(minimumDistance: 2).onChanged { _ in dragChanged() }.onEnded { _ in dragEnded() })
            // Only while a tab is showing.
            .opacity(tabID == nil ? 0 : 1)
            // VoiceOver label.
            .accessibilityLabel(Text("Resize panel", bundle: .texts))
    }

    /// Follows the pointer during a drag.
    private func dragChanged() {
        // Where the pointer is on screen (y grows up).
        let pointer = NSEvent.mouseLocation
        // The start of the drag.
        let start =
            dragStart ?? (pointer, CGSize(width: layout.bodySize(for: .open).width, height: layout.openContentHeight))
        // Remember it on the first change.
        if dragStart == nil { dragStart = start }
        // The grip is at the end of the line: on the right, or on the left in Arabic.
        let outward = direction == .rightToLeft ? start.pointer.x - pointer.x : pointer.x - start.pointer.x
        // The panel is centered, so each point outward widens it by two.
        let width = start.size.width + 2 * outward
        // Dragging down (y falls) makes it taller.
        let height = start.size.height + (start.pointer.y - pointer.y)
        // Clamp to the allowed sizes.
        let size = CGSize(
            width: DisplayCoordinator.clamp(width, AppearanceSettings.panelWidthRange),
            height: DisplayCoordinator.clamp(height, AppearanceSettings.panelHeightRange))
        // Show it.
        island.setResizeOverride(size)
    }

    /// Saves the dragged size for the tab.
    private func dragEnded() {
        // Forget the start.
        dragStart = nil
        // The size dragged out, and the tab it belongs to.
        guard let size = island.resizeOverride, let tabID else { return }
        // Save the width first; the override still wins, so nothing jumps.
        services.settings[TabSettings.width(forTab: tabID)] = Double(size.width)
        // Then the height.
        services.settings[TabSettings.height(forTab: tabID)] = Double(size.height)
        // Drop the override; the saved size is the same.
        island.setResizeOverride(nil)
    }

    /// Clears the tab's own size.
    private func reset() {
        // Only with a tab.
        guard let tabID else { return }
        // Back to the default width.
        services.settings[TabSettings.width(forTab: tabID)] = 0
        // Back to the default height.
        services.settings[TabSettings.height(forTab: tabID)] = 0
    }
}

/// A short curve just inside the panel's rounded bottom-right corner.
struct GripShape: Shape {
    /// The panel's corner radius.
    let cornerRadius: CGFloat
    /// How far inside the panel's edge the curve runs.
    static let inset: CGFloat = 5

    /// The middle of the corner's curve, moved inward.
    /// - Parameter rect: The square in the panel's corner.
    func path(in rect: CGRect) -> Path {
        // The same center as the panel's corner, so the gap to the edge is even.
        let radius = max(4, cornerRadius - Self.inset)
        // How far that center is from both edges.
        let distance = Self.inset + radius
        // An empty path.
        var path = Path()
        // From near the right edge around to near the bottom edge.
        path.addArc(
            center: CGPoint(x: rect.maxX - distance, y: rect.maxY - distance), radius: radius,
            startAngle: .degrees(20), endAngle: .degrees(70), clockwise: false)
        // Hand it back.
        return path
    }
}

/// The margins along the right and bottom edges, without the tab's content between them.
struct CornerMargin: Shape {
    /// The right margin's width and the bottom margin's height.
    let margin: CGSize

    /// Two strips that meet in the corner.
    /// - Parameter rect: The square in the panel's corner.
    func path(in rect: CGRect) -> Path {
        // An empty path.
        var path = Path()
        // The strip along the right edge.
        path.addRect(CGRect(x: rect.maxX - margin.width, y: rect.minY, width: margin.width, height: rect.height))
        // The strip along the bottom, up to the first.
        path.addRect(
            CGRect(x: rect.minX, y: rect.maxY - margin.height, width: rect.width - margin.width, height: margin.height))
        // Hand it back.
        return path
    }
}

/// What the content area shows before any feature adds a tab.
struct EmptyTabsView: View {
    /// App-level actions.
    let actions: IslandActions
    /// The theme.
    @Environment(\.islandTheme) private var theme

    /// A short explanation and a way into Settings.
    var body: some View {
        // Centered column.
        VStack(spacing: 6) {
            // A quiet placeholder glyph.
            Image(systemName: "square.grid.2x2")
                // Light and large.
                .font(.system(size: 22 * theme.layoutScale, weight: .light))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Space below it.
                .padding(.bottom, 2)
            // The headline.
            Text("No tabs yet", bundle: .texts)
                // Semibold body.
                .font(theme.font(.body).weight(.semibold))
            // The explanation.
            Text("Turn on features in Settings and their tabs show up here.", bundle: .texts)
                // Small.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
            // The way into Settings.
            Button {
                // Open the Settings window on the features page.
                actions.openSettings(CorePageID.features)
            } label: {
                // Label text.
                Text("Open Settings", bundle: .texts)
                    // Small and semibold.
                    .font(theme.font(.caption).weight(.semibold))
                    // Pill padding.
                    .padding(.horizontal, 12)
                    // Pill padding.
                    .padding(.vertical, 5)
                    // A subtle pill.
                    .background(Capsule().fill(theme.subtle))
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
