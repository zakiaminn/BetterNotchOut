// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Shortcuts page in Settings.
extension ShortcutsFeature {
    /// The page: the switch, then which folder the tab lists.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The list heading.
        let list = String(localized: "List", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "square.2.layers.3d",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The folder.
                SettingsRow(
                    id: "folder", title: String(localized: "Only this folder", bundle: .module), section: list,
                    keywords: ["folder", "filter", "shortcuts", "list"]
                ) {
                    // A text field with an explanation.
                    ShortcutsFolderRow(settings: settings)
                },
            ])
    }
}

/// The folder the Shortcuts tab lists, typed by name.
struct ShortcutsFolderRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Label, field and explanation.
    var body: some View {
        // Field beside the label.
        LabeledContent {
            // Bound straight to the setting; the tab lists again next time it shows.
            TextField(text: settings.binding(ShortcutsSettings.folder), prompt: Text("All shortcuts", bundle: .module))
            {
                // The label, for VoiceOver.
                Text("All shortcuts", bundle: .module)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // A fixed width keeps rows aligned.
            .frame(width: 200)
        } label: {
            // The label.
            Text("Only this folder", bundle: .module)
            // The explanation.
            Text(
                "Leave empty to list every shortcut. Shortcuts run in the background with macOS's shortcuts command and stop after 90 seconds.",
                bundle: .module)
        }
    }
}

/// The Home Controls page in Settings.
extension HomeControlsFeature {
    /// The page: the switch, then the buttons and how to add one.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The buttons heading.
        let buttons = String(localized: "Buttons", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "house",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The list of buttons.
                SettingsRow(
                    id: "controls", title: String(localized: "Buttons", bundle: .module), section: buttons,
                    keywords: ["homekit", "scene", "accessory", "lights", "shortcut", "button"]
                ) {
                    // The editor.
                    HomeControlsEditor(settings: settings)
                },
            ])
    }
}

/// Lists the Home controls with their symbol and label, lets the user reorder and remove them,
/// and adds one from the user's shortcuts.
struct HomeControlsEditor: View {
    /// The settings store.
    let settings: SettingsStore

    /// The user's shortcuts, listed when the editor first shows.
    @State private var library = ShortcutsLibrary(
        runner: SystemShortcutsRunner.shared,
        startTask: { operation in
            // Settings isn't a feature, so a plain task; listing ends by itself.
            Task { await operation() }
        })
    /// The shortcut picked for adding, by ID; empty for none.
    @State private var selection = ""

    /// The rows, then the add controls.
    var body: some View {
        // The saved controls.
        let controls = HomeControlsStore.decode(settings[HomeControlsSettings.controls])
        // Stacked.
        VStack(alignment: .leading, spacing: 8) {
            // Explain where the buttons come from.
            Text(
                "macOS doesn't let apps control HomeKit directly, so each button runs one of your shortcuts. Make a shortcut for each scene or accessory in the Shortcuts app, then add it here.",
                bundle: .module
            )
            // Small.
            .font(.callout)
            // Dimmed.
            .foregroundStyle(.secondary)
            // Wrap freely.
            .fixedSize(horizontal: false, vertical: true)
            // Nothing added yet.
            if controls.isEmpty {
                // Say so.
                Text("No buttons yet.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One row per control.
            ForEach(controls) { control in
                // Symbol, label, order and removal.
                HomeControlEditorRow(
                    control: control, isFirst: control.id == controls.first?.id,
                    isLast: control.id == controls.last?.id,
                    update: { changed in
                        // Save the list with this control replaced.
                        save(controls.map { $0.id == changed.id ? changed : $0 })
                    },
                    move: { offset in
                        // Save the list with this control moved.
                        save(controls.moving(control.id, by: offset))
                    },
                    remove: {
                        // Save the list without it.
                        save(controls.filter { $0.id != control.id })
                    })
            }
            // Pick a shortcut and add it.
            HStack {
                // The user's shortcuts.
                Picker(selection: $selection) {
                    // Nothing picked.
                    Text("Choose a shortcut", bundle: .module).tag("")
                    // One item per shortcut.
                    ForEach(library.shortcuts) { shortcut in
                        // Its name.
                        Text(shortcut.name).tag(shortcut.id)
                    }
                } label: {
                    // The label.
                    Text("Add a button", bundle: .module)
                }
                // Adds the picked shortcut.
                Button(String(localized: "Add", bundle: .module)) {
                    // The picked shortcut.
                    guard let shortcut = library.shortcuts.first(where: { $0.id == selection }) else { return }
                    // Append it with the default symbol.
                    save(controls + [HomeControl(shortcut: shortcut)])
                    // Ready for the next one.
                    selection = ""
                }
                // Only with a shortcut picked.
                .disabled(selection.isEmpty)
                // Lists the shortcuts again, after making a new one.
                Button {
                    // Ask the CLI again.
                    library.refresh(folder: "")
                } label: {
                    // The arrow.
                    Image(systemName: "arrow.clockwise")
                }
                // VoiceOver and hover name.
                .help(Text("Refresh the list of shortcuts", bundle: .module))
                // Not while a list runs.
                .disabled(library.isLoading)
            }
            // Loading or failure note.
            if library.isLoading {
                // Loading.
                Text("Loading your shortcuts…", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            } else if let error = library.errorMessage {
                // Why the list failed.
                Text(error)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
        }
        // List the shortcuts when the page shows.
        .onAppear { library.loadIfNeeded(folder: "") }
    }

    /// Saves the controls.
    /// - Parameter controls: The new list, in order.
    private func save(_ controls: [HomeControl]) {
        // As JSON.
        settings[HomeControlsSettings.controls] = HomeControlsStore.encode(controls)
    }
}

/// One Home control in Settings: its symbol (a menu), its label (a text field), the shortcut it
/// runs, and buttons to move or remove it.
struct HomeControlEditorRow: View {
    /// The control.
    let control: HomeControl
    /// Whether it's first, which disables "move up".
    let isFirst: Bool
    /// Whether it's last, which disables "move down".
    let isLast: Bool
    /// Saves a changed copy.
    let update: (HomeControl) -> Void
    /// Moves it up (-1) or down (+1).
    let move: (Int) -> Void
    /// Removes it.
    let remove: () -> Void

    /// Symbol, label, shortcut name and buttons in a row.
    var body: some View {
        // In a row.
        HStack(spacing: 8) {
            // The symbol picker.
            Menu {
                // One item per offered symbol.
                ForEach(HomeControl.symbolChoices, id: \.self) { symbol in
                    // Picks it.
                    Button {
                        // A copy with the new symbol.
                        var changed = control
                        // Set it.
                        changed.systemImage = symbol
                        // Save it.
                        update(changed)
                    } label: {
                        // The symbol itself.
                        Image(systemName: symbol)
                    }
                }
            } label: {
                // The current symbol.
                Image(systemName: control.systemImage)
            }
            // Just the symbol, no title.
            .menuStyle(.borderlessButton)
            // Compact.
            .frame(width: 44)
            // VoiceOver name.
            .accessibilityLabel(Text("Symbol", bundle: .module))
            // The label, edited in place.
            TextField(
                text: Binding(
                    get: { control.title },
                    set: { title in
                        // A copy with the new label.
                        var changed = control
                        // Set it.
                        changed.title = title
                        // Save it.
                        update(changed)
                    }), prompt: Text(control.shortcut.name)
            ) {
                // The label, for VoiceOver.
                Text(control.shortcut.name)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // A steady width.
            .frame(width: 160)
            // The shortcut it runs.
            Text(control.shortcut.name)
                // Dimmed.
                .foregroundStyle(.secondary)
                // One line.
                .lineLimit(1)
            // Push the buttons right.
            Spacer()
            // Up, down and remove.
            ListOrderButtons(isFirst: isFirst, isLast: isLast, move: move, remove: remove)
        }
    }
}

/// Up, down and remove buttons for one row of an ordered list in Settings.
struct ListOrderButtons: View {
    /// Whether the row is first.
    let isFirst: Bool
    /// Whether the row is last.
    let isLast: Bool
    /// Moves it up (-1) or down (+1).
    let move: (Int) -> Void
    /// Removes it.
    let remove: () -> Void

    /// Three borderless buttons.
    var body: some View {
        // In a row.
        HStack(spacing: 4) {
            // Up.
            Button {
                // One place earlier.
                move(-1)
            } label: {
                // An arrow.
                Image(systemName: "chevron.up")
            }
            // Not for the first row.
            .disabled(isFirst)
            // VoiceOver name.
            .accessibilityLabel(Text("Move Up", bundle: .module))
            // Down.
            Button {
                // One place later.
                move(1)
            } label: {
                // An arrow.
                Image(systemName: "chevron.down")
            }
            // Not for the last row.
            .disabled(isLast)
            // VoiceOver name.
            .accessibilityLabel(Text("Move Down", bundle: .module))
            // Remove.
            Button {
                // Take it out.
                remove()
            } label: {
                // A minus.
                Image(systemName: "minus.circle")
            }
            // VoiceOver name.
            .accessibilityLabel(Text("Remove", bundle: .module))
        }
        // No bezels.
        .buttonStyle(.borderless)
    }
}
