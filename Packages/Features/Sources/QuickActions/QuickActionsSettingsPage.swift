// AppKit provides the app picker panel.
import AppKit
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI
// UniformTypeIdentifiers provides the application content type.
import UniformTypeIdentifiers

/// The Quick Actions page in Settings.
extension QuickActionsFeature {
    /// The page: the switch, then the buttons.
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
            systemImage: "bolt",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The list of buttons.
                SettingsRow(
                    id: "actions", title: String(localized: "Buttons", bundle: .module), section: buttons,
                    keywords: ["link", "app", "url", "shortcut", "launcher", "button"]
                ) {
                    // The editor.
                    QuickActionsEditor(settings: settings)
                },
            ])
    }
}

/// The Saved Links page in Settings.
extension SavedLinksFeature {
    /// The page: the switch, then the links.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The links heading.
        let links = String(localized: "Links", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "link",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The list of links.
                SettingsRow(
                    id: "links", title: String(localized: "Links", bundle: .module), section: links,
                    keywords: ["link", "bookmark", "url", "website", "favorite"]
                ) {
                    // The editor.
                    SavedLinksEditor(settings: settings)
                },
            ])
    }
}

/// Lists the quick actions for editing in place, reordering and removal, with a button that adds
/// a new one.
struct QuickActionsEditor: View {
    /// The settings store.
    let settings: SettingsStore

    /// The rows, then the Add button.
    var body: some View {
        // The saved actions.
        let actions = JSONList.decode(QuickAction.self, from: settings[QuickActionsSettings.actions])
        // Stacked.
        VStack(alignment: .leading, spacing: 10) {
            // Nothing added yet.
            if actions.isEmpty {
                // Say so.
                Text("No buttons yet.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One row per action.
            ForEach(actions) { action in
                // Its fields and buttons.
                QuickActionEditorRow(
                    action: action, isFirst: action.id == actions.first?.id, isLast: action.id == actions.last?.id,
                    update: { changed in
                        // Save the list with this action replaced.
                        save(actions.map { $0.id == changed.id ? changed : $0 })
                    },
                    move: { offset in
                        // Save the list with this action moved.
                        save(actions.shifting(action.id, by: offset))
                    },
                    remove: {
                        // Save the list without it.
                        save(actions.filter { $0.id != action.id })
                    })
            }
            // Adds an empty link to fill in.
            Button(String(localized: "Add Button", bundle: .module)) {
                // A blank link at the end.
                save(actions + [QuickAction(title: "", kind: .link, target: "")])
            }
        }
    }

    /// Saves the actions.
    /// - Parameter actions: The new list, in order.
    private func save(_ actions: [QuickAction]) {
        // As JSON.
        settings[QuickActionsSettings.actions] = JSONList.encode(actions)
    }
}

/// One quick action in Settings: symbol, label and kind on the first line; what it opens on the
/// second, with a warning when that can't be opened.
struct QuickActionEditorRow: View {
    /// The action.
    let action: QuickAction
    /// Whether it's first, which disables "move up".
    let isFirst: Bool
    /// Whether it's last, which disables "move down".
    let isLast: Bool
    /// Saves a changed copy.
    let update: (QuickAction) -> Void
    /// Moves it up (-1) or down (+1).
    let move: (Int) -> Void
    /// Removes it.
    let remove: () -> Void

    /// Two lines of controls.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 4) {
            // Symbol, label, kind and order.
            HStack(spacing: 8) {
                // The symbol picker.
                QuickSymbolMenu(symbol: action.systemImage, choices: QuickAction.symbolChoices) { symbol in
                    // A copy with the new symbol.
                    var changed = action
                    // Set it.
                    changed.systemImage = symbol
                    // Save it.
                    update(changed)
                }
                // The label.
                TextField(text: binding(\.title), prompt: Text("Label", bundle: .module)) {
                    // The label, for VoiceOver.
                    Text("Label", bundle: .module)
                }
                // Bordered, with the hint inside rather than as a form label.
                .textFieldStyle(.roundedBorder)
                // The hint says what the field is.
                .labelsHidden()
                // A steady width.
                .frame(width: 140)
                // What it opens.
                Picker(selection: kindBinding) {
                    // One item per kind.
                    ForEach(QuickActionKind.allCases, id: \.self) { kind in
                        // Its name.
                        Text(kind.label).tag(kind)
                    }
                } label: {
                    // Hidden label for VoiceOver.
                    Text("Opens", bundle: .module)
                }
                // Just the menu.
                .labelsHidden()
                // Compact.
                .fixedSize()
                // Push the buttons right.
                Spacer()
                // Up, down and remove.
                QuickListOrderButtons(isFirst: isFirst, isLast: isLast, move: move, remove: remove)
            }
            // The target and its check.
            HStack(spacing: 8) {
                // The address, app URL, bundle ID or shortcut name.
                TextField(text: binding(\.target), prompt: Text(action.kind.targetPlaceholder)) {
                    // The label, for VoiceOver.
                    Text(action.kind.targetPlaceholder)
                }
                // Bordered, with the hint inside rather than as a form label.
                .textFieldStyle(.roundedBorder)
                // The hint says what the field is.
                .labelsHidden()
                // Apps can be picked instead of typed.
                if action.kind == .app {
                    // Opens an app picker.
                    Button(String(localized: "Choose App…", bundle: .module)) { chooseApp() }
                }
                // A warning when it can't be opened.
                if !action.target.isEmpty && action.launch == nil {
                    // A small triangle.
                    Image(systemName: "exclamationmark.triangle.fill")
                        // Orange.
                        .foregroundStyle(.orange)
                        // Why, on hover.
                        .help(Text("This can't be opened. Check the address, bundle ID or name.", bundle: .module))
                }
            }
            // Indented under the symbol.
            .padding(.leading, 52)
        }
    }

    /// The kind, which also swaps the symbol when it was still the old kind's own.
    private var kindBinding: Binding<QuickActionKind> {
        // Read from the action, write a changed copy.
        Binding(
            get: { action.kind },
            set: { kind in
                // A copy to change.
                var changed = action
                // The untouched default symbol follows the kind.
                if changed.systemImage == changed.kind.defaultSymbol { changed.systemImage = kind.defaultSymbol }
                // The new kind.
                changed.kind = kind
                // Save it.
                update(changed)
            })
    }

    /// A binding to one field that saves the action whenever it changes.
    /// - Parameter keyPath: The field.
    private func binding<Value>(_ keyPath: WritableKeyPath<QuickAction, Value>) -> Binding<Value> {
        // Read from the action, write a changed copy.
        Binding(
            get: { action[keyPath: keyPath] },
            set: { value in
                // A copy with the field changed.
                var changed = action
                // Set it.
                changed[keyPath: keyPath] = value
                // Save it.
                update(changed)
            })
    }

    /// Asks for an app and fills in its bundle ID, and its name when the label is empty.
    private func chooseApp() {
        // A standard open panel.
        let panel = NSOpenPanel()
        // Apps only.
        panel.allowedContentTypes = [.application]
        // One app.
        panel.allowsMultipleSelection = false
        // Start in /Applications.
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        // The button text.
        panel.prompt = String(localized: "Choose", bundle: .module)
        // Cancelled, or not an app with a bundle ID.
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else {
            // Nothing to fill in.
            return
        }
        // A copy to change.
        var changed = action
        // The app's bundle ID.
        changed.target = bundleID
        // Its name, when there's no label yet.
        if changed.title.isEmpty {
            // Finder's name for it, without ".app".
            changed.title = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        // Save it.
        update(changed)
    }
}

/// Lists the saved links for editing in place, reordering and removal, with a button that adds
/// a new one.
struct SavedLinksEditor: View {
    /// The settings store.
    let settings: SettingsStore

    /// The rows, then the Add button.
    var body: some View {
        // The saved links.
        let links = JSONList.decode(SavedLink.self, from: settings[SavedLinksSettings.links])
        // Stacked.
        VStack(alignment: .leading, spacing: 8) {
            // Nothing saved yet.
            if links.isEmpty {
                // Say so.
                Text("No links yet.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One row per link.
            ForEach(links) { link in
                // Its fields and buttons.
                SavedLinkEditorRow(
                    link: link, isFirst: link.id == links.first?.id, isLast: link.id == links.last?.id,
                    update: { changed in
                        // Save the list with this link replaced.
                        save(links.map { $0.id == changed.id ? changed : $0 })
                    },
                    move: { offset in
                        // Save the list with this link moved.
                        save(links.shifting(link.id, by: offset))
                    },
                    remove: {
                        // Save the list without it.
                        save(links.filter { $0.id != link.id })
                    })
            }
            // Adds an empty link to fill in.
            Button(String(localized: "Add Link", bundle: .module)) {
                // A blank link at the end.
                save(links + [SavedLink(title: "", address: "")])
            }
            // What the card does and doesn't do.
            Text("Links open in your browser. Nothing is downloaded for them, not even icons.", bundle: .module)
                // Small.
                .font(.callout)
                // Dimmed.
                .foregroundStyle(.secondary)
        }
    }

    /// Saves the links.
    /// - Parameter links: The new list, in order.
    private func save(_ links: [SavedLink]) {
        // As JSON.
        settings[SavedLinksSettings.links] = JSONList.encode(links)
    }
}

/// One saved link in Settings: its title, its address, a warning when the address isn't a web
/// address, and buttons to move or remove it.
struct SavedLinkEditorRow: View {
    /// The link.
    let link: SavedLink
    /// Whether it's first, which disables "move up".
    let isFirst: Bool
    /// Whether it's last, which disables "move down".
    let isLast: Bool
    /// Saves a changed copy.
    let update: (SavedLink) -> Void
    /// Moves it up (-1) or down (+1).
    let move: (Int) -> Void
    /// Removes it.
    let remove: () -> Void

    /// Title, address, check and buttons in a row.
    var body: some View {
        // In a row.
        HStack(spacing: 8) {
            // The title.
            TextField(text: binding(\.title), prompt: Text("Title", bundle: .module)) {
                // The label, for VoiceOver.
                Text("Title", bundle: .module)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // A steady width.
            .frame(width: 140)
            // The address.
            TextField(text: binding(\.address), prompt: Text("example.com", bundle: .module)) {
                // The label, for VoiceOver.
                Text("example.com", bundle: .module)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // A warning when it isn't a web address.
            if !link.address.isEmpty && link.url == nil {
                // A small triangle.
                Image(systemName: "exclamationmark.triangle.fill")
                    // Orange.
                    .foregroundStyle(.orange)
                    // Why, on hover.
                    .help(Text("Saved links must be web addresses (http or https).", bundle: .module))
            }
            // Up, down and remove.
            QuickListOrderButtons(isFirst: isFirst, isLast: isLast, move: move, remove: remove)
        }
    }

    /// A binding to one field that saves the link whenever it changes.
    /// - Parameter keyPath: The field.
    private func binding(_ keyPath: WritableKeyPath<SavedLink, String>) -> Binding<String> {
        // Read from the link, write a changed copy.
        Binding(
            get: { link[keyPath: keyPath] },
            set: { value in
                // A copy with the field changed.
                var changed = link
                // Set it.
                changed[keyPath: keyPath] = value
                // Save it.
                update(changed)
            })
    }
}

/// A borderless menu that shows the current symbol and offers others.
struct QuickSymbolMenu: View {
    /// The current symbol.
    let symbol: String
    /// The symbols offered.
    let choices: [String]
    /// Saves the picked symbol.
    let pick: (String) -> Void

    /// The menu.
    var body: some View {
        // The menu.
        Menu {
            // One item per symbol.
            ForEach(choices, id: \.self) { choice in
                // Picks it.
                Button {
                    // Save it.
                    pick(choice)
                } label: {
                    // The symbol itself.
                    Image(systemName: choice)
                }
            }
        } label: {
            // The current symbol.
            Image(systemName: symbol)
        }
        // Just the symbol, no title.
        .menuStyle(.borderlessButton)
        // Compact.
        .frame(width: 44)
        // VoiceOver name.
        .accessibilityLabel(Text("Symbol", bundle: .module))
    }
}

/// Up, down and remove buttons for one row of an ordered list in Settings.
struct QuickListOrderButtons: View {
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
