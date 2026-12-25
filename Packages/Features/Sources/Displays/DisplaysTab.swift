// CoreGraphics provides display IDs.
import CoreGraphics
// NotchKit provides reading texts.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides monitor levels.
import SystemBridge

/// The Displays tab: a group of sliders and menus per display.
struct DisplaysTab: View {
    /// What to show.
    let model: DisplaysModel
    /// Changes a refresh rate.
    let onRate: @MainActor (Double, CGDirectDisplayID) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// The least a slider gets beside its name, in points.
    static let shortestSlider: CGFloat = 140

    /// Every display.
    var body: some View {
        // One of two.
        Group {
            // Read already.
            if let displays = model.displays {
                // Any number of them.
                ScrollView {
                    // Under each other.
                    VStack(alignment: .leading, spacing: 12) {
                        // Each display.
                        ForEach(displays) { group($0) }
                    }
                }
            } else {
                // Monitors take a moment.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        // As every tab.
        .islandTabLayout()
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // As it is now, and whatever changes it as long as this is open.
        .task { await model.follow() }
    }

    /// One display's controls.
    /// - Parameter display: The display.
    private func group(_ display: DisplayState) -> some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 5) {
            // The name, and its menus.
            HStack(spacing: 10) {
                // A Mac or a monitor.
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                // The name.
                Text(display.name).font(theme.font(.header)).lineLimit(1)
                // Apart.
                Spacer()
                // What's left to choose.
                menus(for: display)
            }
            // The sliders. In a grid they all start where the longest name ends.
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                // The brightness.
                slider(
                    String(localized: "Brightness", bundle: .texts), symbol: "sun.max", value: display.brightness,
                    onHold: { model.setHeld($0, of: display.id) }
                ) { model.setBrightness($0, of: display.id) }
                // Darker than that.
                slider(String(localized: "Extra dim", bundle: .texts), symbol: "moon", value: display.dim) {
                    // The picture.
                    model.setDim($0, of: display.id)
                }
                // Only monitors that answer.
                if let contrast = display.contrast {
                    // The contrast.
                    slider(
                        String(localized: "Contrast", bundle: .texts), symbol: "circle.lefthalf.filled",
                        value: contrast.share
                    ) {
                        // Over the cable.
                        model.setContrast($0, of: display.id)
                    }
                }
            }
            // Why the slider only darkens the picture.
            if display.method == .software, !display.isBuiltIn {
                // The monitor can't or won't.
                IslandNote(
                    Text(
                        "This monitor doesn't take brightness from your Mac, so the picture is darkened.",
                        bundle: .texts))
            }
        }
    }

    /// A display's menus: refresh rate, input and color temperature.
    /// - Parameter display: The display.
    @ViewBuilder private func menus(for display: DisplayState) -> some View {
        // Only with something to choose.
        if display.rates.count > 1 {
            // The refresh rates, highest first.
            choice(
                display.rate.map(DisplayState.text) ?? String(localized: "Refresh rate", bundle: .texts),
                label: String(localized: "Refresh rate", bundle: .texts), choices: display.rates.sorted(by: >),
                isCurrent: { $0 == display.rate }, name: DisplayState.text,
                choose: { onRate($0, display.id) })
        }
        // Monitors that say which input they show.
        if let input = display.input {
            // The inputs.
            choice(
                MonitorInput(rawValue: input)?.name ?? String(localized: "Input", bundle: .texts),
                label: String(localized: "Input", bundle: .texts), choices: MonitorInput.allCases,
                isCurrent: { $0.rawValue == input }, name: \.name, choose: { model.setInput($0, of: display.id) })
        }
        // Monitors that say how white their white is.
        if let preset = display.colorPreset {
            // The white points.
            choice(
                ColorTemperature(rawValue: preset)?.name ?? String(localized: "Color", bundle: .texts),
                label: String(localized: "Color temperature", bundle: .texts), choices: ColorTemperature.allCases,
                isCurrent: { $0.rawValue == preset }, name: \.name, choose: { model.setTemperature($0, of: display.id) }
            )
        }
    }

    /// A menu that shows the current choice.
    /// - Parameters:
    ///   - title: The current choice.
    ///   - label: What's chosen, for VoiceOver.
    ///   - choices: The choices.
    ///   - isCurrent: Whether one is chosen now.
    ///   - name: A choice's name.
    ///   - choose: Chooses one.
    private func choice<Choice: Hashable>(
        _ title: String, label: String, choices: [Choice], isCurrent: @escaping (Choice) -> Bool,
        name: @escaping (Choice) -> String, choose: @escaping @MainActor (Choice) -> Void
    ) -> some View {
        // A plain menu.
        Menu {
            // Each choice.
            ForEach(choices, id: \.self) { choice in
                // With a checkmark on the current one.
                Toggle(name(choice), isOn: Binding(get: { isCurrent(choice) }, set: { _ in choose(choice) }))
            }
        } label: {
            // The current one.
            Text(title).lineLimit(1)
        }
        // Compact.
        .menuStyle(.borderlessButton).fixedSize()
        // For VoiceOver.
        .accessibilityLabel(Text(verbatim: "\(label), \(title)"))
    }

    /// A row of the grid: a slider with its symbol, name and percentage.
    /// - Parameters:
    ///   - title: What it changes.
    ///   - symbol: The symbol.
    ///   - value: The value, 0…1.
    ///   - onHold: Told when the knob is grabbed and when it's let go.
    ///   - set: Changes it.
    private func slider(
        _ title: String, symbol: String, value: Double, onHold: @escaping @MainActor (Bool) -> Void = { _ in },
        set: @escaping @MainActor (Double) -> Void
    ) -> some View {
        // Side by side.
        GridRow {
            // What it is.
            HStack(spacing: 6) {
                // The symbol.
                Image(systemName: symbol).frame(width: 16)
                // The name, on a second line when it's too long for one.
                Text(title).lineLimit(2)
            }
            // Dim, and in full under the pointer if it had to be shortened.
            .foregroundStyle(theme.secondary).help(Text(title))
            // The slider has the name for VoiceOver, which would read it twice otherwise.
            .accessibilityHidden(true)
            // The slider.
            Slider(value: Binding(get: { value }, set: { set($0) }), in: 0...1, onEditingChanged: { onHold($0) })
                // Small.
                .controlSize(.small)
                // For VoiceOver.
                .accessibilityLabel(Text(title))
                // Long enough to use; a long name gets shorter first.
                .frame(minWidth: Self.shortestSlider)
            // The value, with digits that don't jiggle and room for "100%" in large text.
            Text(ReadingText.percent(value)).monospacedDigit()
                .frame(width: 36 * max(1, theme.textSize.scale), alignment: .trailing)
                // Dim.
                .foregroundStyle(theme.secondary)
        }
    }
}
