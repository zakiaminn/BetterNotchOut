// AppKit provides the view whose place on screen is read, and app icons.
import AppKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Windows tab: whose window will move, and a tile per zone (WIN-01).
struct WindowSnappingTabView: View {
    /// What to show.
    let model: WindowSnappingModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The target's name, then the tiles.
    var body: some View {
        // Stacked from the top.
        VStack(alignment: .leading, spacing: 8) {
            // Whose window.
            header
            // The tiles, scrolling when there are many.
            ScrollView(.vertical) {
                // Evenly wide columns.
                LazyVGrid(columns: columns, spacing: 8) {
                    // One per zone.
                    ForEach(model.shownZones) { zone in
                        // Its tile.
                        SnapTile(zone: zone, model: model)
                    }
                }
            }
            // No bar over the tiles.
            .scrollIndicators(.never)
        }
        // Away from the edges.
        .padding(.horizontal, 12)
        // A little less above and below.
        .padding(.vertical, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The columns the user asked for.
    private var columns: [GridItem] {
        // Between 2 and 8.
        let count = min(max(Int(model.settings[WindowSnappingSettings.tilesPerRow]), 2), 8)
        // Equal widths.
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    /// One line saying what the tiles will do.
    private var header: some View {
        // Icon and text.
        HStack(spacing: 6) {
            // The app's own icon.
            if model.isAllowed, !model.isDragging, let path = model.front?.path {
                // From Finder's cache.
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    // Scalable.
                    .resizable()
                    // As tall as the text.
                    .frame(width: 14, height: 14)
                    // The name says it.
                    .accessibilityHidden(true)
            }
            // The sentence.
            Text(headline)
                // Small.
                .font(theme.font(.caption))
                // Quiet.
                .foregroundStyle(theme.secondary)
                // One line.
                .lineLimit(1)
                // To the permission, while it's missing.
                .opensSettings(
                    at: model.isAllowed ? nil : WindowSnappingFeature.settingsPlace("permission.accessibility"))
        }
    }

    /// The header's sentence.
    private var headline: String {
        // Nothing works without it.
        guard model.isAllowed else {
            // Where to fix it.
            return String(
                localized: "Click to allow Accessibility in Settings, to snap windows.", bundle: .texts)
        }
        // Mid-drag.
        if model.isDragging { return String(localized: "Drop the window on a tile.", bundle: .texts) }
        // Nothing in front.
        guard let name = model.front?.name, !name.isEmpty else {
            // Ask for one.
            return String(localized: "Bring a window to the front, then choose a tile.", bundle: .texts)
        }
        // Whose window moves.
        return String(localized: "Snap \(name)", bundle: .texts)
    }
}

/// One tile: a small screen with the zone filled in.
struct SnapTile: View {
    /// The zone.
    let zone: SnapZone
    /// Where to send clicks and register the tile's place.
    let model: WindowSnappingModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over it.
    @State private var isHovered = false

    /// Whether it's lit, by the pointer or a dragged window.
    private var isLit: Bool {
        // Either.
        isHovered || model.highlighted == zone.id
    }

    /// The drawing and its name.
    var body: some View {
        // Clicking snaps the front window.
        Button {
            // To this zone.
            model.snap(zone)
        } label: {
            // Picture over text.
            VStack(spacing: 4) {
                // The small screen.
                ZoneIcon(zone: zone, fill: isLit ? theme.accent : theme.secondary)
                    // Shaped like a screen.
                    .frame(width: 44, height: 28)
                // Its name.
                Text(verbatim: SnapZones.title(of: zone))
                    // Small.
                    .font(theme.font(.caption))
                    // Brighter when lit.
                    .foregroundStyle(isLit ? theme.primary : theme.secondary)
                    // One line.
                    .lineLimit(1)
                    // A long name shrinks a little first.
                    .minimumScaleFactor(0.8)
            }
            // Room to aim at.
            .padding(.vertical, 6)
            // As wide as the column.
            .frame(maxWidth: .infinity)
            // Its background.
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isLit ? theme.accent.opacity(0.25) : theme.subtle)
            )
            // All of it is clickable.
            .contentShape(Rectangle())
        }
        // No button chrome.
        .buttonStyle(.plain)
        // Lit while pointed at.
        .onHover { isHovered = $0 }
        // Knows where it is on screen, for windows dropped on it.
        .background(TilePlaceReader(id: zone.id, model: model))
        // Only useful when allowed.
        .disabled(!model.isAllowed)
        // What it does.
        .accessibilityLabel(Text("Snap to \(SnapZones.title(of: zone))", bundle: .texts))
    }
}

/// A small screen with a zone filled in.
struct ZoneIcon: View {
    /// The zone.
    let zone: SnapZone
    /// The fill's color.
    let fill: Color

    /// Outline and fill.
    var body: some View {
        // Sized to fit.
        GeometryReader { proxy in
            // The zone's rectangle, inside the outline.
            let area = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 2.5, dy: 2.5)
            // Over each other.
            ZStack(alignment: .topLeading) {
                // The screen.
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    // A thin edge.
                    .strokeBorder(fill.opacity(0.55), lineWidth: 1)
                // The zone.
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    // Filled.
                    .fill(fill.opacity(0.9))
                    // Its share of the screen.
                    .frame(width: max(2, area.width * zone.width - 1), height: max(2, area.height * zone.height - 1))
                    // In its place.
                    .offset(x: area.minX + area.width * zone.x + 0.5, y: area.minY + area.height * zone.y + 0.5)
            }
        }
        // The screen's left is on the left.
        .keepsLeftOnLeft()
        // The name says it.
        .accessibilityHidden(true)
    }
}

/// An invisible view behind a tile, so its place on screen can be asked for during a drag.
private struct TilePlaceReader: NSViewRepresentable {
    /// The zone's ID.
    let id: String
    /// Who asks.
    let model: WindowSnappingModel

    /// Makes the view and registers it.
    /// - Parameter context: SwiftUI's context.
    func makeNSView(context: Context) -> NSView {
        // Draws nothing.
        let view = NSView()
        // Known by its zone.
        model.register(view, for: id)
        // Ready.
        return view
    }

    /// Registers the view again when the tile shows another zone.
    /// - Parameters:
    ///   - view: The view.
    ///   - context: SwiftUI's context.
    func updateNSView(_ view: NSView, context: Context) {
        // Known by its zone.
        model.register(view, for: id)
    }
}
