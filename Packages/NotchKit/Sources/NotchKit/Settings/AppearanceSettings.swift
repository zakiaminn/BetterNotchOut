// Foundation provides basic types.
import Foundation
// NotchUI provides the theme enums stored here.
import NotchUI

/// NotchUI's theme enums are stored by their raw value.
extension IslandMaterial: SettingValue {}
/// Fill styles are stored by raw value.
extension IslandFillStyle: SettingValue {}
/// Typefaces are stored by raw value.
extension IslandFontDesign: SettingValue {}
/// Text sizes are stored by raw value.
extension IslandTextSize: SettingValue {}
/// Motion styles are stored by raw value.
extension MotionStyle: SettingValue {}

/// The island's shape on one display (LOOK-01).
public enum IslandShapeChoice: String, CaseIterable, Sendable, SettingValue {
    /// Hug the notch on displays that have one, float as a pill elsewhere.
    case automatic
    /// Always hang from the top edge with flared corners.
    case notch
    /// Always float as a rounded pill.
    case pill
}

/// How the island's panel picks its height (LOOK-06).
public enum PanelHeightMode: String, CaseIterable, Sendable, SettingValue {
    /// Always the configured height.
    case fixed
    /// Each tab's own height, up to the maximum.
    case dynamic
}

/// 12- or 24-hour time for the pill clock (LOOK-05).
public enum ClockHourCycle: String, CaseIterable, Sendable, SettingValue {
    /// Follow the system's Date & Time setting.
    case system
    /// 1–12 with AM/PM.
    case twelve
    /// 0–23.
    case twentyFour
}

/// What date the pill clock shows beside the time (LOOK-05).
public enum ClockDateStyle: String, CaseIterable, Sendable, SettingValue {
    /// Time only.
    case none
    /// "Thu".
    case weekday
    /// "Thu 10".
    case weekdayAndDay
    /// "Dec 10".
    case monthAndDay
    /// "Thu, Dec 10".
    case full
}

/// Appearance settings (LOOK-*): shape, size, materials, fill, clock, panel, color, type, motion,
/// minimal layout, notifications-only mode and hiding the notch.
public enum AppearanceSettings {
    // MARK: Shape and size (LOOK-01, LOOK-02)

    /// The shape on one display, keyed by the display's stable UUID.
    /// - Parameter displayKey: `DisplayIdentity.key` of the display.
    public static func shape(forDisplay displayKey: String) -> SettingKey<IslandShapeChoice> {
        // One key per display, defaulting to automatic.
        SettingKey("display.\(displayKey).shape", default: .automatic)
    }

    /// The closed island's size, as a fraction of the notch (LOOK-02).
    public static let pillScale = SettingKey<Double>("look.pillScale", default: 1)
    /// The allowed pill scale.
    public static let pillScaleRange: ClosedRange<Double> = 0.7...1.4
    /// Points added to the closed island's height, to line up with the notch's bottom edge (LOOK-02).
    public static let pillExtraHeight = SettingKey<Double>("look.pillExtraHeight", default: 0)
    /// The allowed extra height.
    public static let pillExtraHeightRange: ClosedRange<Double> = 0...6

    // MARK: Material and fill (LOOK-03, LOOK-04)

    /// Solid or glass.
    public static let material = SettingKey<IslandMaterial>("look.material", default: .solid)
    /// How much shows through glass, 0…1.
    public static let translucency = SettingKey<Double>("look.translucency", default: 0.5)
    /// A thin light edge around the island.
    public static let highlightEdge = SettingKey<Bool>("look.highlightEdge", default: false)
    /// Black, one color or a gradient.
    public static let fillStyle = SettingKey<IslandFillStyle>("look.fill.style", default: .black)
    /// The color, or the gradient's first color, as "#RRGGBB".
    public static let fillColor = SettingKey<String>("look.fill.color", default: IslandFill.black.primary.hex)
    /// The gradient's second color, as "#RRGGBB".
    public static let fillSecondColor = SettingKey<String>(
        "look.fill.secondColor", default: IslandFill.black.secondary.hex)
    /// The linear gradient's angle in degrees.
    public static let fillAngle = SettingKey<Double>("look.fill.angle", default: 90)
    /// The fill's opacity, 0…1.
    public static let fillOpacity = SettingKey<Double>("look.fill.opacity", default: 1)
    /// Fade the fill out toward the bottom edge.
    public static let fadeBottomEdge = SettingKey<Bool>("look.fill.fadeBottomEdge", default: false)
    /// The closed pill uses the panel's look instead of plain black.
    public static let pillMatchesPanel = SettingKey<Bool>("look.pillMatchesPanel", default: false)

    // MARK: Clock (LOOK-05)

    /// Show the time on the pill on displays without a notch.
    public static let clockEnabled = SettingKey<Bool>("look.clock.enabled", default: true)
    /// 12- or 24-hour time.
    public static let clockHourCycle = SettingKey<ClockHourCycle>("look.clock.hourCycle", default: .system)
    /// What date to show beside the time.
    public static let clockDateStyle = SettingKey<ClockDateStyle>("look.clock.dateStyle", default: .weekdayAndDay)

    // MARK: Panel size (LOOK-06)

    /// The open panel's width in points.
    public static let panelWidth = SettingKey<Double>("look.panel.width", default: 580)
    /// The allowed panel width.
    public static let panelWidthRange: ClosedRange<Double> = 440...900
    /// Fixed or dynamic height.
    public static let panelHeightMode = SettingKey<PanelHeightMode>("look.panel.heightMode", default: .fixed)
    /// The content area's height in fixed mode, in points.
    public static let panelHeight = SettingKey<Double>("look.panel.height", default: 176)
    /// The allowed content height.
    public static let panelHeightRange: ClosedRange<Double> = 110...520
    /// The tallest the content area may grow in dynamic mode, in points.
    public static let panelMaxHeight = SettingKey<Double>("look.panel.maxHeight", default: 360)

    // MARK: Interface color and type (LOOK-07, LOOK-08)

    /// White-only interface.
    public static let monochrome = SettingKey<Bool>("look.monochrome", default: false)
    /// Color-coded levels.
    public static let colorCodedLevels = SettingKey<Bool>("look.colorCodedLevels", default: true)
    /// The panel's typeface.
    public static let fontDesign = SettingKey<IslandFontDesign>("look.fontDesign", default: .system)
    /// The panel's text size.
    public static let textSize = SettingKey<IslandTextSize>("look.textSize", default: .standard)

    // MARK: Motion (LOOK-09)

    /// The animation style preset.
    public static let motionStyle = SettingKey<MotionStyle>("look.motion.style", default: .balanced)
    /// The animation speed multiplier.
    public static let motionSpeed = SettingKey<Double>("look.motion.speed", default: 1)
    /// The app's own Reduce Motion switch (the system's always applies too).
    public static let reduceMotion = SettingKey<Bool>("look.motion.reduce", default: false)
    /// Trackpad haptics on open, close and tab changes.
    public static let haptics = SettingKey<Bool>("look.haptics", default: true)

    // MARK: Minimal layout (LOOK-10)

    /// The minimal layout is on.
    public static let minimalEnabled = SettingKey<Bool>("look.minimal.enabled", default: false)
    /// How much smaller the pill and panel are in the minimal layout.
    public static let minimalScale = SettingKey<Double>("look.minimal.scale", default: 0.85)
    /// The allowed minimal scale.
    public static let minimalScaleRange: ClosedRange<Double> = 0.6...1
    /// Tabs shown in the minimal layout; empty shows every favorite.
    public static let minimalTabs = SettingKey<[String]>("look.minimal.tabs", default: [])
    /// Header buttons shown in the minimal layout; Settings alone by default.
    public static let minimalButtons = SettingKey<[String]>("look.minimal.buttons", default: [HeaderButtonID.settings])
    /// The buttons the user took off the minimal layout by hand.
    static let minimalHiddenButtons = SettingKey<[String]>("look.minimal.hiddenButtons", default: [])

    // MARK: Notifications only (LOOK-11)

    /// The island never opens on hover or click; it only shows popups.
    public static let notificationsOnly = SettingKey<Bool>("look.notificationsOnly", default: false)

    // MARK: Hide the notch (LOOK-12)

    /// Black out the menu bar strip on displays with a notch.
    public static let hideNotch = SettingKey<Bool>("look.hideNotch", default: false)
    /// Round all four screen corners.
    public static let roundScreenCorners = SettingKey<Bool>("look.roundScreenCorners", default: false)
    /// The screen corner radius in points.
    public static let screenCornerRadius = SettingKey<Double>("look.screenCornerRadius", default: 10)
    /// The allowed corner radius.
    public static let screenCornerRadiusRange: ClosedRange<Double> = 4...24
}
