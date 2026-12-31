// NotchKit provides the feature protocol, header buttons and shortcuts.
import NotchKit
// NotchUI provides RGBAColor.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the audio bridge.
import SystemBridge

/// The Mic Mute feature's settings.
enum MicMuteSettings {
    /// Show a red microphone beside the notch while muted.
    static let showStatus = SettingKey<Bool>("micMute.showStatus", default: true)
}

/// Whether the microphones are muted, for the header button.
@MainActor
@Observable
final class MicMuteModel {
    /// True while every input is silent.
    var isMuted = false
}

/// Mutes every microphone from a header button or a shortcut, and lights up while muted
/// (AUD-08). A microphone plugged in while muted is muted too.
@MainActor
final class MicMuteFeature: Feature {
    /// Stable key; also names its settings (`micMute.*`).
    static let id: FeatureID = "micMute"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Mic Mute", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Mute every microphone with a shortcut or a button on the notch.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("micMute.toggle")
    /// The recordable shortcut.
    static let toggleShortcut = FeatureShortcut(id, "toggleMute")
    /// The status item's ID.
    static let statusID = "micMute.muted"
    /// Red, for the status icon.
    static let red = RGBAColor(red: 1, green: 0.27, blue: 0.23)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The audio devices.
    private let audio: any AudioHardware
    /// Does the muting.
    private let muter: MicMuter
    /// The button's state.
    let model = MicMuteModel()
    /// Whether the user wants the microphones muted (new ones follow it).
    private var wantsMuted = false
    /// Per-input observations, rebuilt when devices come and go.
    private var inputObservations: [AudioObservation] = []
    /// The status icon, while shown.
    private var statusToken: ResourceLedger.Token?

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
        // The muter.
        self.muter = MicMuter(audio: audio, settings: context.settings)
    }

    /// Reads the state, adds the button and shortcut, and follows the inputs.
    func start() async throws {
        // Muted already (from before a relaunch, or by another app)?
        wantsMuted = muter.isMuted()
        // The button's state.
        model.isMuted = wantsMuted
        // The header button.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "micMute.toggle", title: String(localized: "Mute Microphone", bundle: .texts), systemImage: "mic",
                activeSystemImage: "mic.slash.fill", isActive: { [model] _ in model.isMuted }
            ) { [weak self] _ in self?.toggle() })
        // The shortcut.
        context.onShortcut(Self.toggleShortcut) { [weak self] in self?.toggle() }
        // Devices coming and going.
        let devices = audio.observe(.devices) { [weak self] in self?.devicesChanged() }
        // Released with the feature.
        context.resources.track(.observer) { devices.cancel() }
        // Per-input observations are released on stop.
        context.resources.track(.observer) { [weak self] in self?.cancelInputObservations() }
        // The status option.
        context.onSettingChange(MicMuteSettings.showStatus) { [weak self] _ in self?.updateStatus() }
        // Follow each input.
        observeInputs()
        // The icon, if muted.
        updateStatus()
        // Note the start.
        context.logger.info("mic mute started, muted: \(self.wantsMuted)")
    }

    /// Releases everything. Leaves the microphones as they are: muting is the user's choice.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // The status is gone.
        statusToken = nil
        // Note the stop.
        context.logger.info("mic mute stopped")
    }

    /// Mutes or unmutes every microphone and says so.
    func toggle() {
        // The new intent.
        wantsMuted = !model.isMuted
        // Act on it.
        if wantsMuted { muter.mute() } else { muter.unmute() }
        // Read back.
        refresh()
        // Say so.
        context.showPopup(
            IslandPopup(
                systemImage: model.isMuted ? "mic.slash.fill" : "mic.fill",
                title: model.isMuted
                    ? String(localized: "Microphone muted", bundle: .texts)
                    : String(localized: "Microphone on", bundle: .texts)))
    }

    /// A device came or went: mute new inputs if wanted, and follow them.
    private func devicesChanged() {
        // New inputs follow the user's choice.
        if wantsMuted { muter.mute() }
        // Follow the current inputs.
        observeInputs()
        // Read back.
        refresh()
    }

    /// Follows each input's mute and level, so changes made elsewhere show on the button.
    private func observeInputs() {
        // Drop the old ones.
        cancelInputObservations()
        // Each input.
        for device in muter.inputs {
            // Its mute switch.
            inputObservations.append(audio.observe(.mute(device.id, .input)) { [weak self] in self?.refresh() })
            // Its level.
            inputObservations.append(audio.observe(.volume(device.id, .input)) { [weak self] in self?.refresh() })
        }
    }

    /// Stops following the inputs.
    private func cancelInputObservations() {
        // Each one.
        for observation in inputObservations {
            // Stop it.
            observation.cancel()
        }
        // Forget them.
        inputObservations = []
    }

    /// Reads whether everything is muted and updates the button and icon.
    private func refresh() {
        // The truth.
        let muted = muter.isMuted()
        // Only real changes.
        if model.isMuted != muted { model.isMuted = muted }
        // The icon follows.
        updateStatus()
    }

    /// Shows the red microphone beside the notch while muted.
    private func updateStatus() {
        // Wanted now.
        let wanted = model.isMuted && context.settings[MicMuteSettings.showStatus]
        // Already right.
        guard wanted != (statusToken != nil) else { return }
        // Take it down.
        if let statusToken {
            // Remove it.
            context.resources.release(statusToken)
            // Forget it.
            self.statusToken = nil
        }
        // Put it up.
        if wanted {
            // On the trailing side, in red.
            statusToken = context.showStatus(
                IslandStatusItem(
                    id: Self.statusID, systemImage: "mic.slash.fill", tint: Self.red,
                    accessibilityLabel: String(localized: "Microphone muted", bundle: .texts)))
        }
    }
}
