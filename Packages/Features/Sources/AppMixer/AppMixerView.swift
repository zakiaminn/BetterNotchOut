// AppKit provides app icons.
import AppKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the mix and access state.
import SystemBridge

/// The Mixer tab: a row per app with its volume; a row opens to show EQ and output.
struct AppMixerView: View {
    /// The apps and state.
    let model: AppMixerModel
    /// Changes a row's mix.
    let onMix: @MainActor (String, AudioMix) -> Void
    /// Picks a row's output (nil for the system's).
    let onOutput: @MainActor (String, String?) -> Void
    /// Puts a row back.
    let onReset: @MainActor (String) -> Void
    /// Asks for System Audio Recording.
    let onAllow: @MainActor () -> Void
    /// The open row.
    @State private var expanded: String?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The access note or the rows.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // Needs the grant first.
            if model.access != .granted {
                // Explain, with a button when macOS can still ask.
                accessNote
            } else if model.apps.isEmpty {
                // Nothing playing.
                Text("Apps show up here while they play sound.", bundle: .module)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else {
                // The rows, scrolling when there are many.
                ScrollView {
                    // One per app.
                    VStack(spacing: 6) {
                        // Each app.
                        ForEach(model.apps) { app in
                            // Its row.
                            row(app)
                        }
                    }
                }
            }
        }
        // Body text.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Padding.
        .padding(.horizontal, 12)
    }

    /// The note shown until System Audio Recording is allowed.
    @ViewBuilder private var accessNote: some View {
        // By state.
        switch model.access {
        // Not asked yet.
        case .notDetermined:
            // Explain.
            Text(
                "The mixer needs System Audio Recording to change an app's sound. Untouched apps are never recorded.",
                bundle: .module
            )
            // Small.
            .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            // Ask.
            Button {
                // Show macOS's prompt.
                onAllow()
            } label: {
                // Label.
                Text("Allow", bundle: .module)
            }
            // Island style.
            .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 4)
            // A pill.
            .background(Capsule().fill(theme.primary.opacity(0.15)))
        // Turned off.
        case .denied:
            // Where to turn it on.
            Text(
                "Turn on System Audio Recording for BetterNotchOut in System Settings → Privacy & Security to use the mixer.",
                bundle: .module
            )
            // Small.
            .font(theme.font(.caption)).foregroundStyle(theme.secondary)
        // Can't tell.
        default:
            // The mixer stays off.
            Text("The mixer can't check System Audio Recording on this Mac, so it stays off.", bundle: .module)
                // Small.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
        }
    }

    /// One app's row.
    /// - Parameter app: The app.
    @ViewBuilder private func row(_ app: MixerApp) -> some View {
        // Its mix.
        let mix = model.mix(for: app.id)
        // Stacked: the volume line, then the open part.
        VStack(alignment: .leading, spacing: 4) {
            // Icon, name, volume, more.
            HStack(spacing: 8) {
                // The app's icon.
                Image(nsImage: NSRunningApplication(processIdentifier: app.pid)?.icon ?? NSImage())
                    // Small.
                    .resizable().frame(width: 18, height: 18)
                    // Decorative.
                    .accessibilityHidden(true)
                // The name.
                Text(app.name).lineLimit(1).frame(width: 90, alignment: .leading)
                // The volume.
                Slider(
                    value: Binding(
                        get: { Double(mix.volume) }, set: { onMix(app.id, Self.with(mix, volume: Float($0))) }),
                    in: 0...1
                )
                // Named for VoiceOver.
                .accessibilityLabel(Text("\(app.name) volume", bundle: .module))
                // Open or close the EQ.
                Button {
                    // Toggle.
                    expanded = expanded == app.id ? nil : app.id
                } label: {
                    // A chevron.
                    Image(systemName: expanded == app.id ? "chevron.up" : "slider.horizontal.3")
                }
                // No chrome.
                .buttonStyle(.plain)
                // Named for VoiceOver.
                .accessibilityLabel(Text("EQ and output", bundle: .module))
            }
            // The EQ and output, when open.
            if expanded == app.id { details(app, mix: mix) }
            // A problem, if any.
            if let problem = model.problems[app.id] {
                // Its words.
                Text(problem).font(theme.font(.caption)).foregroundStyle(theme.secondary)
            }
        }
    }

    /// The EQ sliders, the output menu and reset.
    /// - Parameters:
    ///   - app: The app.
    ///   - mix: Its mix.
    @ViewBuilder private func details(_ app: MixerApp, mix: AudioMix) -> some View {
        // The three bands.
        HStack(spacing: 8) {
            // Bass.
            band(String(localized: "Bass", bundle: .module), value: mix.bass) {
                onMix(app.id, Self.with(mix, bass: $0))
            }
            // Mid.
            band(String(localized: "Mid", bundle: .module), value: mix.mid) { onMix(app.id, Self.with(mix, mid: $0)) }
            // Treble.
            band(String(localized: "Treble", bundle: .module), value: mix.treble) {
                onMix(app.id, Self.with(mix, treble: $0))
            }
        }
        // Output and reset.
        HStack {
            // The output picker.
            Menu {
                // The system's output.
                Button {
                    // Follow the system.
                    onOutput(app.id, nil)
                } label: {
                    // Label.
                    Text("Same as the Mac", bundle: .module)
                }
                // Each device.
                ForEach(model.devices) { device in
                    // Pick it.
                    Button(device.name) { onOutput(app.id, device.uid) }
                }
            } label: {
                // The current choice.
                Text(outputName(for: app.id)).lineLimit(1)
            }
            // Compact.
            .menuStyle(.borderlessButton).fixedSize()
            // Push reset right.
            Spacer()
            // Reset.
            Button {
                // Back to how it was.
                onReset(app.id)
            } label: {
                // Label.
                Text("Reset", bundle: .module)
            }
            // No chrome.
            .buttonStyle(.plain)
        }
        // Small.
        .font(theme.font(.caption))
    }

    /// One EQ band's slider.
    /// - Parameters:
    ///   - title: The band's name.
    ///   - value: Its gain.
    ///   - set: Sets its gain.
    private func band(_ title: String, value: Float, set: @escaping @MainActor (Float) -> Void) -> some View {
        // Name over slider.
        VStack(spacing: 0) {
            // Name and gain.
            Text(verbatim: "\(title) \(value > 0 ? "+" : "")\(Int(value.rounded())) dB").font(theme.font(.caption))
                .lineLimit(1)
            // The slider, in whole dB.
            Slider(value: Binding(get: { Double(value) }, set: { set(Float($0.rounded())) }), in: -12...12)
                // Named for VoiceOver.
                .accessibilityLabel(Text(title))
        }
    }

    /// The name of a row's output.
    /// - Parameter id: The row.
    private func outputName(for id: String) -> String {
        // A chosen device's name.
        if let uid = model.outputs[id], let device = model.devices.first(where: { $0.uid == uid }) {
            return device.name
        }
        // The system's.
        return String(localized: "Same as the Mac", bundle: .module)
    }

    /// A mix with one value changed.
    /// - Parameters:
    ///   - mix: The mix.
    ///   - volume: A new volume.
    ///   - bass: A new bass gain.
    ///   - mid: A new mid gain.
    ///   - treble: A new treble gain.
    static func with(
        _ mix: AudioMix, volume: Float? = nil, bass: Float? = nil, mid: Float? = nil, treble: Float? = nil
    ) -> AudioMix {
        // Each value, new or kept.
        AudioMix(
            volume: volume ?? mix.volume, bass: bass ?? mix.bass, mid: mid ?? mix.mid, treble: treble ?? mix.treble)
    }
}
