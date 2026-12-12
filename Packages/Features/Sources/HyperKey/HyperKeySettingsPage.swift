// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the status.
import SwiftUI

extension HyperKeyFeature {
    /// The Hyper Key page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let access = String(localized: "Permission", bundle: .module)
        // What it does.
        let key = String(localized: "Caps Lock", bundle: .module)
        // Row titles.
        let status = String(localized: "Status", bundle: .module)
        // Tapped.
        let escape = String(localized: "Tap alone for Escape", bundle: .module)
        // Which modifiers.
        let shift = String(localized: "Include ⇧", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "capslock",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // Whether it works.
                SettingsRow(id: "status", title: status, section: key, keywords: ["caps lock", "hidutil"]) {
                    // As it is now.
                    HyperKeyStatusRow(title: status)
                },
                // Tapped.
                SettingsRow(id: "escape", title: escape, section: key, keywords: ["esc", "caps lock", "vim"]) {
                    // On or off.
                    SettingToggleRow(settings: settings, key: HyperKeySettings.tapIsEscape, title: escape)
                },
                // Which modifiers.
                SettingsRow(id: "shift", title: shift, section: key, keywords: ["meh", "modifiers", "shift"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: HyperKeySettings.includesShift, title: shift,
                        detail: String(
                            localized: "Off, holding Caps Lock is ⌃⌥⌘, and adding ⇧ gives a second set of shortcuts.",
                            bundle: .module))
                },
            ])
    }
}

/// Says whether Caps Lock is the Hyper key right now.
struct HyperKeyStatusRow: View {
    /// The label.
    let title: String

    /// What the state means.
    private var text: String {
        // By state.
        switch HyperKeyStatus.shared.state {
        // Nothing changed.
        case .off: String(localized: "Off. Caps Lock works as usual.", bundle: .module)
        // A moment.
        case .starting: String(localized: "Starting…", bundle: .module)
        // Working.
        case .on:
            String(
                localized: "On. Caps Lock goes back to normal when you turn this off or quit the app.", bundle: .module)
        // Not allowed.
        case .refused:
            String(
                localized: "macOS didn't allow Caps Lock to be remapped, so it still works as usual.", bundle: .module)
        }
    }

    /// The label and the state.
    var body: some View {
        // Label and value.
        LabeledContent(title) {
            // The state.
            Text(verbatim: text)
                // Quiet.
                .foregroundStyle(.secondary)
                // Against the edge.
                .multilineTextAlignment(.trailing)
        }
    }
}
