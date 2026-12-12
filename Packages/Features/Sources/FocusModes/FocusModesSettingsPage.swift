// Foundation provides URL.
import Foundation
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Focus Modes page in Settings.
extension FocusModesFeature {
    /// The page: which shortcut switches to each mode, the status icon, and the permission.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let switching = String(localized: "Switching", bundle: .module)
        // Display.
        let display = String(localized: "Show", bundle: .module)
        // Permission.
        let permission = String(localized: "Permission", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "moon.circle",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The shortcuts.
                SettingsRow(
                    id: "shortcuts", title: String(localized: "Shortcut for each mode", bundle: .module),
                    section: switching, keywords: ["shortcuts", "focus", "do not disturb", "switch"]
                ) {
                    // A field per mode.
                    FocusShortcutsRow(settings: settings, directory: FocusDatabase.directory)
                },
                // The status icon.
                SettingsRow(
                    id: "showStatus",
                    title: String(localized: "Show the current mode beside the notch", bundle: .module),
                    section: display, keywords: ["status", "icon", "notch"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: FocusModesSettings.showStatus,
                        title: String(localized: "Show the current mode beside the notch", bundle: .module))
                },
                // The popup.
                SettingsRow(
                    id: "popup", title: String(localized: "Show a popup when the Focus changes", bundle: .module),
                    section: display, keywords: ["popup", "focus", "change", "notification"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: FocusModesSettings.popup,
                        title: String(localized: "Show a popup when the Focus changes", bundle: .module))
                },
            ] + context.permissionRows(Array(requiredPermissions).sorted(), section: permission))
    }
}

/// One text field per Focus mode (plus "Off") naming the shortcut that turns it on.
struct FocusShortcutsRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The Focus database folder.
    let directory: URL
    /// The modes, once read.
    @State private var modes: [FocusMode] = []
    /// Whether the read finished.
    @State private var loaded = false

    /// The explanation and the fields.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // How it works.
            Text(
                "macOS doesn't let apps turn Focus modes on. Make a shortcut in Shortcuts with “Set Focus”, then type its name here.",
                bundle: .module
            )
            // Small.
            .font(.callout)
            // Dimmed.
            .foregroundStyle(.secondary)
            // Wrap.
            .fixedSize(horizontal: false, vertical: true)
            // Nothing readable.
            if loaded, modes.isEmpty {
                // Hint.
                Text("No Focus modes found. Allow Full Disk Access below to read them.", bundle: .module)
                    // Small.
                    .font(.callout)
            }
            // Each mode, then Off.
            ForEach(modes, id: \.id) { mode in
                // The mode's field.
                field(key: mode.id, label: mode.name)
            }
            // Off.
            if !modes.isEmpty {
                // Turning Focus off.
                field(key: FocusShortcutMap.offKey, label: String(localized: "Off", bundle: .module))
            }
        }
        // Read the modes off the main thread.
        .task {
            // The folder, captured.
            let directory = directory
            // A small file read.
            let snapshot = await Task.detached { FocusStore.read(from: directory) }.value
            // Show them.
            modes = snapshot.modes
            // Done.
            loaded = true
        }
    }

    /// A labeled field bound to one entry of the shortcut map.
    /// - Parameters:
    ///   - key: The mode's ID or the off key.
    ///   - label: The label.
    private func field(key: String, label: String) -> some View {
        // A binding through the stored lines.
        let binding = Binding<String>(
            get: { FocusShortcutMap(lines: settings[FocusModesSettings.shortcuts])[key] ?? "" },
            set: { newValue in
                // The current map.
                var map = FocusShortcutMap(lines: settings[FocusModesSettings.shortcuts])
                // Change one entry.
                map[key] = newValue.trimmingCharacters(in: .whitespaces)
                // Store it.
                settings[FocusModesSettings.shortcuts] = map.lines
            })
        // Label and field.
        return LabeledContent(label) {
            // The shortcut's name.
            TextField(label, text: binding, prompt: Text("Shortcut name", bundle: .module))
                // No label inside.
                .labelsHidden()
                // A fixed width.
                .frame(maxWidth: 220)
        }
    }
}
