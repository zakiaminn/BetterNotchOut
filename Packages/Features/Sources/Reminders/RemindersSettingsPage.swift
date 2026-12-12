// AppKit provides NSWorkspace, to open Todoist's settings page.
import AppKit
// NotchKit provides the settings page and row types and the Keychain store.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Reminders page in Settings.
extension RemindersFeature {
    /// The page: the switch, the source, and the Todoist token.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The Todoist heading.
        let todoist = String(localized: "Todoist", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "checklist.checked",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Where tasks come from.
                SettingsRow(
                    id: "source", title: String(localized: "Tasks from", bundle: .module),
                    keywords: ["source", "reminders", "todoist", "tasks", "apple"]
                ) {
                    // Two side-by-side choices.
                    ChoicePickerRow(
                        settings: settings, key: RemindersSettings.source,
                        title: String(localized: "Tasks from", bundle: .module),
                        detail: String(
                            localized:
                                "Pick the list or project new tasks go to from the menu beside the field in the Reminders tab.",
                            bundle: .module),
                        choices: [
                            // Apple Reminders.
                            SettingChoice(.appleReminders, String(localized: "Apple Reminders", bundle: .module)),
                            // Todoist.
                            SettingChoice(.todoist, String(localized: "Todoist", bundle: .module)),
                        ], segmented: true)
                },
                // The token.
                SettingsRow(
                    id: "todoistToken", title: String(localized: "API token", bundle: .module), section: todoist,
                    keywords: ["todoist", "token", "api", "key"]
                ) {
                    // Field, buttons and state; the Keychain is read only when the row shows.
                    TodoistTokenRow(secrets: KeychainStore())
                },
            ])
    }
}

/// Where the user pastes their Todoist API token. It goes straight to the Keychain and is never
/// shown again; the row only says whether one is saved.
struct TodoistTokenRow: View {
    /// Where the token is kept.
    let secrets: any SecretStore
    /// What's typed in the field.
    @State private var typed = ""
    /// Whether a token is saved; nil until the Keychain has been read.
    @State private var isSaved: Bool?

    /// Todoist's page where the user finds their token.
    static let integrationsURL = URL(string: "https://app.todoist.com/app/settings/integrations")

    /// Field, buttons, explanation.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // Field and buttons.
            HStack {
                // Hidden typing.
                SecureField(text: $typed, prompt: Text("API token", bundle: .module)) {
                    // The label, for VoiceOver.
                    Text("API token", bundle: .module)
                }
                // Bordered, with the hint inside rather than as a form label.
                .textFieldStyle(.roundedBorder)
                // The hint says what the field is.
                .labelsHidden()
                // Save it.
                Button {
                    // Store it in the Keychain.
                    secrets.setSecret(typed.trimmingCharacters(in: .whitespacesAndNewlines), for: Self.account)
                    // Clear the field so it isn't kept in memory longer than needed.
                    typed = ""
                    // Show the new state.
                    isSaved = true
                } label: {
                    // Label.
                    Text("Save", bundle: .module)
                }
                // Nothing typed, nothing to save.
                .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // Remove the saved one.
                if isSaved == true {
                    // Delete from the Keychain.
                    Button {
                        // Nil deletes it.
                        secrets.setSecret(nil, for: Self.account)
                        // Show the new state.
                        isSaved = false
                    } label: {
                        // Label.
                        Text("Remove", bundle: .module)
                    }
                }
            }
            // State and where to find a token.
            Text(stateText)
                // Smaller.
                .font(.callout)
                // Dimmed.
                .foregroundStyle(.secondary)
                // Wrap freely.
                .fixedSize(horizontal: false, vertical: true)
            // A link to Todoist's settings.
            if let url = Self.integrationsURL {
                // Opens in the browser.
                Button {
                    // Hand the link to the browser.
                    NSWorkspace.shared.open(url)
                } label: {
                    // Label.
                    Text("Find your token in Todoist", bundle: .module)
                }
                // Looks like a link.
                .buttonStyle(.link)
            }
        }
        // Read the Keychain once the row is on screen.
        .task {
            // Whether a token exists; the token itself is never shown.
            isSaved = secrets.secret(for: Self.account) != nil
        }
    }

    /// The Keychain account name.
    static var account: String {
        // Shared with the feature.
        RemindersSettings.todoistTokenAccount
    }

    /// Whether a token is saved, and what using Todoist sends.
    private var stateText: String {
        // Saved or not.
        let state =
            isSaved == true
            ? String(localized: "A token is saved in the Keychain.", bundle: .module)
            : String(localized: "No token saved.", bundle: .module)
        // What turning it on sends.
        let privacy = String(
            localized:
                "With Todoist picked, the tab sends this token to Todoist to read, add and complete your tasks.",
            bundle: .module)
        // Both.
        return state + " " + privacy
    }
}
