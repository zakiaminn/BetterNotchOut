import NotchKit
import SwiftUI

extension CursorEffectsFeature {
    /// The Cursor Effects page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let effects = String(localized: "Effects", bundle: .texts)
        // The pointer.
        let pointer = String(localized: "Pointer", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "cursorarrow.rays",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Ripples.
                SettingsRow(
                    id: "ripples", title: String(localized: "Click ripples", bundle: .texts), section: effects,
                    keywords: ["click"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.ripples,
                        title: String(localized: "Click ripples", bundle: .texts))
                },
                // Halo.
                SettingsRow(
                    id: "halo", title: String(localized: "Halo", bundle: .texts), section: effects,
                    keywords: ["highlight", "circle"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.halo,
                        title: String(localized: "Halo", bundle: .texts))
                },
                // Trail.
                SettingsRow(
                    id: "trail", title: String(localized: "Trail", bundle: .texts), section: effects,
                    keywords: ["motion"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.trail,
                        title: String(localized: "Trail", bundle: .texts))
                },
                // Spotlight.
                SettingsRow(
                    id: "spotlight", title: String(localized: "Spotlight", bundle: .texts), section: effects,
                    keywords: ["dim", "focus"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.spotlight,
                        title: String(localized: "Spotlight", bundle: .texts),
                        detail: String(
                            localized: "Hold ⌃⌥ and move the pointer to dim everything around it.", bundle: .texts))
                },
                // Color.
                SettingsRow(
                    id: "color", title: String(localized: "Color", bundle: .texts), section: effects,
                    keywords: ["colour"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: CursorEffectsSettings.color,
                        title: String(localized: "Color", bundle: .texts),
                        choices: [
                            SettingChoice("yellow", String(localized: "Yellow", bundle: .texts)),
                            SettingChoice("red", String(localized: "Red", bundle: .texts)),
                            SettingChoice("blue", String(localized: "Blue", bundle: .texts)),
                            SettingChoice("green", String(localized: "Green", bundle: .texts)),
                        ], segmented: true)
                },
                // Size.
                SettingsRow(
                    id: "pointerScale", title: String(localized: "Pointer size", bundle: .texts), section: pointer,
                    keywords: ["big", "larger"], isMore: true
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: CursorEffectsSettings.pointerScale,
                        title: String(localized: "Pointer size", bundle: .texts),
                        detail: String(
                            localized: "While the effects are on. Your usual size comes back when they're off.",
                            bundle: .texts),
                        choices: [1.0, 1.5, 2.0, 3.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number)×", bundle: .texts))
                        },
                        segmented: true)
                },
                // Hide when idle.
                SettingsRow(
                    id: "hideWhenIdle", title: String(localized: "Hide pointer when idle", bundle: .texts),
                    section: pointer, keywords: ["hide", "idle"], isMore: true
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CursorEffectsSettings.hideWhenIdle,
                        title: String(localized: "Hide pointer when idle", bundle: .texts))
                },
                // How long.
                SettingsRow(
                    id: "idleSeconds", title: String(localized: "Hide after", bundle: .texts), section: pointer,
                    keywords: ["idle", "delay"], isMore: true
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: CursorEffectsSettings.idleSeconds,
                        title: String(localized: "Hide after", bundle: .texts),
                        choices: [2.0, 3.0, 5.0, 10.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number) s", bundle: .texts))
                        },
                        segmented: true)
                },
                // The shortcut.
                SettingsRow(
                    id: "toggleKey", title: String(localized: "Turn on or off", bundle: .texts), section: effects,
                    keywords: ["hotkey"], isMore: true
                ) {
                    // Recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Turn on or off", bundle: .texts))
                },
            ])
    }
}
