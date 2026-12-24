// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the texts.
import SwiftUI

/// The Hide Menu Bar Icons page.
@MainActor
enum MenuBarIconsSettingsPage {
    /// Builds the page.
    /// - Parameter context: What the page reads and changes.
    static func make(_ context: FeatureSettingsContext) -> SettingsPage {
        // Shorthand.
        let settings = context.settings
        // The sections.
        let options = String(localized: "Showing and hiding", bundle: .texts)
        // The apps that stay.
        let always = String(localized: "Always shown", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: MenuBarIconsFeature.id), title: MenuBarIconsFeature.displayName,
            systemImage: "menubar.rectangle", order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How it works.
                SettingsRow(
                    id: "howTo", title: String(localized: "Choosing what hides", bundle: .texts), section: options,
                    keywords: ["drag", "arrange", "line", "arrow"]
                ) {
                    // Dragging is macOS's own way.
                    Text(
                        "Hold ⌘ and drag an icon to the left of the line to hide it, or to the right of the arrow to keep it.",
                        bundle: .texts
                    )
                    // A hint.
                    .foregroundStyle(.secondary)
                },
                // Hovering.
                SettingsRow(
                    id: "revealsOnHover",
                    title: String(localized: "Show when the pointer is on the arrow", bundle: .texts),
                    section: options, keywords: ["hover"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: MenuBarIconsSettings.revealsOnHover,
                        title: String(localized: "Show when the pointer is on the arrow", bundle: .texts))
                },
                // Hiding again.
                SettingsRow(
                    id: "hidesAfter", title: String(localized: "Hide again", bundle: .texts), section: options,
                    keywords: ["auto", "delay", "seconds"]
                ) {
                    // A few lengths.
                    ChoicePickerRow(
                        settings: settings, key: MenuBarIconsSettings.hidesAfter,
                        title: String(localized: "Hide again", bundle: .texts),
                        choices: [
                            SettingChoice(5, String(localized: "After 5 seconds", bundle: .texts)),
                            SettingChoice(10, String(localized: "After 10 seconds", bundle: .texts)),
                            SettingChoice(30, String(localized: "After 30 seconds", bundle: .texts)),
                            SettingChoice(0, String(localized: "Never", bundle: .texts)),
                        ])
                },
                // The second line.
                SettingsRow(
                    id: "hasAlwaysHidden",
                    title: String(localized: "Second line for always-hidden icons", bundle: .texts),
                    section: options, keywords: ["section", "option"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: MenuBarIconsSettings.hasAlwaysHidden,
                        title: String(localized: "Second line for always-hidden icons", bundle: .texts),
                        detail: String(
                            localized: "Icons left of it only show when you click the arrow with ⌥ held.",
                            bundle: .texts))
                },
                // The keys.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Show or hide", bundle: .texts), section: options,
                    keywords: ["keyboard", "shortcut", "keys"]
                ) {
                    // The recorder.
                    FeatureShortcutRow(
                        name: MenuBarIconsFeature.shortcut.rawValue,
                        title: String(localized: "Show or hide", bundle: .texts))
                },
                // The apps that stay.
                SettingsRow(
                    id: "alwaysShown", title: String(localized: "Apps whose icons stay", bundle: .texts),
                    section: always,
                    keywords: ["apps", "keep", "list"]
                ) {
                    // The list, and how it's used.
                    VStack(alignment: .leading, spacing: 6) {
                        // The apps.
                        AppListRow(
                            settings: settings, key: MenuBarIconsSettings.alwaysShown,
                            title: String(localized: "Apps whose icons stay", bundle: .texts))
                        // Never by itself: the pointer moves.
                        Text(
                            "Run “Move Always-Shown Icons Next to the Clock” from the command palette to move them right of the arrow. Your pointer moves for a moment.",
                            bundle: .texts
                        )
                        // A hint.
                        .font(.caption).foregroundStyle(.secondary)
                    }
                },
            ] + context.permissionRows([.accessibility], section: always))
    }
}
