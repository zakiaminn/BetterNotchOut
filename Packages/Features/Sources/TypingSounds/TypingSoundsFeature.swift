// AppKit provides NSWorkspace, for the app in front.
import AppKit
// CoreGraphics provides CGEventType.
import CoreGraphics
// NotchKit provides the Feature protocol, settings and the shared event tap.
import NotchKit

/// Typing Sounds' settings (TIME-12). Keys start with `typingSounds.`.
enum TypingSoundsSettings {
    /// The sound preset.
    static let preset = SettingKey<KeySoundPreset>("typingSounds.preset", default: .tactile)
    /// The volume, 0 to 1.
    static let volume = SettingKey<Double>("typingSounds.volume", default: 0.4)
    /// The path of the user's own sound, used by the custom preset.
    static let customFile = SettingKey<String>("typingSounds.customFile", default: "")
    /// Apps that get sounds (bundle IDs); empty means every app.
    static let apps = SettingKey<[String]>("typingSounds.apps", default: [])
    /// Stay quiet while another app plays audio.
    static let pauseForAudio = SettingKey<Bool>("typingSounds.pauseForAudio", default: true)
}

/// Key clicks as you type (TIME-12): eight synthesized presets or your own file, a volume, an
/// allow list of apps, quiet while other audio plays, and always silent in password fields.
///
/// Key presses come from the shared, listen-only event tap; only the key code and whether it
/// repeats are used, never which character was typed.
@MainActor
final class TypingSoundsFeature: Feature {
    /// Stable key; also names its settings (`typingSounds.*`).
    static let id: FeatureID = "typingSounds"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// Reading key presses needs Input Monitoring.
    static var requiredPermissions: Set<Permission> {
        // The listen-only tap needs it.
        [.inputMonitoring]
    }
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Typing Sounds", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Key clicks as you type, always silent in password fields.", bundle: .texts)
    }
    /// Only key presses (releases make no sound).
    static let keyPresses = TapEventMask([.keyDown])

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Plays the clicks.
    let player: any KeyClicking
    /// Decides which presses click.
    private(set) var gate = TypingSoundGate()
    /// Says when a password field has focus.
    private let secureInput: any SecureInputChecking
    /// Says when another app plays audio.
    private let audio: any AudioActivityChecking
    /// The event tap to listen to.
    private let tapCenter: EventTapCenter
    /// The bundle ID of the app in front.
    private let frontApp: @MainActor () -> String?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real system checks and the shared tap.
        self.init(
            context: context, player: KeySoundPlayer(), secureInput: SystemSecureInput(), audio: CoreAudioActivity(),
            tapCenter: .shared, frontApp: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier })
    }

    /// Creates the feature with its player and checks (tests pass their own).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - player: Plays the clicks.
    ///   - secureInput: Says when a password field has focus.
    ///   - audio: Says when another app plays audio.
    ///   - tapCenter: The event tap to listen to.
    ///   - frontApp: The bundle ID of the app in front.
    init(
        context: FeatureContext, player: any KeyClicking, secureInput: any SecureInputChecking,
        audio: any AudioActivityChecking, tapCenter: EventTapCenter, frontApp: @escaping @MainActor () -> String?
    ) {
        // Keep the context.
        self.context = context
        // Keep the player.
        self.player = player
        // Keep the checks.
        self.secureInput = secureInput
        // The audio check.
        self.audio = audio
        // The tap.
        self.tapCenter = tapCenter
        // The front app.
        self.frontApp = frontApp
    }

    /// Applies the settings and listens to key presses.
    func start() async throws {
        // Current settings.
        applySettings()
        // Each setting change applies at once.
        context.onSettingChange(TypingSoundsSettings.preset) { [weak self] _ in self?.applySettings() }
        // The volume.
        context.onSettingChange(TypingSoundsSettings.volume) { [weak self] _ in self?.applySettings() }
        // The custom file.
        context.onSettingChange(TypingSoundsSettings.customFile) { [weak self] _ in self?.applySettings() }
        // The allow list.
        context.onSettingChange(TypingSoundsSettings.apps) { [weak self] _ in self?.applySettings() }
        // The audio pause.
        context.onSettingChange(TypingSoundsSettings.pauseForAudio) { [weak self] _ in self?.applySettings() }
        // Key presses from the shared, listen-only tap.
        context.listen(to: Self.keyPresses, center: tapCenter) { [weak self] event in
            // Only the key code and repeat flag leave the tap thread, never characters.
            let keyCode = event.keyCode
            // Whether it auto-repeats.
            let isRepeat = event.isRepeat
            // Decide and play on the main actor.
            Task { @MainActor in self?.keyPressed(keyCode: keyCode, isRepeat: isRepeat) }
            // Listening never changes the event.
            return .pass
        }
        // Note the start.
        context.logger.info("typing sounds feature started")
    }

    /// Silences the player and releases the tap and observers.
    func stop() async {
        // Release the audio engine.
        player.tearDown()
        // Tap and settings observers.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("typing sounds feature stopped")
    }

    /// Plays a click for a key press when the gate allows it.
    /// - Parameters:
    ///   - keyCode: The key's virtual key code.
    ///   - isRepeat: Whether the key auto-repeats.
    func keyPressed(keyCode: Int64, isRepeat: Bool) {
        // The cheap facts first.
        var facts = KeyPressFacts(isRepeat: isRepeat, secureInput: secureInput.isSecureInputOn)
        // A held key or a password field is silent whatever else holds: skip the other checks.
        guard !facts.isRepeat && !facts.secureInput else { return }
        // The front app matters only with an allow list.
        if !gate.allowList.isEmpty { facts.frontApp = frontApp() }
        // Other audio matters only when pausing for it.
        if gate.pausesForOtherAudio { facts.otherAudioPlaying = audio.otherAppIsPlaying() }
        // The full decision.
        guard gate.shouldPlay(facts) else { return }
        // Click.
        player.play(KeyKind(keyCode: keyCode))
    }

    /// Reads the settings into the gate and player.
    private func applySettings() {
        // The settings store.
        let settings = context.settings
        // The allow list.
        gate.allowList = Set(settings[TypingSoundsSettings.apps])
        // The audio pause.
        gate.pausesForOtherAudio = settings[TypingSoundsSettings.pauseForAudio]
        // The volume.
        player.volume = settings[TypingSoundsSettings.volume]
        // The custom file, if set.
        let path = settings[TypingSoundsSettings.customFile]
        // A path becomes a file URL.
        player.customFile = path.isEmpty ? nil : URL(fileURLWithPath: path)
        // The preset.
        player.preset = settings[TypingSoundsSettings.preset]
    }
}
