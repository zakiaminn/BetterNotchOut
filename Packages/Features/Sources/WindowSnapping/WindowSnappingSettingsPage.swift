// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the editor.
import SwiftUI

extension WindowSnappingFeature {
    /// The Window Snapping page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let access = String(localized: "Permission", bundle: .texts)
        // Shortcuts.
        let keyboard = String(localized: "Keyboard", bundle: .texts)
        // The notch.
        let notch = String(localized: "Notch and tiles", bundle: .texts)
        // The zones.
        let zones = String(localized: "Zones", bundle: .texts)
        // Row titles.
        let left = String(localized: "Snap to the left half", bundle: .texts)
        // Full.
        let full = String(localized: "Fill the screen", bundle: .texts)
        // Right.
        let right = String(localized: "Snap to the right half", bundle: .texts)
        // Dragging.
        let drag = String(localized: "Drag windows to the notch", bundle: .texts)
        // Columns.
        let perRow = String(localized: "Tiles per row", bundle: .texts)
        // Gaps.
        let gap = String(localized: "Space between windows", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "rectangle.split.2x1",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // ⌃⌥⌘←.
                SettingsRow(id: "left", title: left, section: keyboard, keywords: ["shortcut", "half", "tile"]) {
                    // Recordable.
                    FeatureShortcutRow(leftShortcut, title: left)
                },
                // ⌃⌥⌘↩.
                SettingsRow(id: "full", title: full, section: keyboard, keywords: ["shortcut", "maximize", "zoom"]) {
                    // Recordable.
                    FeatureShortcutRow(fullShortcut, title: full)
                },
                // ⌃⌥⌘→.
                SettingsRow(id: "right", title: right, section: keyboard, keywords: ["shortcut", "half", "tile"]) {
                    // Recordable.
                    FeatureShortcutRow(rightShortcut, title: right)
                },
                // Dragging.
                SettingsRow(id: "drag", title: drag, section: notch, keywords: ["drop", "tile", "snap"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: WindowSnappingSettings.dragToNotch, title: drag,
                        detail: String(
                            localized:
                                "The tiles open when a window reaches the notch. If macOS fills the screen instead, turn off “Drag windows to menu bar to fill screen” in System Settings → Desktop & Dock.",
                            bundle: .texts))
                },
                // Columns.
                SettingsRow(id: "perRow", title: perRow, section: notch, keywords: ["columns", "grid"], isMore: true) {
                    // 2 to 8.
                    NumberSliderRow(
                        settings: settings, key: WindowSnappingSettings.tilesPerRow, title: perRow, range: 2...8,
                        step: 1, format: { $0.formatted(.number.precision(.fractionLength(0))) })
                },
                // Gaps.
                SettingsRow(
                    id: "gap", title: gap, section: notch, keywords: ["gap", "margin", "padding"], isMore: true
                ) {
                    // None to 24 points.
                    NumberSliderRow(
                        settings: settings, key: WindowSnappingSettings.gap, title: gap, range: 0...24, step: 2,
                        format: NumberSliderRow.points)
                },
                // The zones.
                SettingsRow(
                    id: "zones", title: zones, section: zones, keywords: ["halves", "thirds", "quarters"], isMore: true
                ) {
                    // The editor.
                    SnapZoneEditor(settings: settings)
                },
            ])
    }
}

/// Lists the zones for renaming, resizing, hiding and reordering, with a button that adds one.
struct SnapZoneEditor: View {
    /// The settings store.
    let settings: SettingsStore

    /// The rows, then the buttons.
    var body: some View {
        // The zones as they are.
        let zones = SnapZones.decode(settings[WindowSnappingSettings.zones])
        // One under another.
        VStack(alignment: .leading, spacing: 8) {
            // Each zone.
            ForEach(Array(zones.enumerated()), id: \.element.id) { index, zone in
                // Its row.
                SnapZoneRow(
                    zone: zone, isFirst: index == 0, isLast: index == zones.count - 1,
                    update: { changed in save(zones.map { $0.id == changed.id ? changed.clamped : $0 }) },
                    move: { save(StoredList.moving(zones, from: index, by: $0)) },
                    remove: { save(zones.filter { $0.id != zone.id }) })
            }
            // Add and reset.
            HStack {
                // A new zone in the middle.
                Button(String(localized: "Add Zone", bundle: .texts)) { save(zones + [SnapZones.custom()]) }
                // Back to the built-in list.
                Button(String(localized: "Reset Zones", bundle: .texts)) { save(SnapZones.builtIn) }
                    // Nothing to reset.
                    .disabled(settings[WindowSnappingSettings.zones].isEmpty)
            }
            // What the numbers mean.
            Text(
                "Left, top, width and height are percentages of the screen. Hidden zones still work from the command palette.",
                bundle: .texts
            )
            // Smaller.
            .font(.callout)
            // Quieter.
            .foregroundStyle(.secondary)
        }
    }

    /// Saves the zones.
    /// - Parameter zones: The new list, in order.
    private func save(_ zones: [SnapZone]) {
        // As text.
        settings[WindowSnappingSettings.zones] = SnapZones.encode(zones)
    }
}

/// One zone in Settings.
struct SnapZoneRow: View {
    /// The zone.
    let zone: SnapZone
    /// Whether it's first, which disables "move up".
    let isFirst: Bool
    /// Whether it's last, which disables "move down".
    let isLast: Bool
    /// Saves a changed copy.
    let update: (SnapZone) -> Void
    /// Moves it up (-1) or down (+1).
    let move: (Int) -> Void
    /// Removes it.
    let remove: () -> Void

    /// Switch, picture, name, numbers and buttons in a row.
    var body: some View {
        // Side by side.
        HStack(spacing: 8) {
            // Whether it has a tile.
            Toggle(isOn: Binding(get: { zone.isShown }, set: { changed(\.isShown, $0) })) {
                // For VoiceOver.
                Text("Show Tile", bundle: .texts)
            }
            // A small box.
            .toggleStyle(.checkbox)
            // The row says it.
            .labelsHidden()
            // What it looks like.
            ZoneIcon(zone: zone, fill: .accentColor)
                // Shaped like a screen.
                .frame(width: 36, height: 24)
            // The name; built-in names show as the placeholder.
            TextField(
                text: Binding(get: { zone.name }, set: { changed(\.name, $0) }),
                prompt: Text(verbatim: SnapZones.title(of: zone))
            ) {
                // For VoiceOver.
                Text("Name", bundle: .texts)
            }
            // Boxed.
            .textFieldStyle(.roundedBorder)
            // The prompt says it.
            .labelsHidden()
            // Enough for a short name.
            .frame(minWidth: 90)
            // The four numbers.
            percent(\.x, Text("Left", bundle: .texts))
            // Top.
            percent(\.y, Text("Top", bundle: .texts))
            // Width.
            percent(\.width, Text("Width", bundle: .texts))
            // Height.
            percent(\.height, Text("Height", bundle: .texts))
            // Order and removal.
            buttons
        }
    }

    /// Up, down and, for the user's own zones, remove.
    private var buttons: some View {
        // Close together.
        HStack(spacing: 4) {
            // Up.
            Button {
                // One place.
                move(-1)
            } label: {
                // An arrow.
                Image(systemName: "chevron.up")
            }
            // Already first.
            .disabled(isFirst)
            // Spoken.
            .accessibilityLabel(Text("Move Up", bundle: .texts))
            // Down.
            Button {
                // One place.
                move(1)
            } label: {
                // An arrow.
                Image(systemName: "chevron.down")
            }
            // Already last.
            .disabled(isLast)
            // Spoken.
            .accessibilityLabel(Text("Move Down", bundle: .texts))
            // Gone for good; built-in zones are hidden instead.
            Button {
                // Removed.
                remove()
            } label: {
                // A minus.
                Image(systemName: "minus.circle")
            }
            // Only the user's own.
            .disabled(!zone.isCustom)
            // Spoken.
            .accessibilityLabel(Text("Remove", bundle: .texts))
        }
        // Just the symbols.
        .buttonStyle(.borderless)
    }

    /// A field for one of the numbers, shown as a percentage.
    /// - Parameters:
    ///   - keyPath: The number.
    ///   - label: What it is.
    private func percent(_ keyPath: WritableKeyPath<SnapZone, Double>, _ label: Text) -> some View {
        // Saved when the field is done being edited.
        TextField(
            value: Binding(get: { zone[keyPath: keyPath] }, set: { changed(keyPath, $0) }),
            format: .percent.precision(.fractionLength(0...1))
        ) {
            // For VoiceOver.
            label
        }
        // Boxed.
        .textFieldStyle(.roundedBorder)
        // Explained by the help text.
        .labelsHidden()
        // Digits line up.
        .monospacedDigit()
        // Room for "66.7%".
        .frame(width: 58)
        // Says which one it is.
        .help(label)
    }

    /// Saves a copy with one value changed.
    /// - Parameters:
    ///   - keyPath: The value.
    ///   - value: Its new value.
    private func changed<Value>(_ keyPath: WritableKeyPath<SnapZone, Value>, _ value: Value) {
        // A copy.
        var copy = zone
        // Changed.
        copy[keyPath: keyPath] = value
        // Saved.
        update(copy)
    }
}
