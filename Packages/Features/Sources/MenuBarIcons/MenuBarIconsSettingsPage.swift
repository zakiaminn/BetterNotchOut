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
        let options = String(localized: "Showing and hiding", bundle: .module)
        // The apps that stay.
        let always = String(localized: "Always shown", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: MenuBarIconsFeature.id), title: MenuBarIconsFeature.displayName,
            systemImage: "menubar.rectangle", order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How it works.
                SettingsRow(
                    id: "howTo", title: String(localized: "Choosing what hides", bundle: .module), section: options,
                    keywords: ["drag", "arrange", "line", "arrow"]
                ) {
                    // Dragging is macOS's own way.
                    Text(
                        "Hold ⌘ and drag an icon to the left of the line to hide it, or to the right of the arrow to keep it.",
                        bundle: .module
                    )
                    // A hint.
                    .foregroundStyle(.secondary)
                },
                // Hovering.
                SettingsRow(
                    id: "revealsOnHover",
                    title: String(localized: "Show when the pointer is on the arrow", bundle: .module),
                    section: options, keywords: ["hover"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: MenuBarIconsSettings.revealsOnHover,
                        title: String(localized: "Show when the pointer is on the arrow", bundle: .module))
                },
                // Hiding again.
                SettingsRow(
                    id: "hidesAfter", title: String(localized: "Hide again", bundle: .module), section: options,
                    keywords: ["auto", "delay", "seconds"]
                ) {
                    // A few lengths.
                    ChoicePickerRow(
                        settings: settings, key: MenuBarIconsSettings.hidesAfter,
                        title: String(localized: "Hide again", bundle: .module),
                        choices: [
                            SettingChoice(5, String(localized: "After 5 seconds", bundle: .module)),
                            SettingChoice(10, String(localized: "After 10 seconds", bundle: .module)),
                            SettingChoice(30, String(localized: "After 30 seconds", bundle: .module)),
                            SettingChoice(0, String(localized: "Never", bundle: .module)),
                        ])
                },
                // The second line.
                SettingsRow(
                    id: "hasAlwaysHidden",
                    title: String(localized: "Second line for always-hidden icons", bundle: .module),
                    section: options, keywords: ["section", "option"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: MenuBarIconsSettings.hasAlwaysHidden,
                        title: String(localized: "Second line for always-hidden icons", bundle: .module),
                        detail: String(
                            localized: "Icons left of it only show when you click the arrow with ⌥ held.",
                            bundle: .module))
                },
                // The keys.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Show or hide", bundle: .module), section: options,
                    keywords: ["keyboard", "shortcut", "keys"]
                ) {
                    // The recorder.
                    FeatureShortcutRow(
                        name: MenuBarIconsFeature.shortcut.rawValue,
                        title: String(localized: "Show or hide", bundle: .module))
                },
                // The apps that stay.
                SettingsRow(
                    id: "alwaysShown", title: String(localized: "Apps whose icons stay", bundle: .module),
                    section: always,
                    keywords: ["apps", "keep", "list"]
                ) {
                    // The list, and how it's used.
                    VStack(alignment: .leading, spacing: 6) {
                        // The apps.
                        AppListRow(
                            settings: settings, key: MenuBarIconsSettings.alwaysShown,
                            title: String(localized: "Apps whose icons stay", bundle: .module))
                        // Never by itself: the pointer moves.
                        Text(
                            "Run “Move Always-Shown Icons Next to the Clock” from the command palette to move them right of the arrow. Your pointer moves for a moment.",
                            bundle: .module
                        )
                        // A hint.
                        .font(.caption).foregroundStyle(.secondary)
                    }
                },
            ] + context.permissionRows([.accessibility], section: always))
    }
}
