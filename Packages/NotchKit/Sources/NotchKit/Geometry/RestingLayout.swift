// AppKit provides NSScreen.
import AppKit
// NotchUI provides IslandMetrics.
import NotchUI

/// The closed island's size on a display, for the island itself and for features that keep out of
/// its way.
extension IslandLayout {
    /// The closed island's layout from a display's settings; nothing about the open panel.
    /// - Parameters:
    ///   - geometry: The display's notch geometry.
    ///   - displayKey: The display's stable key.
    ///   - settings: The settings.
    ///   - metrics: The size constants.
    @MainActor
    public static func resting(
        geometry: NotchGeometry, displayKey: String, settings: SettingsStore, metrics: IslandMetrics = .standard
    ) -> IslandLayout {
        // The user's shape for this display.
        let choice = settings[AppearanceSettings.shape(forDisplay: displayKey)]
        // Automatic hugs real notches and floats elsewhere.
        let style: IslandShapeStyle =
            switch choice {
            // Follow the hardware.
            case .automatic: geometry.hasHardwareNotch ? .notch : .pill
            // Always hug.
            case .notch: .notch
            // Always float.
            case .pill: .pill
            }
        // The pill size, clamped.
        let scale = DisplayCoordinator.clamp(
            settings[AppearanceSettings.pillScale], AppearanceSettings.pillScaleRange)
        // The extra height, clamped.
        let extraHeight = DisplayCoordinator.clamp(
            settings[AppearanceSettings.pillExtraHeight], AppearanceSettings.pillExtraHeightRange)
        // Put it together.
        return IslandLayout(
            geometry: geometry, metrics: metrics, style: style,
            closedScale: scale * IslandServices.minimalScale(in: settings), closedExtraHeight: extraHeight)
    }

    /// How far the closed island reaches down from the top of the display.
    public var restingBottom: CGFloat {
        // The gap above a pill, then the island.
        topMargin + bodySize(for: .closed).height
    }
}

extension ScreenMap {
    /// How far the closed island reaches down on every display that shows one, and the gap a pill
    /// keeps around it.
    /// - Parameter settings: The settings.
    @MainActor
    public static func restingIslands(settings: SettingsStore) -> [DisplayID: (bottom: CGFloat, gap: CGFloat)] {
        // By display.
        var islands: [DisplayID: (bottom: CGFloat, gap: CGFloat)] = [:]
        // Each screen.
        for screen in NSScreen.screens {
            // Its number.
            guard let displayID = screen.displayID else { continue }
            // Its key in the settings.
            let key = DisplayIdentity.key(for: displayID)
            // The user took the island off this one.
            guard settings[DisplaySettings.enabled(forDisplay: key)] else { continue }
            // The closed island.
            let layout = IslandLayout.resting(
                geometry: NotchGeometry.resolve(for: screen, metrics: .standard), displayKey: key, settings: settings)
            // Kept.
            islands[displayID] = (layout.restingBottom, layout.topMargin)
        }
        // Done.
        return islands
    }
}
