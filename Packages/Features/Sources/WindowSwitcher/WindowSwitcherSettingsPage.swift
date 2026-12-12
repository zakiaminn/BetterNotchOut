// NotchKit provides the settings page and rows.
import NotchKit

extension WindowSwitcherFeature {
    /// The Window Switcher page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The previews' permission, known even before the feature first runs.
        context.permissions.register(.screenRecording)
        // The sections.
        let access = String(localized: "Permissions", bundle: .module)
        // Shortcuts.
        let keyboard = String(localized: "Keyboard", bundle: .module)
        // What's listed.
        let list = String(localized: "List", bundle: .module)
        // Row titles.
        let all = String(localized: "Every window", bundle: .module)
        // The front app's.
        let app = String(localized: "The front app's windows", bundle: .module)
        // Staying open.
        let stays = String(localized: "Stay open after letting go", bundle: .module)
        // Pictures.
        let previews = String(localized: "Live previews", bundle: .module)
        // The Dock's.
        let minimized = String(localized: "Windows in the Dock", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "macwindow.on.rectangle",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()]
                + context.permissionRows([.accessibility, .screenRecording], section: access) + [
                    // ⌥Tab.
                    SettingsRow(id: "all", title: all, section: keyboard, keywords: ["shortcut", "tab", "switch"]) {
                        // Recordable.
                        FeatureShortcutRow(allShortcut, title: all)
                    },
                    // ⌥`.
                    SettingsRow(id: "app", title: app, section: keyboard, keywords: ["shortcut", "switch"]) {
                        // Recordable.
                        FeatureShortcutRow(appShortcut, title: app)
                    },
                    // Staying open.
                    SettingsRow(id: "stays", title: stays, section: keyboard, keywords: ["hold", "release"]) {
                        // On or off.
                        SettingToggleRow(
                            settings: settings, key: WindowSwitcherSettings.staysOpen, title: stays,
                            detail: String(
                                localized: "Then pick with the arrow keys and Return, or a click.", bundle: .module))
                    },
                    // Pictures.
                    SettingsRow(id: "previews", title: previews, section: list, keywords: ["thumbnail", "picture"]) {
                        // On or off.
                        SettingToggleRow(
                            settings: settings, key: WindowSwitcherSettings.previews, title: previews,
                            detail: String(
                                localized:
                                    "Needs Screen Recording. Pictures are taken only while the switcher is open and never saved; without it, icons and titles are shown.",
                                bundle: .module))
                    },
                    // The Dock's.
                    SettingsRow(id: "minimized", title: minimized, section: list, keywords: ["minimized", "hidden"]) {
                        // On or off.
                        SettingToggleRow(settings: settings, key: WindowSwitcherSettings.minimized, title: minimized)
                    },
                ])
    }
}
