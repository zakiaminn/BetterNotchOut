// NotchKit provides the helper's notice and reading texts.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the fans.
import SystemBridge

/// The Fans tab: each fan's speed, who decides about it, and how.
struct FansTab: View {
    /// What to show.
    let model: FansModel
    /// Reads the fans for as long as the tab is open.
    let follow: @MainActor () async -> Void
    /// Changes what's wanted of a fan.
    let choose: @MainActor (Int, FanChoice) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Every fan.
    var body: some View {
        // One of three.
        Group {
            // Read already.
            if let fans = model.fans {
                // MacBook Airs.
                if fans.isEmpty {
                    // Said.
                    IslandNote(Text("This Mac has no fans, or they can't be read.", bundle: .module))
                } else {
                    // Any number of them.
                    ScrollView {
                        // Under each other.
                        VStack(alignment: .leading, spacing: 10) {
                            // Each fan.
                            ForEach(fans) { group($0) }
                            // What's in the way, or good to know.
                            notices
                        }
                    }
                }
            } else {
                // A moment.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        // As every tab.
        .islandTabLayout()
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Up to date while it's open.
        .task { await follow() }
    }

    /// One fan: its speed, its mode and the mode's sliders.
    /// - Parameter fan: The fan.
    private func group(_ fan: FanReading) -> some View {
        // What's wanted of it.
        let choice = model.choice(for: fan.id)
        // Under each other.
        return VStack(alignment: .leading, spacing: 5) {
            // The name, the speed and the mode.
            HStack(spacing: 10) {
                // A fan.
                Image(systemName: "fan")
                // Which one.
                Text(model.name(of: fan.id)).font(theme.font(.header))
                // How fast, with digits that don't jiggle.
                Text("\(Int(fan.speed)) rpm", bundle: .module).monospacedDigit().foregroundStyle(theme.secondary)
                // Apart.
                Spacer()
                // Who decides.
                Picker(
                    selection: Binding(
                        get: { choice.mode },
                        set: { mode in change(fan.id) { $0.mode = mode } })
                ) {
                    // The firmware.
                    Text("Auto", bundle: .module).tag(FanMode.automatic)
                    // The user.
                    Text("Manual", bundle: .module).tag(FanMode.manual)
                    // The temperature.
                    Text("Curve", bundle: .module).tag(FanMode.curve)
                } label: {
                    // For VoiceOver.
                    Text(model.name(of: fan.id))
                }
                // Side by side, without the label.
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            // The mode's sliders.
            sliders(fan, choice)
        }
    }

    /// The sliders a mode needs.
    /// - Parameters:
    ///   - fan: The fan.
    ///   - choice: What's wanted of it.
    @ViewBuilder private func sliders(_ fan: FanReading, _ choice: FanChoice) -> some View {
        // By mode.
        switch choice.mode {
        // Nothing to set.
        case .automatic: EmptyView()
        // One speed.
        case .manual:
            // Slowest to fastest.
            slider(
                String(localized: "At least", bundle: .module), value: choice.share, range: 0...1,
                text: String(
                    localized: "\(Int(fan.minimum + choice.share * (fan.maximum - fan.minimum))) rpm", bundle: .module)
            ) { share in change(fan.id) { $0.share = share } }
        // Two temperatures.
        case .curve:
            // Where it starts.
            slider(
                String(localized: "Starts at", bundle: .module), value: choice.from, range: FanChoice.temperatures,
                text: ReadingText.temperature(choice.from)
            ) { celsius in change(fan.id) { $0.start(at: celsius.rounded()) } }
            // Where it's at full speed.
            slider(
                String(localized: "Full speed at", bundle: .module), value: choice.to, range: FanChoice.temperatures,
                text: ReadingText.temperature(choice.to)
            ) { celsius in change(fan.id) { $0.end(at: celsius.rounded()) } }
        }
    }

    /// Changes something about a fan's choice.
    /// - Parameters:
    ///   - id: The fan.
    ///   - edit: The change.
    private func change(_ id: Int, _ edit: (inout FanChoice) -> Void) {
        // As it is now.
        var choice = model.choice(for: id)
        // Changed.
        edit(&choice)
        // Sent.
        choose(id, choice)
    }

    /// A slider with its name and value.
    /// - Parameters:
    ///   - title: What it changes.
    ///   - value: The value.
    ///   - range: Its range.
    ///   - text: The value, for people.
    ///   - set: Changes it.
    private func slider(
        _ title: String, value: Double, range: ClosedRange<Double>, text: String,
        set: @escaping @MainActor (Double) -> Void
    ) -> some View {
        // Side by side.
        HStack(spacing: 8) {
            // What it is.
            Text(title).foregroundStyle(theme.secondary).frame(width: 80, alignment: .leading)
            // The slider.
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range)
                // Small.
                .controlSize(.small)
                // For VoiceOver.
                .accessibilityLabel(Text(title)).accessibilityValue(Text(text))
            // The value, with digits that don't jiggle.
            Text(text).monospacedDigit().frame(width: 62, alignment: .trailing)
        }
    }

    /// The missing helper, the heat, or what a speed means.
    @ViewBuilder private var notices: some View {
        // Nothing but Auto works without it.
        if model.needsHelper {
            // With its button.
            HelperNotice(controller: model.helper)
        } else if model.helper.status?.isTooHot == true {
            // The firmware has them.
            IslandNote(
                Text("Your Mac is very warm, so macOS is running the fans until it cools down.", bundle: .module))
        } else if model.isActive {
            // Why a fan may be faster than set.
            IslandNote(
                Text(
                    "Fans turn faster than set when your Mac gets warm, and go back to macOS at 95 °C.",
                    bundle: .module))
        }
    }
}
