import AppKit
import SwiftUI

/// Picks the folder captures are saved to, or goes back to the system's screenshot folder.
public struct CaptureFolderRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The chosen path, mirrored for the view.
    @State private var path: String

    /// Creates the row.
    /// - Parameter settings: The settings store.
    public init(settings: SettingsStore) {
        // Keep the store.
        self.settings = settings
        // Start from the saved choice.
        _path = State(initialValue: settings.value(CaptureSettings.folder))
    }

    /// The folder actually used now.
    private var shown: String {
        // The resolved folder, with the home folder shortened.
        (CaptureFiles.folder(setting: path).path as NSString).abbreviatingWithTildeInPath
    }

    /// The row.
    public var body: some View {
        // Label, path and buttons.
        HStack {
            // The label and where things go.
            VStack(alignment: .leading, spacing: 2) {
                // The label.
                Text("Save to", bundle: .module)
                // The folder in use.
                Text(
                    path.isEmpty
                        ? String(localized: "\(shown) (the system's screenshot folder)", bundle: .module) : shown
                )
                // Small and dim.
                .font(.caption).foregroundStyle(.secondary)
                // Long paths cut in the middle.
                .lineLimit(1).truncationMode(.middle)
            }
            // Push the buttons right.
            Spacer()
            // Back to the default.
            if !path.isEmpty {
                // Clears the choice.
                Button(String(localized: "Use Default", bundle: .module)) {
                    // Empty means the system's folder.
                    set("")
                }
            }
            // Choose a folder.
            Button(String(localized: "Choose…", bundle: .module)) {
                // A folder picker.
                let panel = NSOpenPanel()
                // Folders only.
                panel.canChooseDirectories = true
                // No files.
                panel.canChooseFiles = false
                // One.
                panel.allowsMultipleSelection = false
                // New folders are fine.
                panel.canCreateDirectories = true
                // Start where things go now.
                panel.directoryURL = CaptureFiles.folder(setting: path)
                // Save the choice.
                if panel.runModal() == .OK, let url = panel.url { set(url.path) }
            }
        }
    }

    /// Saves a choice.
    /// - Parameter value: The path, or empty for the default.
    private func set(_ value: String) {
        // Mirror it.
        path = value
        // Save it.
        settings.set(value, for: CaptureSettings.folder)
    }
}

/// Edits a capture file-name pattern and shows an example.
public struct CapturePatternRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The pattern's key.
    let key: SettingKey<String>
    /// The row's label.
    let title: String
    /// The pattern, mirrored for the view.
    @State private var pattern: String

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The pattern's key.
    ///   - title: The row's label.
    public init(settings: SettingsStore, key: SettingKey<String>, title: String) {
        // Keep the store.
        self.settings = settings
        // Keep the key.
        self.key = key
        // Keep the label.
        self.title = title
        // Start from the saved pattern.
        _pattern = State(initialValue: settings.value(key))
    }

    /// The row.
    public var body: some View {
        // The field and the example under it.
        VStack(alignment: .leading, spacing: 4) {
            // Label and field.
            HStack {
                // The label.
                Text(title)
                // Push the field right.
                Spacer()
                // The pattern.
                TextField(title, text: $pattern)
                    // No label beside it.
                    .labelsHidden()
                    // A fixed width.
                    .frame(width: 260)
                    // Save on Return.
                    .onSubmit(save)
                    // And whenever it changes.
                    .onChange(of: pattern) { _, _ in save() }
            }
            // What the tokens mean and an example.
            Text(
                "{date}, {time}, {app} and {n} are filled in. Example: \(CaptureFiles.name(pattern: pattern, date: Date(), app: "Safari", counter: 1))",
                bundle: .module
            )
            // Small and dim.
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Saves the pattern, or the default when it's blank.
    private func save() {
        // Blank goes back to the default.
        let value = pattern.trimmingCharacters(in: .whitespaces).isEmpty ? key.defaultValue : pattern
        // Save it.
        settings.set(value, for: key)
    }
}
