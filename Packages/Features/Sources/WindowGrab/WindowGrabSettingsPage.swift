// NotchKit provides the settings page and rows.
import NotchKit

extension WindowGrabFeature {
    /// The Move Windows Anywhere page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let access = String(localized: "Permission", bundle: .texts)
        // How it works.
        let keys = String(localized: "Keys", bundle: .texts)
        // What it leaves alone.
        let apps = String(localized: "Apps", bundle: .texts)
        // Row titles.
        let modifiers = String(localized: "Hold", bundle: .texts)
        // Right button.
        let resizes = String(localized: "Resize with the right button", bundle: .texts)
        // No button.
        let clickless = String(localized: "Move without clicking", bundle: .texts)
        // Raising.
        let raises = String(localized: "Bring the window to the front", bundle: .texts)
        // Exceptions.
        let ignored = String(localized: "Leave these apps alone", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName,
            systemImage: "arrow.up.and.down.and.arrow.left.and.right", order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // Which modifiers.
                SettingsRow(id: "modifiers", title: modifiers, section: keys, keywords: ["modifier", "drag", "move"]) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: WindowGrabSettings.modifiers, title: modifiers,
                        detail: String(
                            localized: "Then drag anywhere in a window, without aiming for its title bar.",
                            bundle: .texts),
                        choices: GrabModifiers.allCases.map { SettingChoice($0.rawValue, $0.symbols) })
                },
                // Right button.
                SettingsRow(id: "resizes", title: resizes, section: keys, keywords: ["resize", "corner", "right-drag"])
                {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: WindowGrabSettings.resizes, title: resizes,
                        detail: String(
                            localized: "The corner nearest the pointer follows it; the opposite one stays.",
                            bundle: .texts))
                },
                // No button.
                SettingsRow(id: "clickless", title: clickless, section: keys, keywords: ["hover", "pointer"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: WindowGrabSettings.movesWithoutClick, title: clickless,
                        detail: String(
                            localized: "The window under the pointer follows it while the keys are held.",
                            bundle: .texts))
                },
                // Raising.
                SettingsRow(id: "raises", title: raises, section: keys, keywords: ["focus", "front", "raise"]) {
                    // On or off.
                    SettingToggleRow(settings: settings, key: WindowGrabSettings.raises, title: raises)
                },
                // Exceptions.
                SettingsRow(id: "ignored", title: ignored, section: apps, keywords: ["ignore", "exclude", "exception"])
                {
                    // Bundle IDs.
                    AppListRow(settings: settings, key: WindowGrabSettings.ignoredApps, title: ignored)
                },
            ])
    }
}
