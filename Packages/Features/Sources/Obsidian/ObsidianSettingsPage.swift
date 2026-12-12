// AppKit provides NSOpenPanel.
import AppKit
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Obsidian page in Settings.
extension ObsidianFeature {
    /// The page: the switch, the vault and the note.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The note heading.
        let note = String(localized: "Note", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "checklist",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The vault.
                SettingsRow(
                    id: "vault", title: String(localized: "Vault", bundle: .module), section: note,
                    keywords: ["vault", "folder", "obsidian", "markdown"]
                ) {
                    // The path and a Choose button.
                    ObsidianVaultRow(settings: settings)
                },
                // The note.
                SettingsRow(
                    id: "note", title: String(localized: "Note", bundle: .module), section: note,
                    keywords: ["note", "file", "tasks", "checkboxes", "todo"]
                ) {
                    // A menu of the vault's notes.
                    ObsidianNotePickerRow(settings: settings)
                },
            ])
    }
}

/// The chosen vault, and a button that picks another with an open panel.
struct ObsidianVaultRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Label, path and button.
    var body: some View {
        // The saved path.
        let path = settings[ObsidianSettings.vaultPath]
        // Label on the left, button on the right.
        LabeledContent {
            // Opens the panel.
            Button {
                // Pick a folder.
                chooseVault()
            } label: {
                // Label.
                Text("Choose…", bundle: .module)
            }
        } label: {
            // The heading.
            Text("Vault", bundle: .module)
            // The folder, shortened with "~", or that none is chosen.
            Text(
                path.isEmpty
                    ? String(localized: "No vault chosen.", bundle: .module)
                    : (path as NSString).abbreviatingWithTildeInPath)
        }
    }

    /// Shows an open panel for folders and saves the choice, clearing the note.
    private func chooseVault() {
        // A panel for one folder.
        let panel = NSOpenPanel()
        // Folders only.
        panel.canChooseDirectories = true
        // Not files.
        panel.canChooseFiles = false
        // Just one.
        panel.allowsMultipleSelection = false
        // The button's wording.
        panel.prompt = String(localized: "Choose Vault", bundle: .module)
        // What to pick.
        panel.message = String(localized: "Choose the folder of your Obsidian vault.", bundle: .module)
        // Start at the current vault, if any.
        let current = settings[ObsidianSettings.vaultPath]
        // Only when one is chosen.
        if !current.isEmpty { panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true) }
        // Modal over Settings; nothing changes if it's cancelled.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // The same vault again keeps the note.
        guard url.path != current else { return }
        // Save the folder.
        settings[ObsidianSettings.vaultPath] = url.path
        // A note from the old vault doesn't apply.
        settings.reset(ObsidianSettings.notePath)
    }
}

/// A menu of the vault's notes, listed off the main actor when the vault changes.
struct ObsidianNotePickerRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The notes found, or nil while listing.
    @State private var list: ObsidianNoteList?

    /// The menu, or why there isn't one.
    var body: some View {
        // The chosen vault.
        let vault = settings[ObsidianSettings.vaultPath]
        // The chosen note.
        let note = settings[ObsidianSettings.notePath]
        // Bound to the setting.
        Picker(selection: settings.binding(ObsidianSettings.notePath)) {
            // Nothing chosen.
            Text("None", bundle: .module).tag("")
            // A saved note that isn't listed (yet) still has a matching item.
            if !note.isEmpty, list?.paths.contains(note) != true {
                // Its path.
                Text(verbatim: note).tag(note)
            }
            // Every note in the vault.
            ForEach(list?.paths ?? [], id: \.self) { path in
                // Its path inside the vault.
                Text(verbatim: path).tag(path)
            }
        } label: {
            // The heading.
            Text("Note", bundle: .module)
            // What happens, or what's in the way.
            Text(detail(vault: vault))
        }
        // A pop-up menu.
        .pickerStyle(.menu)
        // Off until there's a vault.
        .disabled(vault.isEmpty)
        // List again whenever the vault changes.
        .task(id: vault) {
            // Listing.
            list = nil
            // Off the main actor.
            list = await ObsidianFileStore().markdownFiles(inVault: vault)
        }
    }

    /// The line under the label.
    /// - Parameter vault: The chosen vault.
    private func detail(vault: String) -> String {
        // No vault yet.
        guard !vault.isEmpty else { return String(localized: "Choose a vault first.", bundle: .module) }
        // Still listing.
        guard let list else { return String(localized: "Looking for notes…", bundle: .module) }
        // Nothing found.
        guard !list.paths.isEmpty else {
            // Say so.
            return String(localized: "This folder has no Markdown notes.", bundle: .module)
        }
        // Cut short.
        if list.isTruncated {
            // How many are shown.
            return String(localized: "Showing the first \(list.paths.count) notes.", bundle: .module)
        }
        // What the card does with it.
        return String(
            localized: "The card shows this note's - [ ] and - [x] lines; ticking one saves the note.", bundle: .module)
    }
}
