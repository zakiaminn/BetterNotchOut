// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

extension DesktopWidgetsFeature {
    /// The feature's page in Settings.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // The page's sections.
        let list = String(localized: "Widgets", bundle: .module)
        // How they look.
        let look = String(localized: "Look", bundle: .module)
        // The rows' titles.
        let plate = String(localized: "Background", bundle: .module)
        // Not by accident.
        let locked = String(localized: "Lock positions", bundle: .module)
        // The song's words.
        let lyrics = String(localized: "Show the lyric line in Now Playing", bundle: .module)
        // How often.
        let pace = String(localized: "Next photo of a folder", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "rectangle.3.group",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Which there are.
                SettingsRow(
                    id: "list", title: list, section: list,
                    keywords: ["add", "remove", "size", "clock", "weather", "photo", "calendar", "music"]
                ) { DesktopWidgetsListRow() },
                // Not by accident.
                SettingsRow(id: "locked", title: locked, section: list, keywords: ["move", "drag"]) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: DesktopWidgetsSettings.isLocked, title: locked,
                        detail: String(localized: "Buttons and the right-click menu still work.", bundle: .module))
                },
                // Glass or solid.
                SettingsRow(id: "plate", title: plate, section: look, keywords: ["glass", "solid"]) {
                    // Two choices.
                    ChoicePickerRow(
                        settings: settings, key: DesktopWidgetsSettings.plate, title: plate, detail: nil,
                        choices: [
                            SettingChoice(.glass, String(localized: "Glass", bundle: .module)),
                            SettingChoice(.solid, String(localized: "Solid", bundle: .module)),
                        ], segmented: true)
                },
                // The song's words.
                SettingsRow(id: "lyrics", title: lyrics, section: look, keywords: ["lyrics", "music"]) {
                    // A switch.
                    SettingToggleRow(settings: settings, key: DesktopWidgetsSettings.lyrics, title: lyrics)
                },
                // How often.
                SettingsRow(id: "pace", title: pace, section: look, keywords: ["photo", "folder"]) {
                    // Three choices.
                    ChoicePickerRow(
                        settings: settings, key: DesktopWidgetsSettings.photoPace, title: pace, detail: nil,
                        choices: DesktopPhotoPace.allCases.map { SettingChoice($0, $0.title) })
                },
            ])
    }
}

/// The widgets there are, with their sizes, and a menu to add one.
private struct DesktopWidgetsListRow: View {
    /// The list and the menu.
    var body: some View {
        // Only while it runs.
        if let feature = DesktopWidgetsFeature.running {
            // From the top.
            VStack(alignment: .leading, spacing: 8) {
                // Each widget.
                ForEach(feature.model.widgets) { widget in
                    // Its line.
                    DesktopWidgetLine(widget: widget, feature: feature)
                }
                // One more.
                Menu(String(localized: "Add Widget", bundle: .module)) {
                    // Every kind, as often as wanted.
                    ForEach(DesktopWidgetKind.allCases) { kind in
                        // By name.
                        Button(kind.title, systemImage: kind.systemImage) { feature.add(kind) }
                    }
                }
                // As wide as its title.
                .fixedSize().disabled(feature.model.widgets.count >= DesktopWidgetsFeature.most)
                // How to go on.
                Text(
                    "Drag widgets where you want them. They line up with each other. Right-click one to change or remove it.",
                    bundle: .module
                )
                // Smaller.
                .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            // It has to run to show something.
            Text("Turn on Desktop Widgets to add some.", bundle: .module).foregroundStyle(.secondary)
        }
    }
}

/// One widget in Settings.
private struct DesktopWidgetLine: View {
    /// The widget.
    let widget: DesktopWidget
    /// Changes it.
    let feature: DesktopWidgetsFeature

    /// Its name, its size and a button to remove it.
    var body: some View {
        // Side by side.
        HStack {
            // What it is.
            Label(widget.kind.title, systemImage: widget.kind.systemImage)
            // To the right.
            Spacer()
            // For photos.
            if widget.kind == .photo {
                // Another one.
                Button(String(localized: "Choose…", bundle: .module)) { feature.choosePhoto(for: widget.id) }
            }
            // How large.
            Picker(
                String(localized: "Size", bundle: .module),
                selection: Binding(get: { widget.size }, set: { feature.resize(widget.id, to: $0) })
            ) {
                // Those that fit the kind, from small to large.
                ForEach(DesktopWidgetSize.allCases.filter(widget.kind.sizes.contains)) { size in
                    // By name.
                    Text(verbatim: size.title).tag(size)
                }
            }
            // The menu says enough.
            .labelsHidden().fixedSize()
            // Away.
            Button {
                // Only this one.
                feature.remove(widget.id)
            } label: {
                // A minus.
                Image(systemName: "minus.circle")
            }
            // Without a frame.
            .buttonStyle(.borderless).accessibilityLabel(Text("Remove Widget", bundle: .module))
        }
    }
}
