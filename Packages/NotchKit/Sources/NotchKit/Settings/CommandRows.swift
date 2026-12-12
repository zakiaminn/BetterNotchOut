// AppKit provides app icons.
import AppKit
// SwiftUI provides the rows.
import SwiftUI

/// A command the user picked for something (the launcher, a knock), with enough kept to show it
/// without asking every feature for its commands again.
public struct SavedCommand: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The command's ID in the registry.
    public var id: String
    /// What it was called when it was picked.
    public var title: String
    /// Its SF Symbol.
    public var systemImage: String
    /// A file whose icon is shown instead (an app), or nil.
    public var iconPath: String?

    /// Keeps a command's name and picture.
    /// - Parameter command: The command.
    @MainActor public init(_ command: IslandCommand) {
        // Its key.
        id = command.id
        // Its name.
        title = command.title
        // Its symbol.
        systemImage = command.systemImage
        // Its icon.
        iconPath = command.iconPath
    }

    /// Describes an app, which needs no registry.
    /// - Parameter app: The app.
    public init(app: InstalledApp) {
        // The same ID the registry gives it.
        id = CoreCommands.appPrefix + app.path
        // Its name.
        title = app.name
        // Until the icon is there.
        systemImage = "app"
        // Its own icon.
        iconPath = app.path
    }
}

/// A command's picture: its file's icon, or its symbol.
public struct CommandIcon: View {
    /// The symbol.
    let systemImage: String
    /// The file, or nil.
    let path: String?
    /// How big.
    let size: CGFloat
    /// The file's icon once loaded.
    @State private var icon: NSImage?

    /// Shows a command's picture.
    /// - Parameters:
    ///   - systemImage: The symbol.
    ///   - path: A file whose icon to show instead, or nil.
    ///   - size: How big.
    public init(systemImage: String, path: String?, size: CGFloat) {
        // Kept.
        self.systemImage = systemImage
        // Kept.
        self.path = path
        // Kept.
        self.size = size
    }

    /// The icon, or the symbol until it's there.
    public var body: some View {
        // In one place.
        Group {
            // The file's.
            if let icon {
                // As it is.
                Image(nsImage: icon).resizable()
            } else {
                // The symbol, a little smaller than an icon.
                Image(systemName: systemImage).font(.system(size: size * 0.62))
            }
        }
        // Every one the same size.
        .frame(width: size, height: size)
        // The title says it.
        .accessibilityHidden(true)
        // Again for another file.
        .task(id: path) {
            // Nothing to load.
            guard let path else {
                icon = nil
                return
            }
            // From disk, off the main thread.
            icon = await Self.load(path, size: size)
        }
    }

    /// Loads a file's icon.
    /// - Parameters:
    ///   - path: The file.
    ///   - size: How big it's shown.
    private nonisolated static func load(_ path: String, size: CGFloat) async -> NSImage? {
        // A copy of its own, so its size can be set.
        let image = NSWorkspace.shared.icon(forFile: path)
        // For this size.
        image.size = NSSize(width: size, height: size)
        // Loaded.
        return image
    }
}

/// A button that opens a searchable list of every command.
public struct CommandChooser: View {
    /// The button's label.
    let label: String
    /// Every command.
    let registry: CommandRegistry
    /// Gets the picked one.
    let choose: @MainActor (SavedCommand) -> Void
    /// Whether the list is open.
    @State private var isOpen = false
    /// What's typed.
    @State private var query = ""
    /// Every command, loaded when the list opens.
    @State private var commands: [SavedCommand] = []

    /// Creates the button.
    /// - Parameters:
    ///   - label: Its label.
    ///   - registry: Every command.
    ///   - choose: Gets the picked one.
    public init(_ label: String, registry: CommandRegistry, choose: @escaping @MainActor (SavedCommand) -> Void) {
        // Kept.
        self.label = label
        // Kept.
        self.registry = registry
        // Kept.
        self.choose = choose
    }

    /// The commands that match.
    private var matches: [SavedCommand] {
        // Everything when nothing is typed.
        query.isEmpty ? commands : commands.filter { $0.title.localizedStandardContains(query) }
    }

    /// The button and its list.
    public var body: some View {
        // Opens the list.
        Button(label) { isOpen = true }
            // Beside the button.
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                // A field over the list.
                VStack(spacing: 8) {
                    // What to find.
                    TextField(String(localized: "Search actions and apps", bundle: .module), text: $query)
                        // A box.
                        .textFieldStyle(.roundedBorder)
                    // The commands.
                    List(matches) { command in
                        // Picks it.
                        Button {
                            // Handed over.
                            choose(command)
                            // Done.
                            isOpen = false
                        } label: {
                            // Its picture and name.
                            Label {
                                // Its name.
                                Text(verbatim: command.title)
                            } icon: {
                                // Its picture.
                                CommandIcon(systemImage: command.systemImage, path: command.iconPath, size: 18)
                            }
                            // The whole line is clickable.
                            .frame(maxWidth: .infinity, alignment: .leading)
                            // Between the words too.
                            .contentShape(Rectangle())
                        }
                        // No button chrome.
                        .buttonStyle(.plain)
                    }
                    // Plain lines.
                    .listStyle(.plain)
                }
                // Away from the edges.
                .padding(10)
                // Room for about ten.
                .frame(width: 300, height: 340)
                // As they are now.
                .task {
                    // Settings pages aren't something to pin or knock for.
                    commands = await registry.commands().filter { $0.section != .settings }.map(SavedCommand.init)
                }
            }
    }
}

/// One command the user picks (what a knock does).
public struct CommandRow: View {
    /// The store.
    let settings: SettingsStore
    /// Where it's kept, as JSON (`[SavedCommand]` with one or none).
    let key: SettingKey<String>
    /// The label.
    let title: String
    /// Every command.
    let registry: CommandRegistry

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The store.
    ///   - key: Where the command is kept.
    ///   - title: The label.
    ///   - registry: Every command.
    public init(settings: SettingsStore, key: SettingKey<String>, title: String, registry: CommandRegistry) {
        // Kept.
        self.settings = settings
        // Kept.
        self.key = key
        // Kept.
        self.title = title
        // Kept.
        self.registry = registry
    }

    /// The label, what's picked, and the buttons.
    public var body: some View {
        // What's picked.
        let command = StoredList.decode(SavedCommand.self, from: settings[key])?.first
        // Label and value.
        LabeledContent(title) {
            // Side by side.
            HStack(spacing: 8) {
                // Something is.
                if let command {
                    // Its picture.
                    CommandIcon(systemImage: command.systemImage, path: command.iconPath, size: 16)
                    // Its name.
                    Text(verbatim: command.title).lineLimit(1)
                    // Takes it away.
                    Button {
                        // Nothing again.
                        settings[key] = ""
                    } label: {
                        // A cross.
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    // No button chrome.
                    .buttonStyle(.plain)
                    // What it does.
                    .accessibilityLabel(Text("Remove \(command.title)", bundle: .module))
                } else {
                    // Nothing is.
                    Text("Nothing", bundle: .module).foregroundStyle(.secondary)
                }
                // Picks one.
                CommandChooser(String(localized: "Choose…", bundle: .module), registry: registry) { command in
                    // Kept.
                    settings[key] = StoredList.encode([command])
                }
            }
        }
    }
}

/// A list of commands the user picks and puts in order (the launcher).
public struct CommandListRow: View {
    /// The store.
    let settings: SettingsStore
    /// Where it's kept, as JSON (`[SavedCommand]`).
    let key: SettingKey<String>
    /// The label.
    let title: String
    /// What's in it until the user changes something.
    let initial: [SavedCommand]
    /// Every command.
    let registry: CommandRegistry

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The store.
    ///   - key: Where the list is kept.
    ///   - title: The label.
    ///   - initial: What's in it until the user changes something.
    ///   - registry: Every command.
    public init(
        settings: SettingsStore, key: SettingKey<String>, title: String, initial: [SavedCommand],
        registry: CommandRegistry
    ) {
        // Kept.
        self.settings = settings
        // Kept.
        self.key = key
        // Kept.
        self.title = title
        // Kept.
        self.initial = initial
        // Kept.
        self.registry = registry
    }

    /// The label and button over the list.
    public var body: some View {
        // As it is now.
        let commands = StoredList.decode(SavedCommand.self, from: settings[key]) ?? initial
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // The label and the button.
            LabeledContent(title) {
                // Adds one.
                CommandChooser(String(localized: "Add…", bundle: .module), registry: registry) { command in
                    // Once each, at the end.
                    settings[key] = StoredList.encode(commands.filter { $0.id != command.id } + [command])
                }
            }
            // Each one.
            ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                // Side by side.
                HStack(spacing: 8) {
                    // Its picture.
                    CommandIcon(systemImage: command.systemImage, path: command.iconPath, size: 16)
                    // Its name.
                    Text(verbatim: command.title).lineLimit(1)
                    // Pushed apart.
                    Spacer()
                    // Earlier.
                    moveButton("chevron.up", String(localized: "Move up", bundle: .module), index, -1, in: commands)
                    // Later.
                    moveButton("chevron.down", String(localized: "Move down", bundle: .module), index, 1, in: commands)
                    // Takes it away; an empty list is what the user chose, so it's kept as one.
                    Button {
                        // The others.
                        settings[key] = StoredList.encode(commands.filter { $0.id != command.id })
                    } label: {
                        // A minus.
                        Image(systemName: "minus.circle")
                    }
                    // No frame around it.
                    .buttonStyle(.borderless)
                    // What it does.
                    .accessibilityLabel(Text("Remove \(command.title)", bundle: .module))
                    // The last one stays, so the launcher is never empty.
                    .disabled(commands.count == 1)
                }
            }
        }
    }

    /// A button that moves a command.
    /// - Parameters:
    ///   - symbol: Its symbol.
    ///   - label: What it does.
    ///   - index: The command's place.
    ///   - offset: Up (-1) or down (1).
    ///   - commands: The list.
    private func moveButton(
        _ symbol: String, _ label: String, _ index: Int, _ offset: Int, in commands: [SavedCommand]
    ) -> some View {
        // Moves it.
        Button {
            // Kept.
            settings[key] = StoredList.encode(StoredList.moving(commands, from: index, by: offset))
        } label: {
            // An arrow.
            Image(systemName: symbol)
        }
        // No frame around it.
        .buttonStyle(.borderless)
        // What it does.
        .accessibilityLabel(Text(verbatim: label))
        // Not past the ends.
        .disabled(!commands.indices.contains(index + offset))
    }
}
