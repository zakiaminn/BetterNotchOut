// CoreAudio provides AudioObjectID.
import CoreAudio
// NotchKit provides the feature protocol and tabs.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the tab's view.
import SwiftUI
// SystemBridge provides the audio bridge.
import SystemBridge

/// The output devices and the current one, for the tab.
@MainActor
@Observable
final class SoundOutputModel {
    /// Every output device, sorted by name.
    var outputs: [AudioDevice] = []
    /// The default output.
    var current: AudioObjectID?
    /// The default output's volume, or nil when it has none.
    var volume: Float?
    /// Whether the default output's volume can change.
    var canSetVolume = false
}

/// Picks the output device from the notch, with the current output's volume (AUD-06).
@MainActor
final class SoundOutputFeature: Feature {
    /// Stable key; also names its tab.
    static let id: FeatureID = "soundOutput"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Sound Output", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Switch speakers, headphones and displays from the notch.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The audio devices.
    private let audio: any AudioHardware
    /// The tab's state.
    let model = SoundOutputModel()
    /// The current output's volume observation.
    private var volumeObservation: AudioObservation?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real hardware.
        self.init(context: context, audio: CoreAudioHardware())
    }

    /// Creates the feature with its hardware (tests pass a double).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - audio: The audio devices.
    init(context: FeatureContext, audio: any AudioHardware) {
        // Keep the context.
        self.context = context
        // The hardware.
        self.audio = audio
    }

    /// Reads the devices, follows changes and adds the tab.
    func start() async throws {
        // Devices coming and going.
        let devices = audio.observe(.devices) { [weak self] in self?.refresh() }
        // The default changing (here or in System Settings).
        let current = audio.observe(.defaultDevice(.output)) { [weak self] in self?.refresh() }
        // Released with the feature.
        context.resources.track(.observer) {
            // Both.
            devices.cancel()
            // And the default.
            current.cancel()
        }
        // The volume observation goes too.
        context.resources.track(.observer) { [weak self] in
            // Stop it.
            self?.volumeObservation?.cancel()
            // Forget it.
            self?.volumeObservation = nil
        }
        // The tab.
        context.addTab(
            IslandTab(
                id: "soundOutput", title: String(localized: "Sound", bundle: .texts), systemImage: "hifispeaker.2",
                preferredHeight: 150
            ) { [model, weak self] in
                // The list.
                SoundOutputView(
                    model: model, onSelect: { self?.select($0) }, onVolume: { self?.setVolume($0) })
            })
        // The first read.
        refresh()
        // Note the start.
        context.logger.info("sound output started with \(self.model.outputs.count) outputs")
    }

    /// Releases the tab and observations.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("sound output stopped")
    }

    /// Makes a device the default output.
    /// - Parameter id: The device.
    func select(_ id: AudioObjectID) {
        // Already it.
        guard id != model.current else { return }
        // Switch.
        audio.setDefaultDevice(id, for: .output)
        // Read back (the observer usually gets there first).
        refresh()
    }

    /// Sets the current output's volume from the slider.
    /// - Parameter value: From 0 to 1.
    func setVolume(_ value: Float) {
        // The current output.
        guard let current = model.current else { return }
        // Set it.
        audio.setVolume(value, of: current, .output)
        // Show it.
        model.volume = audio.volume(of: current, .output)
    }

    /// Reads the outputs and the current one's volume.
    private func refresh() {
        // The outputs.
        let outputs = audio.devices().filter(\.hasOutput)
        // Only real changes reach the view.
        if model.outputs != outputs { model.outputs = outputs }
        // The default.
        let current = audio.defaultDevice(.output)
        // A new default needs a new volume observation.
        if current != model.current {
            // Store it.
            model.current = current
            // Follow its volume.
            followVolume(of: current)
        }
        // Its volume.
        readVolume()
    }

    /// Follows one device's volume.
    /// - Parameter id: The device, or nil for none.
    private func followVolume(of id: AudioObjectID?) {
        // Drop the old one.
        volumeObservation?.cancel()
        // Nothing to follow.
        guard let id else {
            // None.
            volumeObservation = nil
            // Done.
            return
        }
        // Follow it.
        volumeObservation = audio.observe(.volume(id, .output)) { [weak self] in self?.readVolume() }
    }

    /// Reads the current output's volume.
    private func readVolume() {
        // The device.
        guard let current = model.current else {
            // No volume.
            model.volume = nil
            // Done.
            return
        }
        // Its level.
        model.volume = audio.volume(of: current, .output)
        // Whether the slider works.
        model.canSetVolume = audio.canSetVolume(of: current, .output)
    }
}

/// The tab: a slider for the current output and a row per device.
struct SoundOutputView: View {
    /// The devices and state.
    let model: SoundOutputModel
    /// Makes a device the default.
    let onSelect: @MainActor (AudioObjectID) -> Void
    /// Sets the volume.
    let onVolume: @MainActor (Float) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The slider and the list.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // The volume, when the output has an adjustable one.
            if let volume = model.volume, model.canSetVolume {
                // Speaker icons around a slider.
                HStack(spacing: 8) {
                    // Quiet.
                    Image(systemName: "speaker.fill").font(theme.font(.caption))
                    // The slider.
                    Slider(value: Binding(get: { Double(volume) }, set: { onVolume(Float($0)) }), in: 0...1)
                        // Named for VoiceOver.
                        .accessibilityLabel(Text("Volume", bundle: .texts))
                    // Loud.
                    Image(systemName: "speaker.wave.3.fill").font(theme.font(.caption))
                }
            }
            // The devices, scrolling when there are many.
            ScrollView {
                // One per row.
                VStack(spacing: 2) {
                    // Each output.
                    ForEach(model.outputs) { device in
                        // Its row.
                        Button {
                            // Switch to it.
                            onSelect(device.id)
                        } label: {
                            // Icon, name, check.
                            HStack(spacing: 8) {
                                // How it's connected.
                                Image(systemName: device.transport.outputSymbol).frame(width: 18)
                                // Its name.
                                Text(device.name).lineLimit(1)
                                // Push the check right.
                                Spacer(minLength: 4)
                                // The current one.
                                if device.id == model.current { Image(systemName: "checkmark") }
                            }
                            // Row padding.
                            .padding(.vertical, 4).padding(.horizontal, 8)
                            // The whole row is clickable.
                            .contentShape(Rectangle())
                            // The current one is highlighted.
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(
                                    device.id == model.current ? theme.primary.opacity(0.12) : .clear))
                        }
                        // No button chrome.
                        .buttonStyle(.plain)
                        // Read as selected.
                        .accessibilityAddTraits(device.id == model.current ? .isSelected : [])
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
}
