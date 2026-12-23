// SystemBridge provides the audio bridge.
import SystemBridge

/// The microphones as a call sees them: no app lets another one press its mute button, so muting a
/// call from the island mutes every microphone, and the end of the call puts them back.
@MainActor
public final class CallMicrophone {
    /// Whether they were muted for a call that's still going on; survives a crash, so the next start
    /// can put them back.
    static let isMutedForCall = SettingKey<Bool>("calls.isMutedForCall", default: false)

    /// The audio devices.
    private let audio: any AudioHardware
    /// Mutes them.
    private let muter: MicMuter
    /// Where the flag is kept.
    private let settings: SettingsStore
    /// Follows changes made elsewhere.
    private var observations: [AudioObservation] = []
    /// Runs when they were muted or unmuted.
    private var onChange: (@MainActor (Bool) -> Void)?

    /// Creates the switch.
    /// - Parameters:
    ///   - audio: The audio devices.
    ///   - settings: Where levels and the flag are kept.
    public init(audio: any AudioHardware, settings: SettingsStore) {
        // Kept.
        self.audio = audio
        // Kept.
        self.settings = settings
        // On the same devices.
        muter = MicMuter(audio: audio, settings: settings)
    }

    /// Whether every microphone is muted.
    public var isMuted: Bool {
        // As they are.
        muter.isMuted()
    }

    /// Follows the microphones for a call.
    /// - Parameter onChange: Runs at once and after every change, with whether they're muted.
    public func begin(_ onChange: @escaping @MainActor (Bool) -> Void) {
        // An earlier call's.
        stopObserving()
        // Told from now on.
        self.onChange = onChange
        // Every microphone, as they are now.
        observe()
        // As it is.
        onChange(isMuted)
    }

    /// Mutes the microphones, or unmutes them.
    public func toggle() {
        // The other way.
        let mutes = !isMuted
        // Done.
        if mutes { muter.mute() } else { muter.unmute() }
        // Remembered, to put back later.
        settings[Self.isMutedForCall] = mutes
        // Told, also when no device says so itself.
        onChange?(isMuted)
    }

    /// Ends the call: microphones muted for it work again.
    public func end() {
        // Nobody is told any more.
        onChange = nil
        // Nothing is followed.
        stopObserving()
        // Muted here, not by the user in some other way.
        restore()
    }

    /// Unmutes microphones that were muted for a call, also one that a crash ended.
    public func restore() {
        // Muted here.
        guard settings[Self.isMutedForCall] else { return }
        // On.
        muter.unmute()
        // Done.
        settings[Self.isMutedForCall] = false
    }

    /// Follows every microphone there is now.
    private func observe() {
        // Coming and going.
        observations = [
            audio.observe(.devices) { [weak self] in
                // Gone since.
                guard let self else { return }
                // The new ones too.
                stopObserving()
                // Again.
                observe()
                // As it is.
                onChange?(isMuted)
            }
        ]
        // Each one's switch or level.
        for device in muter.inputs {
            // Both.
            for change in [AudioHardwareChange.mute(device.id, .input), .volume(device.id, .input)] {
                // Told.
                observations.append(
                    audio.observe(change) { [weak self] in
                        // Gone since.
                        guard let self else { return }
                        // As it is.
                        onChange?(isMuted)
                    })
            }
        }
    }

    /// Stops following them.
    private func stopObserving() {
        // Each one.
        for observation in observations { observation.cancel() }
        // Forgotten.
        observations = []
    }
}
