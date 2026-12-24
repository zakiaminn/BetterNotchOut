// NotchUI provides the theme enums.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The Appearance and Tabs pages, and the M1 rows of the Behavior page.
extension CoreSettingsPages {
    /// Appearance: shape, size, material, fill, clock, panel, color, type, motion, minimal layout,
    /// notifications-only mode and hiding the notch (LOOK-01…12).
    /// - Parameter services: The shared services.
    static func appearance(_ services: CoreSettingsServices) -> SettingsPage {
        // Build the page from its sections.
        SettingsPage(
            id: CorePageID.appearance,
            title: String(localized: "Appearance", bundle: .module),
            systemImage: "paintbrush",
            order: 5,
            rows: shapeRows(services) + surfaceRows(services) + panelRows(services) + textRows(services)
                + motionRows(services) + modeRows(services),
            settingPrefixes: ["look.", "display.*.shape"])
    }

    /// Shape and size of the resting island (LOOK-01, LOOK-02).
    /// - Parameter services: The shared services.
    private static func shapeRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The heading.
        let section = String(localized: "Shape and size", bundle: .module)
        // The rows.
        return [
            // Size.
            SettingsRow(
                id: "pillScale", title: String(localized: "Island size", bundle: .module), section: section,
                keywords: ["pill", "scale", "bigger", "smaller", "width"]
            ) {
                // 70–140 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.pillScale,
                    title: String(localized: "Island size", bundle: .module), range: AppearanceSettings.pillScaleRange,
                    step: 0.05, format: NumberSliderRow.percent)
            },
            // Extra height.
            SettingsRow(
                id: "pillExtraHeight", title: String(localized: "Extra height", bundle: .module), section: section,
                keywords: ["pill", "height", "taller", "align", "notch"]
            ) {
                // 0–6 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.pillExtraHeight,
                    title: String(localized: "Extra height", bundle: .module),
                    range: AppearanceSettings.pillExtraHeightRange, step: 1, format: NumberSliderRow.points)
            },
            // Per-display shape lives with the displays.
            SettingsRow(
                id: "shapeInfo", title: String(localized: "Shape per display", bundle: .module), section: section,
                keywords: ["notch", "pill", "floating", "monitor", "external"]
            ) {
                // Explanation.
                Text(
                    "Choose hugging the notch or a floating pill for each display in Behavior → Displays.",
                    bundle: .module
                )
                // Dimmed.
                .foregroundStyle(.secondary)
            },
        ]
    }

    /// Material, custom fill and interface color (LOOK-03, LOOK-04, LOOK-07).
    /// - Parameter services: The shared services.
    private static func surfaceRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The material heading.
        let material = String(localized: "Material", bundle: .module)
        // The fill heading.
        let fill = String(localized: "Fill", bundle: .module)
        // The rows.
        return [
            // Solid or glass.
            SettingsRow(
                id: "material", title: String(localized: "Material", bundle: .module), section: material,
                keywords: ["glass", "liquid glass", "blur", "translucent", "solid"]
            ) {
                // Two choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.material,
                    title: String(localized: "Material", bundle: .module),
                    detail: String(
                        localized: "Glass uses Liquid Glass on macOS 26 and a blur on older systems.", bundle: .module),
                    choices: [
                        SettingChoice(.solid, String(localized: "Solid", bundle: .module)),
                        SettingChoice(.glass, String(localized: "Glass", bundle: .module)),
                    ], segmented: true)
            },
            // Translucency.
            SettingsRow(
                id: "translucency", title: String(localized: "Translucency", bundle: .module), section: material,
                keywords: ["glass", "transparent", "opacity"]
            ) {
                // 0–100 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.translucency,
                    title: String(localized: "Translucency", bundle: .module), range: 0...1, step: 0.05,
                    format: NumberSliderRow.percent)
            },
            // Highlighted edge.
            SettingsRow(
                id: "highlightEdge", title: String(localized: "Highlighted edge", bundle: .module), section: material,
                keywords: ["border", "outline", "stroke", "rim"]
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.highlightEdge,
                    title: String(localized: "Highlighted edge", bundle: .module))
            },
            // Fill style.
            SettingsRow(
                id: "fillStyle", title: String(localized: "Fill", bundle: .module), section: fill,
                keywords: ["color", "gradient", "background", "black"]
            ) {
                // Four choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.fillStyle,
                    title: String(localized: "Fill", bundle: .module),
                    choices: [
                        SettingChoice(.black, String(localized: "Black", bundle: .module)),
                        SettingChoice(.color, String(localized: "Color", bundle: .module)),
                        SettingChoice(.linearGradient, String(localized: "Linear gradient", bundle: .module)),
                        SettingChoice(.radialGradient, String(localized: "Radial gradient", bundle: .module)),
                    ])
            },
            // First color.
            SettingsRow(
                id: "fillColor", title: String(localized: "Color", bundle: .module), section: fill,
                keywords: ["fill", "tint", "background"]
            ) {
                // A color well.
                ColorSettingRow(
                    settings: settings, key: AppearanceSettings.fillColor,
                    title: String(localized: "Color", bundle: .module))
            },
            // Second color.
            SettingsRow(
                id: "fillSecondColor", title: String(localized: "Second color", bundle: .module), section: fill,
                keywords: ["gradient", "end color"]
            ) {
                // A color well.
                ColorSettingRow(
                    settings: settings, key: AppearanceSettings.fillSecondColor,
                    title: String(localized: "Second color", bundle: .module))
            },
            // Angle.
            SettingsRow(
                id: "fillAngle", title: String(localized: "Gradient angle", bundle: .module), section: fill,
                keywords: ["direction", "rotation"]
            ) {
                // 0–360°.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.fillAngle,
                    title: String(localized: "Gradient angle", bundle: .module), range: 0...360, step: 15,
                    format: NumberSliderRow.degrees)
            },
            // Opacity.
            SettingsRow(
                id: "fillOpacity", title: String(localized: "Fill opacity", bundle: .module), section: fill,
                keywords: ["transparent", "alpha"]
            ) {
                // 0–100 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.fillOpacity,
                    title: String(localized: "Fill opacity", bundle: .module), range: 0.2...1, step: 0.05,
                    format: NumberSliderRow.percent)
            },
            // Fade the bottom edge.
            SettingsRow(
                id: "fadeBottomEdge", title: String(localized: "Fade the bottom edge", bundle: .module), section: fill,
                keywords: ["fade", "soft", "blend"]
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.fadeBottomEdge,
                    title: String(localized: "Fade the bottom edge", bundle: .module))
            },
            // Pill matches the panel.
            SettingsRow(
                id: "pillMatchesPanel", title: String(localized: "Closed island uses the fill too", bundle: .module),
                section: fill, keywords: ["pill", "match", "closed"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.pillMatchesPanel,
                    title: String(localized: "Closed island uses the fill too", bundle: .module),
                    detail: String(
                        localized: "Otherwise the closed island stays black, like the notch.", bundle: .module))
            },
            // Back to black.
            SettingsRow(
                id: "resetFill", title: String(localized: "Reset to black", bundle: .module), section: fill,
                keywords: ["default", "black", "undo"]
            ) {
                // Label plus button.
                LabeledContent(String(localized: "Reset to black", bundle: .module)) {
                    // One tap.
                    Button(String(localized: "Reset", bundle: .module)) {
                        // Every fill setting back to its default.
                        settings.reset(AppearanceSettings.fillStyle)
                        // The colors.
                        settings.reset(AppearanceSettings.fillColor)
                        // The second color.
                        settings.reset(AppearanceSettings.fillSecondColor)
                        // The angle.
                        settings.reset(AppearanceSettings.fillAngle)
                        // The opacity.
                        settings.reset(AppearanceSettings.fillOpacity)
                        // The fade.
                        settings.reset(AppearanceSettings.fadeBottomEdge)
                        // The material.
                        settings.reset(AppearanceSettings.material)
                    }
                }
            },
            // Monochrome.
            SettingsRow(
                id: "monochrome", title: String(localized: "Monochrome", bundle: .module), section: fill,
                keywords: ["color", "accent", "white", "gray"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.monochrome,
                    title: String(localized: "Monochrome", bundle: .module),
                    detail: String(localized: "Icons, accents and levels stay white.", bundle: .module))
            },
            // Color-coded levels.
            SettingsRow(
                id: "colorCodedLevels", title: String(localized: "Color-coded levels", bundle: .module),
                section: fill, keywords: ["battery", "red", "amber", "green", "usage"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.colorCodedLevels,
                    title: String(localized: "Color-coded levels", bundle: .module),
                    detail: String(
                        localized: "Low levels turn red, middle ones amber, good ones green.", bundle: .module))
            },
        ]
    }

    /// The pill clock and the open panel's size (LOOK-05, LOOK-06).
    /// - Parameter services: The shared services.
    private static func panelRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The clock heading.
        let clock = String(localized: "Clock", bundle: .module)
        // The panel heading.
        let panel = String(localized: "Open panel", bundle: .module)
        // The rows.
        return [
            // Clock on or off.
            SettingsRow(
                id: "clockEnabled", title: String(localized: "Show the time on the pill", bundle: .module),
                section: clock, keywords: ["clock", "time", "date", "external"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.clockEnabled,
                    title: String(localized: "Show the time on the pill", bundle: .module),
                    detail: String(localized: "On displays without a notch.", bundle: .module))
            },
            // 12/24 h.
            SettingsRow(
                id: "clockHourCycle", title: String(localized: "Time format", bundle: .module), section: clock,
                keywords: ["12", "24", "hour", "am", "pm"]
            ) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.clockHourCycle,
                    title: String(localized: "Time format", bundle: .module),
                    choices: [
                        SettingChoice(.system, String(localized: "System", bundle: .module)),
                        SettingChoice(.twelve, String(localized: "12-hour", bundle: .module)),
                        SettingChoice(.twentyFour, String(localized: "24-hour", bundle: .module)),
                    ], segmented: true)
            },
            // Date.
            SettingsRow(
                id: "clockDateStyle", title: String(localized: "Date", bundle: .module), section: clock,
                keywords: ["day", "weekday", "month"]
            ) {
                // Five choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.clockDateStyle,
                    title: String(localized: "Date", bundle: .module),
                    choices: [
                        SettingChoice(.none, String(localized: "None", bundle: .module)),
                        SettingChoice(.weekday, String(localized: "Weekday", bundle: .module)),
                        SettingChoice(.weekdayAndDay, String(localized: "Weekday and day", bundle: .module)),
                        SettingChoice(.monthAndDay, String(localized: "Month and day", bundle: .module)),
                        SettingChoice(.full, String(localized: "Weekday, month and day", bundle: .module)),
                    ])
            },
            // Width.
            SettingsRow(
                id: "panelWidth", title: String(localized: "Width", bundle: .module), section: panel,
                keywords: ["panel", "wide", "size"]
            ) {
                // 440–900 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.panelWidth,
                    title: String(localized: "Width", bundle: .module), range: AppearanceSettings.panelWidthRange,
                    step: 10, format: NumberSliderRow.points)
            },
            // Fixed or dynamic.
            SettingsRow(
                id: "panelHeightMode", title: String(localized: "Height", bundle: .module), section: panel,
                keywords: ["dynamic", "fixed", "tall", "fit"]
            ) {
                // Two choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.panelHeightMode,
                    title: String(localized: "Height", bundle: .module),
                    detail: String(localized: "Dynamic fits each tab, up to the maximum.", bundle: .module),
                    choices: [
                        SettingChoice(.fixed, String(localized: "Fixed", bundle: .module)),
                        SettingChoice(.dynamic, String(localized: "Dynamic", bundle: .module)),
                    ], segmented: true)
            },
            // Fixed height.
            SettingsRow(
                id: "panelHeight", title: String(localized: "Fixed height", bundle: .module), section: panel,
                keywords: ["panel", "tall", "size"]
            ) {
                // 110–520 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.panelHeight,
                    title: String(localized: "Fixed height", bundle: .module),
                    range: AppearanceSettings.panelHeightRange, step: 10, format: NumberSliderRow.points)
            },
            // Maximum height.
            SettingsRow(
                id: "panelMaxHeight", title: String(localized: "Maximum height", bundle: .module), section: panel,
                keywords: ["dynamic", "limit", "cap"]
            ) {
                // 110–520 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.panelMaxHeight,
                    title: String(localized: "Maximum height", bundle: .module),
                    range: AppearanceSettings.panelHeightRange, step: 10, format: NumberSliderRow.points)
            },
            // Presets.
            SettingsRow(
                id: "panelPresets", title: String(localized: "Presets", bundle: .module), section: panel,
                keywords: ["compact", "default", "small"]
            ) {
                // Two buttons.
                PanelPresetsRow(settings: settings)
            },
        ]
    }

    /// Typeface and text size (LOOK-08).
    /// - Parameter services: The shared services.
    private static func textRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The heading.
        let section = String(localized: "Text", bundle: .module)
        // The rows.
        return [
            // Typeface.
            SettingsRow(
                id: "fontDesign", title: String(localized: "Font", bundle: .module), section: section,
                keywords: ["typeface", "rounded", "serif", "monospaced"]
            ) {
                // Four choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.fontDesign,
                    title: String(localized: "Font", bundle: .module),
                    choices: [
                        SettingChoice(.system, String(localized: "System", bundle: .module)),
                        SettingChoice(.rounded, String(localized: "Rounded", bundle: .module)),
                        SettingChoice(.serif, String(localized: "Serif", bundle: .module)),
                        SettingChoice(.monospaced, String(localized: "Monospaced", bundle: .module)),
                    ])
            },
            // Size.
            SettingsRow(
                id: "textSize", title: String(localized: "Text size", bundle: .module), section: section,
                keywords: ["font size", "larger", "smaller", "accessibility"]
            ) {
                // Four choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.textSize,
                    title: String(localized: "Text size", bundle: .module),
                    choices: [
                        SettingChoice(.small, String(localized: "Small", bundle: .module)),
                        SettingChoice(.standard, String(localized: "Standard", bundle: .module)),
                        SettingChoice(.large, String(localized: "Large", bundle: .module)),
                        SettingChoice(.extraLarge, String(localized: "Extra large", bundle: .module)),
                    ], segmented: true)
            },
        ]
    }

    /// Animation style, speed, Reduce Motion and haptics (LOOK-09).
    /// - Parameter services: The shared services.
    private static func motionRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The heading.
        let section = String(localized: "Motion", bundle: .module)
        // The rows.
        return [
            // Style.
            SettingsRow(
                id: "motionStyle", title: String(localized: "Animation style", bundle: .module), section: section,
                keywords: ["spring", "bouncy", "snappy", "gentle"]
            ) {
                // Four presets.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.motionStyle,
                    title: String(localized: "Animation style", bundle: .module),
                    choices: [
                        SettingChoice(.balanced, String(localized: "Balanced", bundle: .module)),
                        SettingChoice(.snappy, String(localized: "Snappy", bundle: .module)),
                        SettingChoice(.bouncy, String(localized: "Bouncy", bundle: .module)),
                        SettingChoice(.gentle, String(localized: "Gentle", bundle: .module)),
                    ], segmented: true)
            },
            // Speed.
            SettingsRow(
                id: "motionSpeed", title: String(localized: "Animation speed", bundle: .module), section: section,
                keywords: ["fast", "slow", "multiplier"]
            ) {
                // 0.5–2×.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.motionSpeed,
                    title: String(localized: "Animation speed", bundle: .module), range: MotionSystem.speedRange,
                    step: 0.1, format: NumberSliderRow.multiplier)
            },
            // Reduce Motion.
            SettingsRow(
                id: "reduceMotion", title: String(localized: "Reduce motion", bundle: .module), section: section,
                keywords: ["accessibility", "fade", "no animation"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.reduceMotion,
                    title: String(localized: "Reduce motion", bundle: .module),
                    detail: String(
                        localized:
                            "Cross-fades instead of springs. Also on when Reduce Motion is on in System Settings.",
                        bundle: .module))
            },
            // Haptics.
            SettingsRow(
                id: "haptics", title: String(localized: "Trackpad haptics", bundle: .module), section: section,
                keywords: ["feedback", "vibration", "force touch"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.haptics,
                    title: String(localized: "Trackpad haptics", bundle: .module),
                    detail: String(localized: "A light tap when the island opens or changes tab.", bundle: .module))
            },
        ]
    }

    /// Minimal layout, notifications-only mode and hiding the notch (LOOK-10…12).
    /// - Parameter services: The shared services.
    private static func modeRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The minimal heading.
        let minimal = String(localized: "Minimal layout", bundle: .module)
        // The screen heading.
        let screen = String(localized: "Notch and screen corners", bundle: .module)
        // The rows.
        return [
            // Minimal on or off.
            SettingsRow(
                id: "minimalEnabled", title: String(localized: "Minimal layout", bundle: .module), section: minimal,
                keywords: ["compact", "smaller", "simple"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.minimalEnabled,
                    title: String(localized: "Minimal layout", bundle: .module),
                    detail: String(
                        localized: "A smaller island with only the tabs and buttons you pick. Other settings are kept.",
                        bundle: .module))
            },
            // Scale.
            SettingsRow(
                id: "minimalScale", title: String(localized: "Minimal size", bundle: .module), section: minimal,
                keywords: ["scale", "smaller"]
            ) {
                // 60–100 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.minimalScale,
                    title: String(localized: "Minimal size", bundle: .module),
                    range: AppearanceSettings.minimalScaleRange, step: 0.05, format: NumberSliderRow.percent)
            },
            // Tabs.
            SettingsRow(
                id: "minimalTabs", title: String(localized: "Tabs in the minimal layout", bundle: .module),
                section: minimal, keywords: ["choose", "tabs"]
            ) {
                // One switch per tab.
                MinimalTabsRow(services: services.island)
            },
            // Buttons.
            SettingsRow(
                id: "minimalButtons", title: String(localized: "Buttons in the minimal layout", bundle: .module),
                section: minimal, keywords: ["choose", "header"]
            ) {
                // Which buttons and their order.
                HeaderButtonListRow(services: services.island, key: AppearanceSettings.minimalButtons)
            },
            // Notifications only.
            SettingsRow(
                id: "notificationsOnly", title: String(localized: "Notifications only", bundle: .module),
                section: minimal, keywords: ["popups", "never open", "quiet"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.notificationsOnly,
                    title: String(localized: "Notifications only", bundle: .module),
                    detail: String(
                        localized:
                            "The island never opens on hover or click and only shows notifications. Right-click it for Settings.",
                        bundle: .module))
            },
            // Black out the menu bar strip.
            SettingsRow(
                id: "hideNotch", title: String(localized: "Hide the notch", bundle: .module), section: screen,
                keywords: ["black", "menu bar", "camera", "bezel"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.hideNotch,
                    title: String(localized: "Hide the notch", bundle: .module),
                    detail: String(
                        localized: "Blacks out the menu bar strip on displays with a notch, so the notch blends in.",
                        bundle: .module))
            },
            // Round the corners.
            SettingsRow(
                id: "roundScreenCorners", title: String(localized: "Round the screen corners", bundle: .module),
                section: screen, keywords: ["corners", "rounded", "radius"]
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.roundScreenCorners,
                    title: String(localized: "Round the screen corners", bundle: .module))
            },
            // Radius.
            SettingsRow(
                id: "screenCornerRadius", title: String(localized: "Corner radius", bundle: .module), section: screen,
                keywords: ["corners", "rounded"]
            ) {
                // 4–24 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.screenCornerRadius,
                    title: String(localized: "Corner radius", bundle: .module),
                    range: AppearanceSettings.screenCornerRadiusRange, step: 1, format: NumberSliderRow.points)
            },
        ]
    }

    /// Live activity rows (CORE-09).
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - section: The heading they sit under.
    static func activityRows(_ settings: SettingsStore, section: String) -> [SettingsRow] {
        // Three switches.
        [
            // Hover shows details.
            SettingsRow(
                id: "activityHover", title: String(localized: "Show details on hover", bundle: .module),
                section: section, keywords: ["activity", "mini player", "peek", "hover", "now playing"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: ActivitySettings.hoverShowsDetails,
                    title: String(localized: "Show details on hover", bundle: .module),
                    detail: String(
                        localized:
                            "Resting the pointer on an activity shows its controls instead of opening the panel. Click to open.",
                        bundle: .module))
            },
            // Split island.
            SettingsRow(
                id: "activitySplit", title: String(localized: "Split between two activities", bundle: .module),
                section: section, keywords: ["activity", "split", "two", "both sides"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: ActivitySettings.splitIsland,
                    title: String(localized: "Split between two activities", bundle: .module),
                    detail: String(
                        localized: "When two things happen at once, each gets one side of the notch.", bundle: .module))
            },
            // Line under popups.
            SettingsRow(
                id: "activityLine", title: String(localized: "Keep a line under popups", bundle: .module),
                section: section, keywords: ["activity", "popup", "line", "covered"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: ActivitySettings.lineUnderPopups,
                    title: String(localized: "Keep a line under popups", bundle: .module),
                    detail: String(
                        localized: "A popup over an activity shows a short line in the activity's color.",
                        bundle: .module))
            },
        ]
    }

    /// The Behavior page's rows: live activities, visibility, privacy, gestures and displays
    /// (CORE-09, BEH-*, CORE-03).
    /// - Parameter services: The shared services.
    static func behaviorRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The visibility heading.
        let visibility = String(localized: "Visibility", bundle: .module)
        // The privacy heading.
        let privacy = String(localized: "Screen sharing", bundle: .module)
        // The gestures heading.
        let gestures = String(localized: "Gestures", bundle: .module)
        // The displays heading.
        let displays = String(localized: "Displays", bundle: .module)
        // The live activities heading.
        let activities = String(localized: "Live activities", bundle: .module)
        // The rows.
        return activityRows(settings, section: activities) + [
            // Invisible until hover.
            SettingsRow(
                id: "invisibleUntilHover", title: String(localized: "Invisible until hovered", bundle: .module),
                section: visibility, keywords: ["hide", "hidden", "transparent", "pill"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.invisibleUntilHover,
                    title: String(localized: "Invisible until hovered", bundle: .module),
                    detail: String(localized: "Activities and notifications still appear.", bundle: .module))
            },
            // Menus.
            SettingsRow(
                id: "hideWhenMenusOverlap", title: String(localized: "Hide when menus reach it", bundle: .module),
                section: visibility, keywords: ["menu bar", "overlap", "menus"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.hideWhenMenusOverlap,
                    title: String(localized: "Hide when menus reach it", bundle: .module),
                    detail: String(
                        localized:
                            "Steps aside when the front app's menus are long enough to reach the island. Needs Accessibility.",
                        bundle: .module))
            },
            // Full screen.
            SettingsRow(
                id: "fullScreen", title: String(localized: "In full screen", bundle: .module), section: visibility,
                keywords: ["full screen", "video", "movie", "game"]
            ) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: BehaviorSettings.fullScreen,
                    title: String(localized: "In full screen", bundle: .module),
                    choices: [
                        SettingChoice(.show, String(localized: "Keep showing", bundle: .module)),
                        SettingChoice(.hideForMedia, String(localized: "Hide while video plays", bundle: .module)),
                        SettingChoice(.hideAll, String(localized: "Always hide", bundle: .module)),
                    ])
            },
            // Mission Control.
            SettingsRow(
                id: "hideInMissionControl", title: String(localized: "Hide in Mission Control", bundle: .module),
                section: visibility, keywords: ["expose", "app exposé", "spaces"]
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.hideInMissionControl,
                    title: String(localized: "Hide in Mission Control", bundle: .module),
                    detail: String(localized: "Also in App Exposé.", bundle: .module))
            },
            // App list.
            SettingsRow(
                id: "hiddenApps", title: String(localized: "Hide in these apps", bundle: .module),
                section: visibility, keywords: ["apps", "exclude", "blacklist", "ignore"]
            ) {
                // The list.
                AppListRow(
                    settings: settings, key: BehaviorSettings.hiddenApps,
                    title: String(localized: "Hide in these apps", bundle: .module))
            },
            // Capture privacy.
            SettingsRow(
                id: "capturePrivacy", title: String(localized: "In screenshots and recordings", bundle: .module),
                section: privacy, keywords: ["screen sharing", "zoom", "recording", "screenshot", "privacy", "capture"]
            ) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: BehaviorSettings.capturePrivacy,
                    title: String(localized: "In screenshots and recordings", bundle: .module),
                    detail: String(
                        localized:
                            "\"Hidden everywhere\" also takes the island off your own screen while something is capturing it.",
                        bundle: .module),
                    choices: [
                        SettingChoice(.visible, String(localized: "Visible", bundle: .module)),
                        SettingChoice(.hiddenFromCaptures, String(localized: "Hidden from captures", bundle: .module)),
                        SettingChoice(.hiddenEverywhere, String(localized: "Hidden everywhere", bundle: .module)),
                    ])
            },
            // Mirroring.
            SettingsRow(
                id: "hideWhileMirroring", title: String(localized: "Hide while mirroring", bundle: .module),
                section: privacy, keywords: ["projector", "airplay", "mirror", "presentation"]
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.hideWhileMirroring,
                    title: String(localized: "Hide while mirroring", bundle: .module))
            },
            // Swipes.
            SettingsRow(
                id: "swipeGestures", title: String(localized: "Two-finger swipes", bundle: .module), section: gestures,
                keywords: ["trackpad", "swipe", "gesture", "scroll"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.swipeGestures,
                    title: String(localized: "Two-finger swipes", bundle: .module),
                    detail: String(
                        localized:
                            "Swipe down on the island to open it, up to close it, sideways in the top row to change tabs.",
                        bundle: .module))
            },
            // Double-click.
            SettingsRow(
                id: "doubleClickToOpen", title: String(localized: "Double-click to open", bundle: .module),
                section: gestures, keywords: ["click", "accidental"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.doubleClickToOpen,
                    title: String(localized: "Double-click to open", bundle: .module),
                    detail: String(localized: "Avoids opening it by accident.", bundle: .module))
            },
            // Displays.
            SettingsRow(
                id: "displays", title: String(localized: "Show the island on", bundle: .module), section: displays,
                keywords: ["monitor", "external", "screen", "shape", "pill", "notch"]
            ) {
                // One switch and shape per display.
                DisplayListRow(settings: settings, directory: services.displays)
            },
            // Popups.
            SettingsRow(
                id: "popupsFollowPointer",
                title: String(localized: "Notifications only on the display with the pointer", bundle: .module),
                section: displays, keywords: ["popup", "notification", "monitor"]
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: DisplaySettings.popupsFollowPointer,
                    title: String(localized: "Notifications only on the display with the pointer", bundle: .module))
            },
        ]
    }

    /// Tabs: what it opens on, the bar, each tab and the header buttons (CORE-06…08).
    /// - Parameter services: The shared services.
    static func tabs(_ services: CoreSettingsServices) -> SettingsPage {
        // Shorthand.
        let settings = services.settings
        // The opening heading.
        let opening = String(localized: "Opening", bundle: .module)
        // The bar heading.
        let bar = String(localized: "Tab bar", bundle: .module)
        // The tabs heading.
        let tabs = String(localized: "Tabs", bundle: .module)
        // The buttons heading.
        let buttons = String(localized: "Header buttons", bundle: .module)
        // Build the page.
        return SettingsPage(
            id: CorePageID.tabs,
            title: String(localized: "Tabs", bundle: .module),
            systemImage: "rectangle.3.group",
            order: 20,
            rows: [
                // Default tab.
                SettingsRow(
                    id: "defaultTab", title: String(localized: "Open on", bundle: .module), section: opening,
                    keywords: ["default", "start", "first tab", "last used"]
                ) {
                    // A menu of tabs.
                    DefaultTabRow(services: services.island)
                },
                // Activity.
                SettingsRow(
                    id: "openOnActivity", title: String(localized: "Open on the current activity", bundle: .module),
                    section: opening, keywords: ["now playing", "timer", "activity"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: TabSettings.openOnActivity,
                        title: String(localized: "Open on the current activity", bundle: .module),
                        detail: String(
                            localized: "Jumps to Now Playing or a running timer when one is active.", bundle: .module))
                },
                // Placement.
                SettingsRow(
                    id: "tabPlacement", title: String(localized: "Position", bundle: .module), section: bar,
                    keywords: ["tab bar", "dock", "header", "bottom"]
                ) {
                    // Three choices.
                    ChoicePickerRow(
                        settings: settings, key: TabSettings.placement,
                        title: String(localized: "Position", bundle: .module),
                        choices: [
                            SettingChoice(.besideNotch, String(localized: "Beside the notch", bundle: .module)),
                            SettingChoice(.header, String(localized: "Below the notch", bundle: .module)),
                            SettingChoice(.dock, String(localized: "Dock at the bottom", bundle: .module)),
                        ], segmented: true)
                },
                // Labels.
                SettingsRow(
                    id: "tabLabels", title: String(localized: "Show tab names", bundle: .module), section: bar,
                    keywords: ["labels", "text", "icons only"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: TabSettings.showLabels,
                        title: String(localized: "Show tab names", bundle: .module))
                },
                // How to use them.
                SettingsRow(
                    id: "tabKeysInfo", title: String(localized: "Keyboard", bundle: .module), section: bar,
                    keywords: ["command", "arrows", "⌘1", "keys", "resize", "corner", "right-click"]
                ) {
                    // Explanation.
                    Text(
                        "When you open the island with a click or the shortcut, ⌘1–⌘9 and the arrow keys switch tabs. Drag the panel's bottom-right corner to give a tab its own size. Right-click a tab to move it to All Tools or the menu bar.",
                        bundle: .module
                    )
                    // Dimmed.
                    .foregroundStyle(.secondary)
                },
                // Every tab.
                SettingsRow(
                    id: "tabList", title: String(localized: "Tabs", bundle: .module), section: tabs,
                    keywords: ["favorites", "all tools", "menu bar", "order", "shortcut", "size"]
                ) {
                    // One block per tab.
                    TabArrangementRow(services: services.island)
                },
                // Header buttons.
                SettingsRow(
                    id: "headerButtons", title: String(localized: "Buttons", bundle: .module), section: buttons,
                    keywords: ["pin", "settings", "hide", "header"]
                ) {
                    // Which and in what order.
                    HeaderButtonListRow(services: services.island, key: TabSettings.headerButtons)
                },
                // Hover labels.
                SettingsRow(
                    id: "headerHoverLabels", title: String(localized: "Show names on hover", bundle: .module),
                    section: buttons, keywords: ["tooltip", "labels"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: TabSettings.headerHoverLabels,
                        title: String(localized: "Show names on hover", bundle: .module))
                },
            ], settingPrefixes: ["tabs.", "header."])
    }
}
