// SwiftUI provides Color, Font and CGSize.
import SwiftUI

/// Size and corner constants for each island state.
///
/// These are BetterNotchOut's own proportions. The user-facing ones (pill scale, panel width and
/// height) are settings, applied on top of these by the island's layout.
public struct IslandMetrics: Equatable, Sendable {
    /// Flare radius at the top corners while the island is closed.
    public var closedTopRadius: CGFloat
    /// Bottom corner radius while closed; close to the hardware notch's own rounding.
    public var closedBottomRadius: CGFloat
    /// How much the island grows (width, height) while the pointer hovers before opening.
    public var peekGrowth: CGSize
    /// Flare radius at the top corners while open.
    public var openTopRadius: CGFloat
    /// Bottom corner radius while open.
    public var openBottomRadius: CGFloat
    /// Width of the open panel's body (between the flares).
    public var openWidth: CGFloat
    /// Height of the open panel's content area, below the notch row.
    public var openContentHeight: CGFloat
    /// Extra width (both sides together) a popup adds beside the notch.
    public var popupExtraWidth: CGFloat
    /// Height of the strip a popup adds below the notch.
    public var popupStripHeight: CGFloat
    /// Width used for the virtual notch on displays without a camera housing.
    public var virtualNotchWidth: CGFloat
    /// Gap between the screen's top edge and a floating pill (LOOK-01).
    public var pillTopMargin: CGFloat
    /// The least width added on each side of the closed island when status items show beside it (CORE-10); a
    /// wide one, such as a long number, gets what it needs.
    public var statusWingWidth: CGFloat
    /// Space a status item keeps on either side of it, to the island's edge and to the camera housing.
    public var statusWingPadding: CGFloat

    /// Creates a metrics set; every parameter has the app's default.
    public init(
        closedTopRadius: CGFloat = 6,
        closedBottomRadius: CGFloat = 10,
        peekGrowth: CGSize = CGSize(width: 20, height: 6),
        openTopRadius: CGFloat = 12,
        openBottomRadius: CGFloat = 28,
        openWidth: CGFloat = 580,
        openContentHeight: CGFloat = 176,
        popupExtraWidth: CGFloat = 200,
        popupStripHeight: CGFloat = 34,
        virtualNotchWidth: CGFloat = 196,
        pillTopMargin: CGFloat = 4,
        statusWingWidth: CGFloat = 30,
        statusWingPadding: CGFloat = 2.5
    ) {
        // Closed-state flare radius.
        self.closedTopRadius = closedTopRadius
        // Closed-state bottom radius.
        self.closedBottomRadius = closedBottomRadius
        // Hover growth.
        self.peekGrowth = peekGrowth
        // Open-state flare radius.
        self.openTopRadius = openTopRadius
        // Open-state bottom radius.
        self.openBottomRadius = openBottomRadius
        // Open panel body width.
        self.openWidth = openWidth
        // Open panel content height.
        self.openContentHeight = openContentHeight
        // Popup width growth.
        self.popupExtraWidth = popupExtraWidth
        // Popup strip height.
        self.popupStripHeight = popupStripHeight
        // Virtual notch width.
        self.virtualNotchWidth = virtualNotchWidth
        // Floating pill margin.
        self.pillTopMargin = pillTopMargin
        // Status wing width.
        self.statusWingWidth = statusWingWidth
        // Space around a status item.
        self.statusWingPadding = statusWingPadding
    }

    /// The app's default proportions.
    public static let standard = IslandMetrics()
}

/// The island's colors and type.
///
/// The island is always black so it reads as part of the hardware notch; content sits on top in
/// white at two strengths.
public enum IslandPalette {
    /// The island fill.
    public static let background = Color.black
    /// Main text and icons.
    public static let primary = Color.white
    /// Labels, hints and inactive tabs.
    public static let secondary = Color.white.opacity(0.62)
    /// Hairlines and the selected-tab capsule.
    public static let subtle = Color.white.opacity(0.12)
    /// A level that needs attention (LOOK-07): our own red.
    public static let levelLow = Color(.sRGB, red: 1, green: 0.33, blue: 0.3)
    /// A level worth watching: our own amber.
    public static let levelMedium = Color(.sRGB, red: 1, green: 0.74, blue: 0.2)
    /// A healthy level: our own green.
    public static let levelHigh = Color(.sRGB, red: 0.3, green: 0.85, blue: 0.45)
}

/// Type styles used inside the island.
public enum IslandTypography {
    /// Tab labels and buttons in the header row.
    public static let header = Font.system(size: 12, weight: .semibold)
    /// Body text in the panel.
    public static let body = Font.system(size: 13, weight: .regular)
    /// Small explanatory text.
    public static let caption = Font.system(size: 11, weight: .regular)
}
