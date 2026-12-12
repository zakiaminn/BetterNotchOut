// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Quick Notes page in Settings.
extension QuickNotesFeature {
    /// The page: the switch and the Notes folder.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "note.text",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The folder.
                SettingsRow(
                    id: "folder", title: String(localized: "Notes folder", bundle: .module),
                    keywords: ["folder", "notes", "apple notes", "save"]
                ) {
                    // A text field.
                    QuickNotesFolderRow(settings: settings)
                },
            ])
    }
}

/// The name of the Notes folder new notes go to.
struct QuickNotesFolderRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Field and explanation.
    var body: some View {
        // Label on the left, field on the right.
        LabeledContent {
            // Bound straight to the store.
            TextField(text: settings.binding(QuickNotesSettings.folder), prompt: Text(NotesScript.defaultFolder)) {
                // The label, for VoiceOver.
                Text(NotesScript.defaultFolder)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // A fixed width keeps rows aligned.
            .frame(width: 180)
        } label: {
            // The label.
            Text("Notes folder", bundle: .module)
            // The explanation, shown smaller by the form.
            Text(
                "In your default Notes account; made if it doesn't exist. The first save asks you to let BetterNotchOut control Notes.",
                bundle: .module)
        }
    }
}
