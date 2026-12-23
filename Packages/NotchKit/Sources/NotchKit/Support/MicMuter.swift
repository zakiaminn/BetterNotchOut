// SystemBridge provides the audio bridge.
import SystemBridge

/// Mutes and unmutes every input device. Devices with a mute switch use it; devices without one
/// are turned down to zero, and their level is saved so unmuting (even after a relaunch) puts it
/// back.
@MainActor
public struct MicMuter {
    /// Input volumes saved while muting devices that have no mute switch: "uid<TAB>level" lines.
    public static let savedVolumes = SettingKey<[String]>("micMute.savedVolumes", default: [])

    /// The audio devices.
    let audio: any AudioHardware
    /// Where saved levels live.
    let settings: SettingsStore

    /// Creates a muter.
    /// - Parameters:
    ///   - audio: The audio devices.
    ///   - settings: Where saved levels live.
    public init(audio: any AudioHardware, settings: SettingsStore) {
        // Kept.
        self.audio = audio
        // Kept.
        self.settings = settings
    }

    /// Every input device.
    public var inputs: [AudioDevice] {
        // Devices with input channels.
        audio.devices().filter(\.hasInput)
    }

    /// Whether every input is silent (and there is at least one).
    public func isMuted() -> Bool {
        // The inputs.
        let inputs = inputs
        // None: nothing to be muted.
        guard !inputs.isEmpty else { return false }
        // Each one muted, or at zero when it has no mute.
        return inputs.allSatisfy { isSilent($0) }
    }

    /// Whether one input is silent.
    /// - Parameter device: The input.
    public func isSilent(_ device: AudioDevice) -> Bool {
        // Its mute switch, if it has one.
        if let muted = audio.isMuted(device.id, .input) { return muted }
        // Else its level (no level at all can't be silenced, so it counts as silent).
        return (audio.volume(of: device.id, .input) ?? 0) <= 0
    }

    /// Silences every input that isn't yet.
    public func mute() {
        // The saved levels.
        var saved = savedLevels()
        // Each input.
        for device in inputs where !isSilent(device) {
            // A mute switch is used when there is one.
            if audio.isMuted(device.id, .input) != nil {
                // Mute it.
                audio.setMuted(true, device.id, .input)
            } else if audio.canSetVolume(of: device.id, .input), let level = audio.volume(of: device.id, .input) {
                // Remember the level.
                saved[device.uid] = level
                // Turn it down.
                audio.setVolume(0, of: device.id, .input)
            }
        }
        // Keep the levels.
        store(saved)
    }

    /// Unmutes every input, restoring saved levels.
    public func unmute() {
        // The saved levels.
        var saved = savedLevels()
        // Each input.
        for device in inputs {
            // A mute switch.
            if audio.isMuted(device.id, .input) == true {
                // Unmute it.
                audio.setMuted(false, device.id, .input)
            } else if let level = saved[device.uid] {
                // Put its level back.
                audio.setVolume(level, of: device.id, .input)
            }
            // Its level is restored (or no longer needed).
            saved[device.uid] = nil
        }
        // Keep what's left (devices not plugged in now).
        store(saved)
    }

    /// The saved levels by device UID.
    public func savedLevels() -> [String: Float] {
        // Each "uid<TAB>level" line.
        var levels: [String: Float] = [:]
        // Parse them.
        for line in settings[Self.savedVolumes] {
            // Split once.
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            // Malformed lines are skipped.
            guard parts.count == 2, let level = Float(parts[1]) else { continue }
            // Keep it.
            levels[parts[0]] = level
        }
        // Done.
        return levels
    }

    /// Stores the saved levels.
    /// - Parameter levels: Levels by device UID.
    private func store(_ levels: [String: Float]) {
        // Sorted so the stored value doesn't churn.
        settings[Self.savedVolumes] = levels.keys.sorted().compactMap { uid in
            // One line per device.
            levels[uid].map { "\(uid)\t\($0)" }
        }
    }
}
