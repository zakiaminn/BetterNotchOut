// AppKit provides the app picker panel and app icons.
import AppKit
// KeyboardShortcuts provides the shortcut recorder.
import KeyboardShortcuts
// NotchUI provides RGBAColor.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI
// UniformTypeIdentifiers provides the application content type.
import UniformTypeIdentifiers

/// One choice in a picker row: a stored value and its label.
public struct SettingChoice<Value: Hashable>: Identifiable {
    /// The stored value.
    public let value: Value
    /// What the user sees.
    public let label: String

    /// Creates a choice.
    /// - Parameters:
    ///   - value: The stored value.
    ///   - label: What the user sees.
    public init(_ value: Value, _ label: String) {
        // Store the value.
        self.value = value
        // Store the label.
        self.label = label
    }

    /// The value identifies the choice.
    public var id: Value {
        // The stored value.
        value
    }
}

/// A picker over a fixed set of choices, as a menu or segmented control.
public struct ChoicePickerRow<Value: SettingValue & Hashable>: View {
    /// The settings store.
    let settings: SettingsStore
    /// The setting it edits.
    let key: SettingKey<Value>
    /// The label.
    let title: String
    /// An explanation under the label, or nil.
    let detail: String?
    /// The choices, in order.
    let choices: [SettingChoice<Value>]
    /// Segmented instead of a menu.
    let segmented: Bool

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The setting.
    ///   - title: The label.
    ///   - detail: An optional explanation.
    ///   - choices: The choices.
    ///   - segmented: Segmented instead of a menu.
    public init(
        settings: SettingsStore, key: SettingKey<Value>, title: String, detail: String? = nil,
        choices: [SettingChoice<Value>], segmented: Bool = false
    ) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
        // Store the explanation.
        self.detail = detail
        // Store the choices.
        self.choices = choices
        // Store the style.
        self.segmented = segmented
    }

    /// The picker.
    public var body: some View {
        // The picker itself.
        let picker = Picker(selection: settings.binding(key)) {
            // One item per choice.
            ForEach(choices) { choice in
                // Tagged with its value.
                Text(choice.label).tag(choice.value)
            }
        } label: {
            // The label.
            Text(title)
            // The explanation, shown smaller by the form.
            if let detail { Text(detail) }
        }
        // Pick the style.
        if segmented {
            // Side-by-side segments.
            picker.pickerStyle(.segmented)
        } else {
            // A pop-up menu.
            picker.pickerStyle(.menu)
        }
    }
}

/// A slider for any number, with a formatted readout beside it.
public struct NumberSliderRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The setting it edits.
    let key: SettingKey<Double>
    /// The label.
    let title: String
    /// The allowed range.
    let range: ClosedRange<Double>
    /// The step between values.
    let step: Double
    /// Turns a value into its readout.
    let format: (Double) -> String

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The setting.
    ///   - title: The label.
    ///   - range: The allowed range.
    ///   - step: The step between values.
    ///   - format: Turns a value into its readout.
    public init(
        settings: SettingsStore, key: SettingKey<Double>, title: String, range: ClosedRange<Double>, step: Double,
        format: @escaping (Double) -> String
    ) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
        // Store the range.
        self.range = range
        // Store the step.
        self.step = step
        // Store the formatter.
        self.format = format
    }

    /// Label, slider and readout.
    public var body: some View {
        // Label on the left, control on the right.
        LabeledContent {
            // Slider plus readout.
            HStack {
                // The slider.
                Slider(value: settings.binding(key), in: range, step: step)
                    // A fixed width keeps rows aligned.
                    .frame(width: 180)
                // The readout.
                Text(format(settings[key]))
                    // Digits don't jiggle while dragging.
                    .monospacedDigit()
                    // Dimmed.
                    .foregroundStyle(.secondary)
                    // Room for the longest readout.
                    .frame(width: 58, alignment: .trailing)
            }
        } label: {
            // The label.
            Text(title)
        }
    }

    /// Formats a fraction as a percentage ("85 %").
    /// - Parameter value: The fraction.
    public static func percent(_ value: Double) -> String {
        // The locale's percent style, whole numbers.
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    /// Formats points ("580 pt").
    /// - Parameter value: The points.
    public static func points(_ value: Double) -> String {
        // Whole points.
        String(localized: "\(Int(value.rounded())) pt", bundle: .module)
    }

    /// Formats a multiplier ("1.5×").
    /// - Parameter value: The multiplier.
    public static func multiplier(_ value: Double) -> String {
        // One decimal.
        String(localized: "\(value.formatted(.number.precision(.fractionLength(1))))×", bundle: .module)
    }

    /// Formats an angle ("90°").
    /// - Parameter value: The angle in degrees.
    public static func degrees(_ value: Double) -> String {
        // Whole degrees.
        String(localized: "\(Int(value.rounded()))°", bundle: .module)
    }
}

/// A color well bound to a hex color setting.
public struct ColorSettingRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The hex setting it edits.
    let key: SettingKey<String>
    /// The label.
    let title: String

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The hex setting.
    ///   - title: The label.
    public init(settings: SettingsStore, key: SettingKey<String>, title: String) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
    }

    /// A system color well.
    public var body: some View {
        // Hex in storage, Color in the well.
        let binding = Binding<Color>(
            get: {
                // Parse, falling back to black.
                (RGBAColor(hex: settings[key]) ?? .black).color
            },
            set: { color in
                // Store colors that convert; ignore the rest.
                if let rgba = RGBAColor(color) { settings[key] = rgba.hex }
            })
        // Opacity has its own slider.
        ColorPicker(selection: binding, supportsOpacity: false) {
            // The label.
            Text(title)
        }
    }
}

/// The apps the island hides for (BEH-04), with an Add button.
public struct AppListRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The bundle-ID list it edits.
    let key: SettingKey<[String]>
    /// The label.
    let title: String

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The bundle-ID list.
    ///   - title: The label.
    public init(settings: SettingsStore, key: SettingKey<[String]>, title: String) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
    }

    /// Heading, apps and Add button.
    public var body: some View {
        // The apps chosen so far.
        let ids = settings[key]
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // Label and Add button.
            LabeledContent(title) {
                // Choose apps from /Applications.
                Button(String(localized: "Add App…", bundle: .module)) { addApps() }
            }
            // Nothing chosen.
            if ids.isEmpty {
                // Say so.
                Text("No apps yet.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One line per app.
            ForEach(ids, id: \.self) { id in
                // Icon, name, remove.
                HStack {
                    // The app's icon.
                    Image(nsImage: Self.icon(for: id))
                        // Scaled down.
                        .resizable()
                        // Small.
                        .frame(width: 16, height: 16)
                    // Its name, or the bundle ID if it's gone.
                    Text(Self.name(for: id))
                    // Push the button right.
                    Spacer()
                    // Remove it.
                    Button {
                        // Save the list without it.
                        settings[key] = ids.filter { $0 != id }
                    } label: {
                        // A minus symbol.
                        Image(systemName: "minus.circle")
                    }
                    // No bezel.
                    .buttonStyle(.borderless)
                    // VoiceOver label.
                    .accessibilityLabel(Text("Remove \(Self.name(for: id))", bundle: .module))
                }
            }
        }
    }

    /// Asks for apps and adds their bundle IDs.
    private func addApps() {
        // A standard open panel.
        let panel = NSOpenPanel()
        // Apps only.
        panel.allowedContentTypes = [.application]
        // Several at once.
        panel.allowsMultipleSelection = true
        // Start in /Applications.
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        // The button text.
        panel.prompt = String(localized: "Add", bundle: .module)
        // Cancelled: nothing to add.
        guard panel.runModal() == .OK else { return }
        // Their bundle IDs.
        let added = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        // Keep the order, without duplicates.
        var list = settings[key]
        // Append the new ones.
        for id in added where !list.contains(id) {
            // Add it.
            list.append(id)
        }
        // Save.
        settings[key] = list
    }

    /// An app's name from its bundle ID.
    /// - Parameter bundleID: The bundle ID.
    static func name(for bundleID: String) -> String {
        // Where the app is installed.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            // Not here: a name we know, or the bundle ID.
            return CallApps.names[bundleID] ?? bundleID
        }
        // Finder's name for it, without ".app".
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// An app's icon from its bundle ID.
    /// - Parameter bundleID: The bundle ID.
    static func icon(for bundleID: String) -> NSImage {
        // Where the app is installed.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            // A generic app icon.
            return NSWorkspace.shared.icon(for: .application)
        }
        // Its own icon.
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// One line per connected display: show the island there, and its shape (CORE-03, LOOK-01).
public struct DisplayListRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The connected displays.
    let directory: DisplayDirectory

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - directory: The connected displays.
    public init(settings: SettingsStore, directory: DisplayDirectory) {
        // Store the store.
        self.settings = settings
        // Store the directory.
        self.directory = directory
    }

    /// A switch and a shape picker per display.
    public var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 10) {
            // One group per display.
            ForEach(directory.displays) { display in
                // Switch over picker.
                VStack(alignment: .leading, spacing: 4) {
                    // Show the island there.
                    Toggle(isOn: settings.binding(DisplaySettings.enabled(forDisplay: display.id))) {
                        // The display's name.
                        Text(display.name)
                        // Whether it has a notch.
                        Text(display.hasNotch ? "Has a notch" : "No notch", bundle: .module)
                    }
                    // Its shape.
                    Picker(
                        String(localized: "Shape", bundle: .module),
                        selection: settings.binding(AppearanceSettings.shape(forDisplay: display.id))
                    ) {
                        // Follow the hardware.
                        Text("Automatic", bundle: .module).tag(IslandShapeChoice.automatic)
                        // Always hug the top edge.
                        Text("Hug the notch", bundle: .module).tag(IslandShapeChoice.notch)
                        // Always float.
                        Text("Floating pill", bundle: .module).tag(IslandShapeChoice.pill)
                    }
                    // A menu.
                    .pickerStyle(.menu)
                    // Indented under its display.
                    .padding(.leading, 20)
                }
            }
        }
    }
}

/// Every tab in order, with favorite, menu bar, order, size and shortcut controls (CORE-07).
public struct TabArrangementRow: View {
    /// The shared island services.
    let services: IslandServices

    /// Creates the row.
    /// - Parameter services: The shared island services.
    public init(services: IslandServices) {
        // Store the services.
        self.services = services
    }

    /// One block per tab.
    public var body: some View {
        // Shorthand.
        let settings = services.settings
        // Every tab in the user's order (nothing filtered out).
        let ordered =
            TabArrangement(tabs: services.tabs.tabs, order: settings[TabSettings.order], unfavorited: [], menuBar: [])
            .ordered
        // Stacked.
        VStack(alignment: .leading, spacing: 12) {
            // No features on.
            if ordered.isEmpty {
                // Say how to get tabs.
                Text("Turn on features to add their tabs.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One block per tab.
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, tab in
                // Controls for one tab.
                TabSettingsBlock(
                    tab: tab, services: services, canMoveUp: index > 0, canMoveDown: index < ordered.count - 1
                ) { offset in
                    // Swap with its neighbor and save the whole order.
                    var ids = ordered.map(\.id)
                    // Swap.
                    ids.swapAt(index, index + offset)
                    // Save.
                    settings[TabSettings.order] = ids
                }
            }
        }
    }
}

/// The controls for one tab.
struct TabSettingsBlock: View {
    /// The tab.
    let tab: IslandTab
    /// The shared island services.
    let services: IslandServices
    /// Whether it can move up.
    let canMoveUp: Bool
    /// Whether it can move down.
    let canMoveDown: Bool
    /// Moves it by -1 or +1.
    let move: (Int) -> Void

    /// Name and buttons, then switches, size and shortcut.
    var body: some View {
        // Shorthand.
        let settings = services.settings
        // Whether a size was dragged out for it.
        let hasCustomSize =
            settings[TabSettings.width(forTab: tab.id)] > 0 || settings[TabSettings.height(forTab: tab.id)] > 0
        // Stacked.
        VStack(alignment: .leading, spacing: 4) {
            // Name and order buttons.
            HStack {
                // Icon and name.
                Label(tab.title, systemImage: tab.systemImage)
                    // Names line up whatever the symbol's width.
                    .labelStyle(FixedIconLabelStyle())
                    // A little bolder.
                    .fontWeight(.medium)
                // Push the buttons right.
                Spacer()
                // Up.
                Button {
                    // Move up.
                    move(-1)
                } label: {
                    // An arrow.
                    Image(systemName: "chevron.up")
                }
                // Only when possible.
                .disabled(!canMoveUp)
                // VoiceOver label.
                .accessibilityLabel(Text("Move up", bundle: .module))
                // Down.
                Button {
                    // Move down.
                    move(1)
                } label: {
                    // An arrow.
                    Image(systemName: "chevron.down")
                }
                // Only when possible.
                .disabled(!canMoveDown)
                // VoiceOver label.
                .accessibilityLabel(Text("Move down", bundle: .module))
            }
            // No bezels.
            .buttonStyle(.borderless)
            // In the bar or in All Tools.
            Toggle(
                String(localized: "Favorite (in the tab bar)", bundle: .module),
                isOn: Binding(get: { services.isFavorite(tab.id) }, set: { services.setFavorite(tab.id, $0) }))
            // In the menu bar instead of the island.
            Toggle(
                String(localized: "In the menu bar", bundle: .module),
                isOn: Binding(
                    get: { settings[TabSettings.menuBar].contains(tab.id) },
                    set: { services.setInMenuBar(tab.id, $0) }))
            // Its own shortcut.
            LabeledContent(String(localized: "Shortcut", bundle: .module)) {
                // KeyboardShortcuts stores the choice itself.
                KeyboardShortcuts.Recorder(for: .tab(tab.id))
            }
            // Its own size, when one was dragged out.
            if hasCustomSize {
                // Size and reset.
                LabeledContent(String(localized: "Size", bundle: .module)) {
                    // Reset to the panel size.
                    Button(String(localized: "Use Panel Size", bundle: .module)) {
                        // Clear the width.
                        settings[TabSettings.width(forTab: tab.id)] = 0
                        // Clear the height.
                        settings[TabSettings.height(forTab: tab.id)] = 0
                    }
                }
            }
        }
        // Indent the switches under the name.
        .padding(.vertical, 2)
    }
}

/// The header buttons: which show and in what order (CORE-08, LOOK-10).
public struct HeaderButtonListRow: View {
    /// The shared island services.
    let services: IslandServices
    /// The list it edits (the normal or the minimal layout's).
    let key: SettingKey<[String]>

    /// Creates the row.
    /// - Parameters:
    ///   - services: The shared island services.
    ///   - key: The list of chosen button IDs.
    public init(services: IslandServices, key: SettingKey<[String]>) {
        // Store the services.
        self.services = services
        // Store the key.
        self.key = key
    }

    /// One line per button: shown switch and order buttons.
    public var body: some View {
        // Shorthand.
        let settings = services.settings
        // The chosen ones, in order.
        let chosen = settings[key]
        // Every button: chosen first in their order, then the rest.
        let all =
            chosen.compactMap { id in services.buttons.buttons.first { $0.id == id } }
            + services.buttons.buttons.filter { !chosen.contains($0.id) }
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // One line per button.
            ForEach(all) { button in
                // Where it sits in the chosen list.
                let index = chosen.firstIndex(of: button.id)
                // Switch and order buttons.
                HStack {
                    // Shown or not.
                    Toggle(
                        isOn: Binding(
                            get: { index != nil },
                            set: { on in
                                // Add at the end or remove.
                                settings[key] = on ? chosen + [button.id] : chosen.filter { $0 != button.id }
                            })
                    ) {
                        // Icon and name.
                        Label(button.title, systemImage: button.systemImage)
                            // Names line up whatever the symbol's width.
                            .labelStyle(FixedIconLabelStyle())
                    }
                    // Push the buttons right.
                    Spacer()
                    // Order buttons only for shown ones, in a fixed slot so every switch lines up.
                    HStack(spacing: 8) {
                        // Shown ones only.
                        if let index {
                            // Up.
                            Button {
                                // Swap with the one before.
                                var list = chosen
                                // Swap.
                                list.swapAt(index, index - 1)
                                // Save.
                                settings[key] = list
                            } label: {
                                // An arrow.
                                Image(systemName: "chevron.up")
                            }
                            // Not for the first.
                            .disabled(index == 0)
                            // VoiceOver label.
                            .accessibilityLabel(Text("Move up", bundle: .module))
                            // Down.
                            Button {
                                // Swap with the one after.
                                var list = chosen
                                // Swap.
                                list.swapAt(index, index + 1)
                                // Save.
                                settings[key] = list
                            } label: {
                                // An arrow.
                                Image(systemName: "chevron.down")
                            }
                            // Not for the last.
                            .disabled(index == chosen.count - 1)
                            // VoiceOver label.
                            .accessibilityLabel(Text("Move down", bundle: .module))
                        }
                    }
                    // Room for both arrows, empty or not.
                    .frame(width: 52, alignment: .trailing)
                }
                // No bezels.
                .buttonStyle(.borderless)
            }
        }
    }
}

/// Switches for which tabs the minimal layout keeps (LOOK-10).
public struct MinimalTabsRow: View {
    /// The shared island services.
    let services: IslandServices

    /// Creates the row.
    /// - Parameter services: The shared island services.
    public init(services: IslandServices) {
        // Store the services.
        self.services = services
    }

    /// One switch per tab.
    public var body: some View {
        // Shorthand.
        let settings = services.settings
        // The chosen tabs; empty means all favorites.
        let chosen = settings[AppearanceSettings.minimalTabs]
        // Stacked.
        VStack(alignment: .leading, spacing: 4) {
            // The heading.
            Text("Tabs in the minimal layout", bundle: .module)
            // What empty means.
            Text("With none chosen, every favorite shows.", bundle: .module)
                // Small.
                .font(.caption)
                // Dimmed.
                .foregroundStyle(.secondary)
            // One switch per tab.
            ForEach(services.tabs.tabs) { tab in
                // Chosen or not.
                Toggle(
                    isOn: Binding(
                        get: { chosen.contains(tab.id) },
                        set: { on in
                            // Add or remove.
                            settings[AppearanceSettings.minimalTabs] =
                                on ? chosen + [tab.id] : chosen.filter { $0 != tab.id }
                        })
                ) {
                    // Icon and name.
                    Label(tab.title, systemImage: tab.systemImage)
                        // Names line up whatever the symbol's width.
                        .labelStyle(FixedIconLabelStyle())
                }
            }
        }
    }
}

/// The tab the island opens on: last used or a chosen one (CORE-06).
public struct DefaultTabRow: View {
    /// The shared island services.
    let services: IslandServices

    /// Creates the row.
    /// - Parameter services: The shared island services.
    public init(services: IslandServices) {
        // Store the services.
        self.services = services
    }

    /// A menu of tabs with "Last used" first.
    public var body: some View {
        // The picker.
        Picker(
            String(localized: "Open on", bundle: .module), selection: services.settings.binding(TabSettings.defaultTab)
        ) {
            // Empty means the last one used.
            Text("Last used tab", bundle: .module).tag("")
            // Every tab.
            ForEach(services.tabs.tabs) { tab in
                // Tagged with its ID.
                Text(tab.title).tag(tab.id)
            }
            // The grid.
            Text("All Tools", bundle: .module).tag(TabArrangement.allToolsID)
        }
        // A menu.
        .pickerStyle(.menu)
    }
}

/// Quick sizes for the open panel (LOOK-06).
public struct PanelPresetsRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Creates the row.
    /// - Parameter settings: The settings store.
    public init(settings: SettingsStore) {
        // Store the store.
        self.settings = settings
    }

    /// Two buttons.
    public var body: some View {
        // Label and buttons.
        LabeledContent(String(localized: "Presets", bundle: .module)) {
            // Side by side.
            HStack {
                // Smaller.
                Button(String(localized: "Compact", bundle: .module)) {
                    // Narrower.
                    settings[AppearanceSettings.panelWidth] = 480
                    // Shorter.
                    settings[AppearanceSettings.panelHeight] = 140
                }
                // The defaults.
                Button(String(localized: "Default", bundle: .module)) {
                    // Back to the default width.
                    settings.reset(AppearanceSettings.panelWidth)
                    // Back to the default height.
                    settings.reset(AppearanceSettings.panelHeight)
                }
            }
        }
    }
}

/// A label whose icon sits in a fixed-width slot, so names line up whatever the symbol's width.
struct FixedIconLabelStyle: LabelStyle {
    /// Icon slot, then the title.
    /// - Parameter configuration: The label's icon and title.
    func makeBody(configuration: Configuration) -> some View {
        // Side by side.
        HStack(spacing: 8) {
            // The icon, centered in its slot.
            configuration.icon
                // The same width for every symbol.
                .frame(width: 20)
            // The name.
            configuration.title
        }
    }
}
