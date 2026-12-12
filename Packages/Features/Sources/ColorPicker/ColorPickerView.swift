import NotchKit
import SwiftUI

/// The Colors tab: a Pick button and the recent colors; click copies, right-click offers every format.
struct ColorPickerView: View {
    /// What to show.
    let model: ColorPickerModel
    /// The settings, for the chosen format.
    let settings: SettingsStore
    /// Shows the magnifier.
    let onPick: @MainActor () -> Void
    /// Copies a color (nil format: the chosen one).
    let onCopy: @MainActor (PickedColor, ColorFormat?) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Top to bottom.
        VStack(alignment: .leading, spacing: 10) {
            // The button and the latest color's value.
            HStack {
                // Pick.
                Button(action: onPick) {
                    // Icon and label.
                    Label(String(localized: "Pick Color", bundle: .module), systemImage: "eyedropper")
                        // Room inside.
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        // The whole tile is clickable.
                        .contentShape(Rectangle())
                        // A faint tile.
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.primary.opacity(0.08)))
                }
                // No system chrome.
                .buttonStyle(.plain)
                // Not while picking.
                .disabled(model.isPicking)
                // Push the value right.
                Spacer()
                // The latest color in the chosen format.
                if let latest = model.recent.first {
                    // Its text.
                    Text(format.text(for: latest)).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                        .textSelection(.enabled)
                }
            }
            // The swatches.
            if model.recent.isEmpty {
                // A hint.
                Text("Colors you pick appear here. Click one to copy it.", bundle: .module)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else {
                // Two rows of six.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                    // Each color.
                    ForEach(model.recent) { color in swatch(color) }
                }
            }
        }
        // The island's text style.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Inset from the island's edges.
        .padding(.horizontal, 12)
    }

    /// The chosen format.
    private var format: ColorFormat {
        // From settings.
        ColorFormat(rawValue: settings.value(ColorPickerSettings.format)) ?? .hex
    }

    /// One color: click copies in the chosen format; the menu has every format.
    /// - Parameter color: The color.
    private func swatch(_ color: PickedColor) -> some View {
        // Copies.
        Button {
            // The chosen format.
            onCopy(color, nil)
        } label: {
            // The color.
            RoundedRectangle(cornerRadius: 6)
                // Filled.
                .fill(Color(red: color.unitRed, green: color.unitGreen, blue: color.unitBlue))
                // A hairline so dark colors show on the black island.
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.primary.opacity(0.2), lineWidth: 1))
                // A fixed height.
                .frame(height: 26)
        }
        // No system chrome.
        .buttonStyle(.plain)
        // The value on hover.
        .help(color.hex)
        // Every format.
        .contextMenu {
            // Each one.
            ForEach(ColorFormat.allCases, id: \.self) { format in
                // Copies it that way.
                Button(format.text(for: color)) { onCopy(color, format) }
            }
        }
    }
}
