// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The To-Do page in Settings.
extension ToDoFeature {
    /// The page: the switch, when ticked items clear, and a button that clears them now.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "checklist",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The clearing rule.
                SettingsRow(
                    id: "clearing", title: String(localized: "Clear ticked items", bundle: .module),
                    keywords: ["clear", "done", "ticked", "checked", "remove", "tidy"]
                ) {
                    // A menu of three.
                    ChoicePickerRow(
                        settings: settings, key: ToDoSettings.clearing,
                        title: String(localized: "Clear ticked items", bundle: .module),
                        detail: String(
                            localized: "Ticked items leave the list by themselves. The list stays on this Mac.",
                            bundle: .module),
                        choices: [
                            // An hour later.
                            SettingChoice(.afterAnHour, String(localized: "After an hour", bundle: .module)),
                            // The next morning.
                            SettingChoice(.nextDay, String(localized: "At the start of the next day", bundle: .module)),
                            // Never.
                            SettingChoice(.never, String(localized: "Never", bundle: .module)),
                        ])
                },
                // Clear now.
                SettingsRow(
                    id: "removeTicked", title: String(localized: "Remove ticked items now", bundle: .module),
                    keywords: ["clear", "done", "ticked", "remove", "now"]
                ) {
                    // A button over the saved list.
                    ToDoRemoveTickedRow(settings: settings)
                },
            ])
    }
}

/// A button that removes every ticked item from the saved list.
struct ToDoRemoveTickedRow: View {
    /// The settings store holding the list.
    let settings: SettingsStore

    /// Label and button.
    var body: some View {
        // The saved list, read live so the button greys out once nothing is ticked.
        let list = ToDoList(json: settings[ToDoSettings.items])
        // Label on the left, button on the right.
        LabeledContent {
            // The button.
            Button {
                // A copy to change.
                var cleared = list
                // Drop ticked lines.
                cleared.removeTicked()
                // Save it; a running feature picks the change up.
                settings[ToDoSettings.items] = cleared.json
            } label: {
                // Label.
                Text("Remove", bundle: .module)
            }
            // Nothing ticked, nothing to remove.
            .disabled(list.items.allSatisfy { !$0.isDone })
        } label: {
            // The row's label.
            Text("Remove ticked items now", bundle: .module)
        }
    }
}
