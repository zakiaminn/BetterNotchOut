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
            title: String(localized: "Appearance", bundle: .texts),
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
        let section = String(localized: "Shape and size", bundle: .texts)
        // The rows.
        return [
            // Size.
            SettingsRow(
                id: "pillScale", title: String(localized: "Island size", bundle: .texts), section: section,
                keywords: ["pill", "scale", "bigger", "smaller", "width"]
            ) {
                // 70–140 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.pillScale,
                    title: String(localized: "Island size", bundle: .texts), range: AppearanceSettings.pillScaleRange,
                    step: 0.05, format: NumberSliderRow.percent)
            },
            // Extra height.
            SettingsRow(
                id: "pillExtraHeight", title: String(localized: "Extra height", bundle: .texts), section: section,
                keywords: ["pill", "height", "taller", "align", "notch"], isMore: true
            ) {
                // 0–6 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.pillExtraHeight,
                    title: String(localized: "Extra height", bundle: .texts),
                    range: AppearanceSettings.pillExtraHeightRange, step: 1, format: NumberSliderRow.points)
            },
            // Per-display shape lives with the displays.
            SettingsRow(
                id: "shapeInfo", title: String(localized: "Shape per display", bundle: .texts), section: section,
                keywords: ["notch", "pill", "floating", "monitor", "external"], isMore: true
            ) {
                // Explanation.
                Text(
                    "Choose hugging the notch or a floating pill for each display in Behavior → Displays.",
                    bundle: .texts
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
        let material = String(localized: "Material", bundle: .texts)
        // The fill heading.
        let fill = String(localized: "Fill", bundle: .texts)
        // The rows.
        return [
            // Solid or glass.
            SettingsRow(
                id: "material", title: String(localized: "Material", bundle: .texts), section: material,
                keywords: ["glass", "liquid glass", "blur", "translucent", "solid"]
            ) {
                // Two choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.material,
                    title: String(localized: "Material", bundle: .texts),
                    detail: String(
                        localized: "Glass uses Liquid Glass on macOS 26 and a blur on older systems.", bundle: .texts),
                    choices: [
                        SettingChoice(.solid, String(localized: "Solid", bundle: .texts)),
                        SettingChoice(.glass, String(localized: "Glass", bundle: .texts)),
                    ], segmented: true)
            },
            // Translucency.
            SettingsRow(
                id: "translucency", title: String(localized: "Translucency", bundle: .texts), section: material,
                keywords: ["glass", "transparent", "opacity"], isMore: true
            ) {
                // 0–100 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.translucency,
                    title: String(localized: "Translucency", bundle: .texts), range: 0...1, step: 0.05,
                    format: NumberSliderRow.percent)
            },
            // Highlighted edge.
            SettingsRow(
                id: "highlightEdge", title: String(localized: "Highlighted edge", bundle: .texts), section: material,
                keywords: ["border", "outline", "stroke", "rim"], isMore: true
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.highlightEdge,
                    title: String(localized: "Highlighted edge", bundle: .texts))
            },
            // Fill style.
            SettingsRow(
                id: "fillStyle", title: String(localized: "Fill", bundle: .texts), section: fill,
                keywords: ["color", "gradient", "background", "black"]
            ) {
                // Four choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.fillStyle,
                    title: String(localized: "Fill", bundle: .texts),
                    choices: [
                        SettingChoice(.black, String(localized: "Black", bundle: .texts)),
                        SettingChoice(.color, String(localized: "Color", bundle: .texts)),
                        SettingChoice(.linearGradient, String(localized: "Linear gradient", bundle: .texts)),
                        SettingChoice(.radialGradient, String(localized: "Radial gradient", bundle: .texts)),
                    ])
            },
            // First color.
            SettingsRow(
                id: "fillColor", title: String(localized: "Color", bundle: .texts), section: fill,
                keywords: ["fill", "tint", "background"]
            ) {
                // A color well.
                ColorSettingRow(
                    settings: settings, key: AppearanceSettings.fillColor,
                    title: String(localized: "Color", bundle: .texts))
            },
            // Second color.
            SettingsRow(
                id: "fillSecondColor", title: String(localized: "Second color", bundle: .texts), section: fill,
                keywords: ["gradient", "end color"], isMore: true
            ) {
                // A color well.
                ColorSettingRow(
                    settings: settings, key: AppearanceSettings.fillSecondColor,
                    title: String(localized: "Second color", bundle: .texts))
            },
            // Angle.
            SettingsRow(
                id: "fillAngle", title: String(localized: "Gradient angle", bundle: .texts), section: fill,
                keywords: ["direction", "rotation"], isMore: true
            ) {
                // 0–360°.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.fillAngle,
                    title: String(localized: "Gradient angle", bundle: .texts), range: 0...360, step: 15,
                    format: NumberSliderRow.degrees)
            },
            // Opacity.
            SettingsRow(
                id: "fillOpacity", title: String(localized: "Fill opacity", bundle: .texts), section: fill,
                keywords: ["transparent", "alpha"], isMore: true
            ) {
                // 0–100 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.fillOpacity,
                    title: String(localized: "Fill opacity", bundle: .texts), range: 0.2...1, step: 0.05,
                    format: NumberSliderRow.percent)
            },
            // Fade the bottom edge.
            SettingsRow(
                id: "fadeBottomEdge", title: String(localized: "Fade the bottom edge", bundle: .texts), section: fill,
                keywords: ["fade", "soft", "blend"], isMore: true
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.fadeBottomEdge,
                    title: String(localized: "Fade the bottom edge", bundle: .texts))
            },
            // Pill matches the panel.
            SettingsRow(
                id: "pillMatchesPanel", title: String(localized: "Closed island uses the fill too", bundle: .texts),
                section: fill, keywords: ["pill", "match", "closed"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.pillMatchesPanel,
                    title: String(localized: "Closed island uses the fill too", bundle: .texts),
                    detail: String(
                        localized: "Otherwise the closed island stays black, like the notch.", bundle: .texts))
            },
            // Back to black.
            SettingsRow(
                id: "resetFill", title: String(localized: "Reset to black", bundle: .texts), section: fill,
                keywords: ["default", "black", "undo"]
            ) {
                // Label plus button.
                LabeledContent(String(localized: "Reset to black", bundle: .texts)) {
                    // One tap.
                    Button(String(localized: "Reset", bundle: .texts)) {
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
                id: "monochrome", title: String(localized: "Monochrome", bundle: .texts), section: fill,
                keywords: ["color", "accent", "white", "gray"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.monochrome,
                    title: String(localized: "Monochrome", bundle: .texts),
                    detail: String(localized: "Icons, accents and levels stay white.", bundle: .texts))
            },
            // Color-coded levels.
            SettingsRow(
                id: "colorCodedLevels", title: String(localized: "Color-coded levels", bundle: .texts),
                section: fill, keywords: ["battery", "red", "amber", "green", "usage"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.colorCodedLevels,
                    title: String(localized: "Color-coded levels", bundle: .texts),
                    detail: String(
                        localized: "Low levels turn red, middle ones amber, good ones green.", bundle: .texts))
            },
        ]
    }

    /// The pill clock and the open panel's size (LOOK-05, LOOK-06).
    /// - Parameter services: The shared services.
    private static func panelRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The clock heading.
        let clock = String(localized: "Clock", bundle: .texts)
        // The panel heading.
        let panel = String(localized: "Open panel", bundle: .texts)
        // The rows.
        return [
            // Clock on or off.
            SettingsRow(
                id: "clockEnabled", title: String(localized: "Show the time on the pill", bundle: .texts),
                section: clock, keywords: ["clock", "time", "date", "external"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.clockEnabled,
                    title: String(localized: "Show the time on the pill", bundle: .texts),
                    detail: String(localized: "On displays without a notch.", bundle: .texts))
            },
            // 12/24 h.
            SettingsRow(
                id: "clockHourCycle", title: String(localized: "Time format", bundle: .texts), section: clock,
                keywords: ["12", "24", "hour", "am", "pm"], isMore: true
            ) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.clockHourCycle,
                    title: String(localized: "Time format", bundle: .texts),
                    choices: [
                        SettingChoice(.system, String(localized: "System", bundle: .texts)),
                        SettingChoice(.twelve, String(localized: "12-hour", bundle: .texts)),
                        SettingChoice(.twentyFour, String(localized: "24-hour", bundle: .texts)),
                    ], segmented: true)
            },
            // Date.
            SettingsRow(
                id: "clockDateStyle", title: String(localized: "Date", bundle: .texts), section: clock,
                keywords: ["day", "weekday", "month"], isMore: true
            ) {
                // Five choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.clockDateStyle,
                    title: String(localized: "Date", bundle: .texts),
                    choices: [
                        SettingChoice(.none, String(localized: "None", bundle: .texts)),
                        SettingChoice(.weekday, String(localized: "Weekday", bundle: .texts)),
                        SettingChoice(.weekdayAndDay, String(localized: "Weekday and day", bundle: .texts)),
                        SettingChoice(.monthAndDay, String(localized: "Month and day", bundle: .texts)),
                        SettingChoice(.full, String(localized: "Weekday, month and day", bundle: .texts)),
                    ])
            },
            // Width.
            SettingsRow(
                id: "panelWidth", title: String(localized: "Width", bundle: .texts), section: panel,
                keywords: ["panel", "wide", "size"], isMore: true
            ) {
                // 440–900 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.panelWidth,
                    title: String(localized: "Width", bundle: .texts), range: AppearanceSettings.panelWidthRange,
                    step: 10, format: NumberSliderRow.points)
            },
            // Fixed or dynamic.
            SettingsRow(
                id: "panelHeightMode", title: String(localized: "Height", bundle: .texts), section: panel,
                keywords: ["dynamic", "fixed", "tall", "fit"], isMore: true
            ) {
                // Two choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.panelHeightMode,
                    title: String(localized: "Height", bundle: .texts),
                    detail: String(localized: "Dynamic fits each tab, up to the maximum.", bundle: .texts),
                    choices: [
                        SettingChoice(.fixed, String(localized: "Fixed", bundle: .texts)),
                        SettingChoice(.dynamic, String(localized: "Dynamic", bundle: .texts)),
                    ], segmented: true)
            },
            // Fixed height.
            SettingsRow(
                id: "panelHeight", title: String(localized: "Fixed height", bundle: .texts), section: panel,
                keywords: ["panel", "tall", "size"], isMore: true
            ) {
                // 110–520 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.panelHeight,
                    title: String(localized: "Fixed height", bundle: .texts),
                    range: AppearanceSettings.panelHeightRange, step: 10, format: NumberSliderRow.points)
            },
            // Maximum height.
            SettingsRow(
                id: "panelMaxHeight", title: String(localized: "Maximum height", bundle: .texts), section: panel,
                keywords: ["dynamic", "limit", "cap"], isMore: true
            ) {
                // 110–520 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.panelMaxHeight,
                    title: String(localized: "Maximum height", bundle: .texts),
                    range: AppearanceSettings.panelHeightRange, step: 10, format: NumberSliderRow.points)
            },
            // Presets.
            SettingsRow(
                id: "panelPresets", title: String(localized: "Presets", bundle: .texts), section: panel,
                keywords: ["compact", "default", "small"], isMore: true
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
        let section = String(localized: "Text", bundle: .texts)
        // The rows.
        return [
            // Typeface.
            SettingsRow(
                id: "fontDesign", title: String(localized: "Font", bundle: .texts), section: section,
                keywords: ["typeface", "rounded", "serif", "monospaced"], isMore: true
            ) {
                // Four choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.fontDesign,
                    title: String(localized: "Font", bundle: .texts),
                    choices: [
                        SettingChoice(.system, String(localized: "System", bundle: .texts)),
                        SettingChoice(.rounded, String(localized: "Rounded", bundle: .texts)),
                        SettingChoice(.serif, String(localized: "Serif", bundle: .texts)),
                        SettingChoice(.monospaced, String(localized: "Monospaced", bundle: .texts)),
                    ])
            },
            // Size.
            SettingsRow(
                id: "textSize", title: String(localized: "Text size", bundle: .texts), section: section,
                keywords: ["font size", "larger", "smaller", "accessibility"]
            ) {
                // Four choices.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.textSize,
                    title: String(localized: "Text size", bundle: .texts),
                    choices: [
                        SettingChoice(.small, String(localized: "Small", bundle: .texts)),
                        SettingChoice(.standard, String(localized: "Standard", bundle: .texts)),
                        SettingChoice(.large, String(localized: "Large", bundle: .texts)),
                        SettingChoice(.extraLarge, String(localized: "Extra large", bundle: .texts)),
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
        let section = String(localized: "Motion", bundle: .texts)
        // The rows.
        return [
            // Style.
            SettingsRow(
                id: "motionStyle", title: String(localized: "Animation style", bundle: .texts), section: section,
                keywords: ["spring", "bouncy", "snappy", "gentle"], isMore: true
            ) {
                // Four presets.
                ChoicePickerRow(
                    settings: settings, key: AppearanceSettings.motionStyle,
                    title: String(localized: "Animation style", bundle: .texts),
                    choices: [
                        SettingChoice(.balanced, String(localized: "Balanced", bundle: .texts)),
                        SettingChoice(.snappy, String(localized: "Snappy", bundle: .texts)),
                        SettingChoice(.bouncy, String(localized: "Bouncy", bundle: .texts)),
                        SettingChoice(.gentle, String(localized: "Gentle", bundle: .texts)),
                    ], segmented: true)
            },
            // Speed.
            SettingsRow(
                id: "motionSpeed", title: String(localized: "Animation speed", bundle: .texts), section: section,
                keywords: ["fast", "slow", "multiplier"], isMore: true
            ) {
                // 0.5–2×.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.motionSpeed,
                    title: String(localized: "Animation speed", bundle: .texts), range: MotionSystem.speedRange,
                    step: 0.1, format: NumberSliderRow.multiplier)
            },
            // Reduce Motion.
            SettingsRow(
                id: "reduceMotion", title: String(localized: "Reduce motion", bundle: .texts), section: section,
                keywords: ["accessibility", "fade", "no animation"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.reduceMotion,
                    title: String(localized: "Reduce motion", bundle: .texts),
                    detail: String(
                        localized:
                            "Cross-fades instead of springs. Also on when Reduce Motion is on in System Settings.",
                        bundle: .texts))
            },
            // Haptics.
            SettingsRow(
                id: "haptics", title: String(localized: "Trackpad haptics", bundle: .texts), section: section,
                keywords: ["feedback", "vibration", "force touch"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.haptics,
                    title: String(localized: "Trackpad haptics", bundle: .texts),
                    detail: String(localized: "A light tap when the island opens or changes tab.", bundle: .texts))
            },
        ]
    }

    /// Minimal layout, notifications-only mode and hiding the notch (LOOK-10…12).
    /// - Parameter services: The shared services.
    private static func modeRows(_ services: CoreSettingsServices) -> [SettingsRow] {
        // Shorthand.
        let settings = services.settings
        // The minimal heading.
        let minimal = String(localized: "Minimal layout", bundle: .texts)
        // The screen heading.
        let screen = String(localized: "Notch and screen corners", bundle: .texts)
        // The rows.
        return [
            // Minimal on or off.
            SettingsRow(
                id: "minimalEnabled", title: String(localized: "Minimal layout", bundle: .texts), section: minimal,
                keywords: ["compact", "smaller", "simple"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.minimalEnabled,
                    title: String(localized: "Minimal layout", bundle: .texts),
                    detail: String(
                        localized: "A smaller island with only the tabs and buttons you pick. Other settings are kept.",
                        bundle: .texts))
            },
            // Scale.
            SettingsRow(
                id: "minimalScale", title: String(localized: "Minimal size", bundle: .texts), section: minimal,
                keywords: ["scale", "smaller"], isMore: true
            ) {
                // 60–100 %.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.minimalScale,
                    title: String(localized: "Minimal size", bundle: .texts),
                    range: AppearanceSettings.minimalScaleRange, step: 0.05, format: NumberSliderRow.percent)
            },
            // Tabs.
            SettingsRow(
                id: "minimalTabs", title: String(localized: "Tabs in the minimal layout", bundle: .texts),
                section: minimal, keywords: ["choose", "tabs"], isMore: true
            ) {
                // One switch per tab.
                MinimalTabsRow(services: services.island)
            },
            // Buttons.
            SettingsRow(
                id: "minimalButtons", title: String(localized: "Buttons in the minimal layout", bundle: .texts),
                section: minimal, keywords: ["choose", "header"], isMore: true
            ) {
                // Which buttons and their order.
                HeaderButtonListRow(services: services.island, choices: .minimal(in: settings))
            },
            // Notifications only.
            SettingsRow(
                id: "notificationsOnly", title: String(localized: "Notifications only", bundle: .texts),
                section: minimal, keywords: ["popups", "never open", "quiet"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.notificationsOnly,
                    title: String(localized: "Notifications only", bundle: .texts),
                    detail: String(
                        localized:
                            "The island never opens on hover or click and only shows notifications. Right-click it for Settings.",
                        bundle: .texts))
            },
            // Black out the menu bar strip.
            SettingsRow(
                id: "hideNotch", title: String(localized: "Hide the notch", bundle: .texts), section: screen,
                keywords: ["black", "menu bar", "camera", "bezel"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.hideNotch,
                    title: String(localized: "Hide the notch", bundle: .texts),
                    detail: String(
                        localized: "Blacks out the menu bar strip on displays with a notch, so the notch blends in.",
                        bundle: .texts))
            },
            // Round the corners.
            SettingsRow(
                id: "roundScreenCorners", title: String(localized: "Round the screen corners", bundle: .texts),
                section: screen, keywords: ["corners", "rounded", "radius"], isMore: true
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: AppearanceSettings.roundScreenCorners,
                    title: String(localized: "Round the screen corners", bundle: .texts))
            },
            // Radius.
            SettingsRow(
                id: "screenCornerRadius", title: String(localized: "Corner radius", bundle: .texts), section: screen,
                keywords: ["corners", "rounded"], isMore: true
            ) {
                // 4–24 pt.
                NumberSliderRow(
                    settings: settings, key: AppearanceSettings.screenCornerRadius,
                    title: String(localized: "Corner radius", bundle: .texts),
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
                id: "activityHover", title: String(localized: "Show details on hover", bundle: .texts),
                section: section, keywords: ["activity", "mini player", "peek", "hover", "now playing"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: ActivitySettings.hoverShowsDetails,
                    title: String(localized: "Show details on hover", bundle: .texts),
                    detail: String(
                        localized:
                            "Resting the pointer on an activity shows its controls instead of opening the panel. Click to open.",
                        bundle: .texts))
            },
            // Split island.
            SettingsRow(
                id: "activitySplit", title: String(localized: "Split between two activities", bundle: .texts),
                section: section, keywords: ["activity", "split", "two", "both sides"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: ActivitySettings.splitIsland,
                    title: String(localized: "Split between two activities", bundle: .texts),
                    detail: String(
                        localized: "When two things happen at once, each gets one side of the notch.", bundle: .texts))
            },
            // Line under popups.
            SettingsRow(
                id: "activityLine", title: String(localized: "Keep a line under popups", bundle: .texts),
                section: section, keywords: ["activity", "popup", "line", "covered"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: ActivitySettings.lineUnderPopups,
                    title: String(localized: "Keep a line under popups", bundle: .texts),
                    detail: String(
                        localized: "A popup over an activity shows a short line in the activity's color.",
                        bundle: .texts))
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
        let visibility = String(localized: "Visibility", bundle: .texts)
        // The privacy heading.
        let privacy = String(localized: "Screen sharing", bundle: .texts)
        // The gestures heading.
        let gestures = String(localized: "Gestures", bundle: .texts)
        // The displays heading.
        let displays = String(localized: "Displays", bundle: .texts)
        // The live activities heading.
        let activities = String(localized: "Live activities", bundle: .texts)
        // The rows.
        return activityRows(settings, section: activities) + [
            // Invisible until hover.
            SettingsRow(
                id: "invisibleUntilHover", title: String(localized: "Invisible until hovered", bundle: .texts),
                section: visibility, keywords: ["hide", "hidden", "transparent", "pill"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.invisibleUntilHover,
                    title: String(localized: "Invisible until hovered", bundle: .texts),
                    detail: String(localized: "Activities and notifications still appear.", bundle: .texts))
            },
            // Menus.
            SettingsRow(
                id: "hideWhenMenusOverlap", title: String(localized: "Hide when menus reach it", bundle: .texts),
                section: visibility, keywords: ["menu bar", "overlap", "menus"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.hideWhenMenusOverlap,
                    title: String(localized: "Hide when menus reach it", bundle: .texts),
                    detail: String(
                        localized:
                            "Steps aside when the front app's menus are long enough to reach the island. Needs Accessibility.",
                        bundle: .texts))
            },
            // Full screen.
            SettingsRow(
                id: "fullScreen", title: String(localized: "In full screen", bundle: .texts), section: visibility,
                keywords: ["full screen", "video", "movie", "game"]
            ) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: BehaviorSettings.fullScreen,
                    title: String(localized: "In full screen", bundle: .texts),
                    choices: [
                        SettingChoice(.show, String(localized: "Keep showing", bundle: .texts)),
                        SettingChoice(.hideForMedia, String(localized: "Hide while video plays", bundle: .texts)),
                        SettingChoice(.hideAll, String(localized: "Always hide", bundle: .texts)),
                    ])
            },
            // Mission Control.
            SettingsRow(
                id: "hideInMissionControl", title: String(localized: "Hide in Mission Control", bundle: .texts),
                section: visibility, keywords: ["expose", "app exposé", "spaces"], isMore: true
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.hideInMissionControl,
                    title: String(localized: "Hide in Mission Control", bundle: .texts),
                    detail: String(localized: "Also in App Exposé.", bundle: .texts))
            },
            // App list.
            SettingsRow(
                id: "hiddenApps", title: String(localized: "Hide in these apps", bundle: .texts),
                section: visibility, keywords: ["apps", "exclude", "blacklist", "ignore"], isMore: true
            ) {
                // The list.
                AppListRow(
                    settings: settings, key: BehaviorSettings.hiddenApps,
                    title: String(localized: "Hide in these apps", bundle: .texts))
            },
            // Capture privacy.
            SettingsRow(
                id: "capturePrivacy", title: String(localized: "In screenshots and recordings", bundle: .texts),
                section: privacy, keywords: ["screen sharing", "zoom", "recording", "screenshot", "privacy", "capture"]
            ) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: BehaviorSettings.capturePrivacy,
                    title: String(localized: "In screenshots and recordings", bundle: .texts),
                    detail: String(
                        localized:
                            "\"Hidden everywhere\" also takes the island off your own screen while something is capturing it.",
                        bundle: .texts),
                    choices: [
                        SettingChoice(.visible, String(localized: "Visible", bundle: .texts)),
                        SettingChoice(.hiddenFromCaptures, String(localized: "Hidden from captures", bundle: .texts)),
                        SettingChoice(.hiddenEverywhere, String(localized: "Hidden everywhere", bundle: .texts)),
                    ])
            },
            // Mirroring.
            SettingsRow(
                id: "hideWhileMirroring", title: String(localized: "Hide while mirroring", bundle: .texts),
                section: privacy, keywords: ["projector", "airplay", "mirror", "presentation"], isMore: true
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.hideWhileMirroring,
                    title: String(localized: "Hide while mirroring", bundle: .texts))
            },
            // Swipes.
            SettingsRow(
                id: "swipeGestures", title: String(localized: "Two-finger swipes", bundle: .texts), section: gestures,
                keywords: ["trackpad", "swipe", "gesture", "scroll"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.swipeGestures,
                    title: String(localized: "Two-finger swipes", bundle: .texts),
                    detail: String(
                        localized:
                            "Swipe down on the island to open it, up to close it, sideways in the top row to change tabs.",
                        bundle: .texts))
            },
            // Double-click.
            SettingsRow(
                id: "doubleClickToOpen", title: String(localized: "Double-click to open", bundle: .texts),
                section: gestures, keywords: ["click", "accidental"], isMore: true
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: BehaviorSettings.doubleClickToOpen,
                    title: String(localized: "Double-click to open", bundle: .texts),
                    detail: String(localized: "Avoids opening it by accident.", bundle: .texts))
            },
            // Displays.
            SettingsRow(
                id: "displays", title: String(localized: "Show the island on", bundle: .texts), section: displays,
                keywords: ["monitor", "external", "screen", "shape", "pill", "notch"]
            ) {
                // One switch and shape per display.
                DisplayListRow(settings: settings, directory: services.displays)
            },
            // Popups.
            SettingsRow(
                id: "popupsFollowPointer",
                title: String(localized: "Notifications only on the display with the pointer", bundle: .texts),
                section: displays, keywords: ["popup", "notification", "monitor"], isMore: true
            ) {
                // Toggle.
                SettingToggleRow(
                    settings: settings, key: DisplaySettings.popupsFollowPointer,
                    title: String(localized: "Notifications only on the display with the pointer", bundle: .texts))
            },
        ]
    }

    /// Tabs: what it opens on, the bar, each tab and the header buttons (CORE-06…08).
    /// - Parameter services: The shared services.
    static func tabs(_ services: CoreSettingsServices) -> SettingsPage {
        // Shorthand.
        let settings = services.settings
        // The opening heading.
        let opening = String(localized: "Opening", bundle: .texts)
        // The bar heading.
        let bar = String(localized: "Tab bar", bundle: .texts)
        // The tabs heading.
        let tabs = String(localized: "Tabs", bundle: .texts)
        // The buttons heading.
        let buttons = String(localized: "Header buttons", bundle: .texts)
        // Build the page.
        var page = SettingsPage(
            id: CorePageID.tabs,
            title: String(localized: "Tabs", bundle: .texts),
            systemImage: "rectangle.3.group",
            order: 20,
            rows: [
                // Default tab.
                SettingsRow(
                    id: "defaultTab", title: String(localized: "Open on", bundle: .texts), section: opening,
                    keywords: ["default", "start", "first tab", "last used"]
                ) {
                    // A menu of tabs.
                    DefaultTabRow(services: services.island)
                },
                // Activity.
                SettingsRow(
                    id: "openOnActivity", title: String(localized: "Open on the current activity", bundle: .texts),
                    section: opening, keywords: ["now playing", "timer", "activity"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: TabSettings.openOnActivity,
                        title: String(localized: "Open on the current activity", bundle: .texts),
                        detail: String(
                            localized: "Jumps to Now Playing or a running timer when one is active.", bundle: .texts))
                },
                // Placement.
                SettingsRow(
                    id: "tabPlacement", title: String(localized: "Position", bundle: .texts), section: bar,
                    keywords: ["tab bar", "dock", "header", "bottom"]
                ) {
                    // Three choices.
                    ChoicePickerRow(
                        settings: settings, key: TabSettings.placement,
                        title: String(localized: "Position", bundle: .texts),
                        choices: [
                            SettingChoice(.besideNotch, String(localized: "Beside the notch", bundle: .texts)),
                            SettingChoice(.header, String(localized: "Below the notch", bundle: .texts)),
                            SettingChoice(.dock, String(localized: "Dock at the bottom", bundle: .texts)),
                        ], segmented: true)
                },
                // Labels.
                SettingsRow(
                    id: "tabLabels", title: String(localized: "Show tab names", bundle: .texts), section: bar,
                    keywords: ["labels", "text", "icons only"], isMore: true
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: TabSettings.showLabels,
                        title: String(localized: "Show tab names", bundle: .texts))
                },
                // How to use them.
                SettingsRow(
                    id: "tabKeysInfo", title: String(localized: "Keyboard", bundle: .texts), section: bar,
                    keywords: ["command", "arrows", "⌘1", "keys", "resize", "corner", "right-click"], isMore: true
                ) {
                    // Explanation.
                    Text(
                        "When you open the island with a click or the shortcut, ⌘1–⌘9 and the arrow keys switch tabs. Drag the panel's bottom-right corner to give a tab its own size. Right-click a tab to move it to All Tools or the menu bar.",
                        bundle: .texts
                    )
                    // Dimmed.
                    .foregroundStyle(.secondary)
                },
                // Every tab.
                SettingsRow(
                    id: "tabList", title: String(localized: "Tabs", bundle: .texts), section: tabs,
                    keywords: ["favorites", "all tools", "menu bar", "order", "shortcut", "size"]
                ) {
                    // One block per tab.
                    TabArrangementRow(services: services.island)
                },
                // Header buttons.
                SettingsRow(
                    id: "headerButtons", title: String(localized: "Buttons", bundle: .texts), section: buttons,
                    keywords: ["pin", "settings", "hide", "header"]
                ) {
                    // Which and in what order.
                    HeaderButtonListRow(services: services.island, choices: .standard(in: settings))
                },
                // Hover labels.
                SettingsRow(
                    id: "headerHoverLabels", title: String(localized: "Show names on hover", bundle: .texts),
                    section: buttons, keywords: ["tooltip", "labels"], isMore: true
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: TabSettings.headerHoverLabels,
                        title: String(localized: "Show names on hover", bundle: .texts))
                },
            ], settingPrefixes: ["tabs.", "header."])
        // Whatever is turned on keeps the button it's started with.
        page.startButtons = services.features.featureTypes.compactMap { $0.startButton?.id }
        // Ready.
        return page
    }
}
