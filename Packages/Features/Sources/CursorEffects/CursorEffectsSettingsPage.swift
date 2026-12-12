import NotchKit
import SwiftUI

extension CursorEffectsFeature {
    /// The Cursor Effects page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let effects = String(localized: "Effects", bundle: .module)
        // The pointer.
        let pointer = String(localized: "Pointer", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "cursorarrow.rays",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Ripples.
                SettingsRow(
                    id: "ripples", title: String(localized: "Click ripples", bundle: .module), section: effects,
                    keywords: ["click"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.ripples,
                        title: String(localized: "Click ripples", bundle: .module))
                },
                // Halo.
                SettingsRow(
                    id: "halo", title: String(localized: "Halo", bundle: .module), section: effects,
                    keywords: ["highlight", "circle"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.halo,
                        title: String(localized: "Halo", bundle: .module))
                },
                // Trail.
                SettingsRow(
                    id: "trail", title: String(localized: "Trail", bundle: .module), section: effects,
                    keywords: ["motion"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.trail,
                        title: String(localized: "Trail", bundle: .module))
                },
                // Spotlight.
                SettingsRow(
                    id: "spotlight", title: String(localized: "Spotlight", bundle: .module), section: effects,
                    keywords: ["dim", "focus"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.spotlight,
                        title: String(localized: "Spotlight", bundle: .module),
                        detail: String(
                            localized: "Hold ⌃⌥ and move the pointer to dim everything around it.", bundle: .module))
                },
                // Color.
                SettingsRow(
                    id: "color", title: String(localized: "Color", bundle: .module), section: effects,
                    keywords: ["colour"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: CursorEffectsSettings.color,
                        title: String(localized: "Color", bundle: .module),
                        choices: [
                            SettingChoice("yellow", String(localized: "Yellow", bundle: .module)),
                            SettingChoice("red", String(localized: "Red", bundle: .module)),
                            SettingChoice("blue", String(localized: "Blue", bundle: .module)),
                            SettingChoice("green", String(localized: "Green", bundle: .module)),
                        ], segmented: true)
                },
                // Size.
                SettingsRow(
                    id: "pointerScale", title: String(localized: "Pointer size", bundle: .module), section: pointer,
                    keywords: ["big", "larger"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: CursorEffectsSettings.pointerScale,
                        title: String(localized: "Pointer size", bundle: .module),
                        detail: String(
                            localized: "While the effects are on. Your usual size comes back when they're off.",
                            bundle: .module),
                        choices: [1.0, 1.5, 2.0, 3.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number)×", bundle: .module))
                        },
                        segmented: true)
                },
                // Hide when idle.
                SettingsRow(
                    id: "hideWhenIdle", title: String(localized: "Hide pointer when idle", bundle: .module),
                    section: pointer, keywords: ["hide", "idle"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.hideWhenIdle,
                        title: String(localized: "Hide pointer when idle", bundle: .module))
                },
                // How long.
                SettingsRow(
                    id: "idleSeconds", title: String(localized: "Hide after", bundle: .module), section: pointer,
                    keywords: ["idle", "delay"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: CursorEffectsSettings.idleSeconds,
                        title: String(localized: "Hide after", bundle: .module),
                        choices: [2.0, 3.0, 5.0, 10.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number) s", bundle: .module))
                        },
                        segmented: true)
                },
                // The shortcut.
                SettingsRow(
                    id: "toggleKey", title: String(localized: "Turn on or off", bundle: .module), section: effects,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Turn on or off", bundle: .module))
                },
            ])
    }
}
