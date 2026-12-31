// AppKit provides NSOpenPanel.
import AppKit
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Shelf page in Settings.
extension ShelfFeature {
    /// The page: dragging, folders, tools and LocalSend.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // Headings.
        let shelf = String(localized: "Shelf", bundle: .texts)
        // Adding heading.
        let adding = String(localized: "Adding files", bundle: .texts)
        // Tools heading.
        let tools = String(localized: "Tools", bundle: .texts)
        // Nearby heading.
        let nearby = String(localized: "Nearby devices", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "tray.full",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Keep after drag-out.
                SettingsRow(
                    id: "keepAfterDragOut",
                    title: String(localized: "Keep files after dragging them out", bundle: .texts),
                    section: shelf, keywords: ["drag", "remove", "keep"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ShelfSettings.keepAfterDragOut,
                        title: String(localized: "Keep files after dragging them out", bundle: .texts),
                        detail: String(
                            localized: "Otherwise a file leaves the shelf once it's dropped somewhere.", bundle: .texts
                        ))
                },
                // Screenshots.
                SettingsRow(
                    id: "screenshots", title: String(localized: "Add new screenshots", bundle: .texts),
                    section: adding,
                    keywords: ["screenshot", "screen shot", "cleanshot", "shottr"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ShelfSettings.screenshots,
                        title: String(localized: "Add new screenshots", bundle: .texts),
                        detail: String(
                            localized:
                                "Screenshots from macOS and apps that save to the same folder land on the shelf.",
                            bundle: .texts))
                },
                // Auto-add folders.
                SettingsRow(
                    id: "autoAddFolders", title: String(localized: "Add new files from", bundle: .texts),
                    section: adding, keywords: ["folder", "watch", "automatic", "auto add"]
                ) {
                    // A list with Add and remove.
                    FolderListRow(
                        settings: settings, key: ShelfSettings.autoAddFolders,
                        title: String(localized: "Add new files from", bundle: .texts))
                },
                // Output folder.
                SettingsRow(
                    id: "outputFolder", title: String(localized: "Save results to", bundle: .texts), section: tools,
                    keywords: ["output", "convert", "compress", "zip", "merge", "gif", "folder"]
                ) {
                    // Choice plus the custom folder.
                    OutputFolderRow(settings: settings)
                },
                // Compress target.
                SettingsRow(
                    id: "compressTarget", title: String(localized: "Compress images to", bundle: .texts),
                    section: tools,
                    keywords: ["compress", "size", "smaller", "jpeg"], isMore: true
                ) {
                    // Sizes.
                    ChoicePickerRow(
                        settings: settings, key: ShelfSettings.compressTarget,
                        title: String(localized: "Compress images to", bundle: .texts),
                        choices: ShelfSettings.compressChoices.map {
                            // "1 MB".
                            SettingChoice($0, ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file))
                        })
                },
                // GIF width.
                SettingsRow(
                    id: "gifWidth", title: String(localized: "GIF width", bundle: .texts), section: tools,
                    keywords: ["gif", "video", "width"], isMore: true
                ) {
                    // Widths.
                    ChoicePickerRow(
                        settings: settings, key: ShelfSettings.gifWidth,
                        title: String(localized: "GIF width", bundle: .texts),
                        choices: ShelfSettings.gifWidthChoices.map {
                            // "480 pixels".
                            SettingChoice($0, String(localized: "\($0) pixels", bundle: .texts))
                        })
                },
                // LocalSend.
                SettingsRow(
                    id: "localSend", title: String(localized: "Receive with LocalSend", bundle: .texts),
                    section: nearby,
                    keywords: ["localsend", "android", "windows", "nearby", "share", "receive"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ShelfSettings.localSend,
                        title: String(localized: "Receive with LocalSend", bundle: .texts),
                        detail: String(
                            localized:
                                "Phones and computers running LocalSend on the same network can send files here. You accept each transfer first.",
                            bundle: .texts))
                },
                // LocalSend name.
                SettingsRow(
                    id: "localSendName", title: String(localized: "Name others see", bundle: .texts), section: nearby,
                    keywords: ["localsend", "name", "alias"], isMore: true
                ) {
                    // A text field.
                    LabeledContent(String(localized: "Name others see", bundle: .texts)) {
                        // Blank means this Mac's name.
                        TextField(
                            String(localized: "This Mac's name", bundle: .texts),
                            text: settings.binding(ShelfSettings.localSendName)
                        )
                        // Fixed width.
                        .frame(maxWidth: 200)
                    }
                },
            ])
    }
}

/// A list of folders with Add and remove buttons.
struct FolderListRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The path list it edits.
    let key: SettingKey<[String]>
    /// The label.
    let title: String

    /// Heading, folders and Add button.
    var body: some View {
        // The folders chosen so far.
        let paths = settings[key]
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // Label and Add button.
            LabeledContent(title) {
                // Choose folders.
                Button(String(localized: "Add Folder…", bundle: .texts)) { addFolders() }
            }
            // Nothing chosen.
            if paths.isEmpty {
                // Say so.
                Text("No folders yet.", bundle: .texts)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One line per folder.
            ForEach(paths, id: \.self) { path in
                // Icon, name, remove.
                HStack {
                    // The folder's icon.
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                        // Scaled down.
                        .resizable()
                        // Small.
                        .frame(width: 16, height: 16)
                    // Its path with ~ for home.
                    Text((path as NSString).abbreviatingWithTildeInPath)
                        // One line.
                        .lineLimit(1)
                        // Long paths shorten in the middle.
                        .truncationMode(.middle)
                    // Push the button right.
                    Spacer()
                    // Remove it.
                    Button {
                        // Save the list without it.
                        settings[key] = paths.filter { $0 != path }
                    } label: {
                        // A minus.
                        Image(systemName: "minus.circle")
                    }
                    // No border.
                    .buttonStyle(.borderless)
                    // Spoken.
                    .accessibilityLabel(Text("Remove", bundle: .texts))
                }
            }
        }
    }

    /// Shows a folder picker and adds the choices.
    private func addFolders() {
        // The panel.
        let panel = NSOpenPanel()
        // Folders only.
        panel.canChooseDirectories = true
        // No files.
        panel.canChooseFiles = false
        // Several.
        panel.allowsMultipleSelection = true
        // Chosen.
        guard panel.runModal() == .OK else { return }
        // New paths, without duplicates.
        let added = panel.urls.map(\.path).filter { !settings[key].contains($0) }
        // Save.
        settings[key] = settings[key] + added
    }
}

/// The output folder choice, with a folder picker for "Other".
struct OutputFolderRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// The picker and, for a custom folder, its path.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // The choice.
            ChoicePickerRow(
                settings: settings, key: ShelfSettings.outputFolder,
                title: String(localized: "Save results to", bundle: .texts),
                choices: [
                    // The shelf.
                    SettingChoice(.shelf, String(localized: "The shelf", bundle: .texts)),
                    // Downloads.
                    SettingChoice(.downloads, String(localized: "Downloads", bundle: .texts)),
                    // Desktop.
                    SettingChoice(.desktop, String(localized: "Desktop", bundle: .texts)),
                    // Other.
                    SettingChoice(.custom, String(localized: "Other folder", bundle: .texts)),
                ])
            // The custom folder.
            if settings[ShelfSettings.outputFolder] == .custom {
                // Path and Choose button.
                LabeledContent(String(localized: "Folder", bundle: .texts)) {
                    // Side by side.
                    HStack {
                        // The path, or a hint.
                        Text(
                            settings[ShelfSettings.customOutputPath].isEmpty
                                ? String(localized: "Not chosen (results go to the shelf)", bundle: .texts)
                                : (settings[ShelfSettings.customOutputPath] as NSString).abbreviatingWithTildeInPath
                        )
                        // One line.
                        .lineLimit(1)
                        // Shorten in the middle.
                        .truncationMode(.middle)
                        // Choose.
                        Button(String(localized: "Choose…", bundle: .texts)) { choose() }
                    }
                }
            }
        }
    }

    /// Picks the custom folder.
    private func choose() {
        // The panel.
        let panel = NSOpenPanel()
        // Folders only.
        panel.canChooseDirectories = true
        // No files.
        panel.canChooseFiles = false
        // Chosen.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Save.
        settings[ShelfSettings.customOutputPath] = url.path
    }
}
