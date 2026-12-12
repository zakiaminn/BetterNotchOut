// AppKit provides the views whose places on screen are read.
import AppKit
// NotchKit provides the settings and screens.
import NotchKit
// Observation redraws the tab.
import Observation

/// The snapping settings (WIN-01, WIN-02).
enum WindowSnappingSettings {
    /// Open the tiles when a window is dragged to the notch.
    static let dragToNotch = SettingKey<Bool>("windowSnapping.dragToNotch", default: true)
    /// Tiles per row.
    static let tilesPerRow = SettingKey<Double>("windowSnapping.tilesPerRow", default: 5)
    /// The space around and between windows, in points.
    static let gap = SettingKey<Double>("windowSnapping.gap", default: 0)
    /// The user's zones as JSON; empty for the built-in ones.
    static let zones = SettingKey<String>("windowSnapping.zones", default: "")
}

/// What the Windows tab shows, and where its tiles are on screen.
@MainActor
@Observable
final class WindowSnappingModel {
    /// Where the zones are kept.
    @ObservationIgnored let settings: SettingsStore
    /// The app whose window the tiles act on.
    var front: OtherApp?
    /// The tile under a dragged window.
    var highlighted: String?
    /// Whether a window is being dragged to the tiles.
    var isDragging = false
    /// Whether Accessibility is granted.
    var isAllowed = false
    /// Snaps the front window; set by the feature.
    @ObservationIgnored var snap: @MainActor (SnapZone) -> Void = { _ in }
    /// The tiles' views, by zone.
    @ObservationIgnored private var tiles: [String: WeakView] = [:]
    /// Fixed tile places for tests, in global top-left points.
    @ObservationIgnored var fixedTiles: [String: CGRect]?

    /// Creates the model.
    /// - Parameter settings: Where the zones are kept.
    init(settings: SettingsStore) {
        // Kept.
        self.settings = settings
    }

    /// Every zone, in the user's order.
    var zones: [SnapZone] {
        // From the setting; reading it here redraws the tab when it changes.
        SnapZones.decode(settings[WindowSnappingSettings.zones])
    }

    /// The zones with a tile.
    var shownZones: [SnapZone] {
        // Shown ones.
        zones.filter(\.isShown)
    }

    /// Remembers the view that draws a zone's tile.
    /// - Parameters:
    ///   - view: The view.
    ///   - id: The zone's ID.
    func register(_ view: NSView, for id: String) {
        // Weakly: the tab owns its views.
        tiles[id] = WeakView(view: view)
    }

    /// The zone whose tile is under a point.
    /// - Parameter point: The point in global top-left points.
    func zone(at point: CGPoint) -> SnapZone? {
        // Each shown tile.
        shownZones.first { tileFrame($0.id)?.contains(point) == true }
    }

    /// Where a zone's tile is on screen, read when asked so it's right even while the island grows.
    /// - Parameter id: The zone's ID.
    private func tileFrame(_ id: String) -> CGRect? {
        // Tests place them by hand.
        if let fixedTiles { return fixedTiles[id] }
        // A view that's on screen.
        guard let view = tiles[id]?.view, let window = view.window, window.isVisible else { return nil }
        // In AppKit's screen points.
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        // In the points events use.
        return ScreenMap.flip(frame, primaryHeight: ScreenMap.primaryHeight)
    }

    /// A view held weakly.
    private struct WeakView {
        /// The view.
        weak var view: NSView?
    }
}
