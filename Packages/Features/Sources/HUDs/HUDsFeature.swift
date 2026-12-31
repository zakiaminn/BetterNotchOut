// AppKit provides NSSound.
import AppKit
// CoreAudio provides AudioObjectID.
import CoreAudio
// CoreGraphics provides the display list.
import CoreGraphics
// NotchKit provides the feature protocol, the shared tap and popups.
import NotchKit
// SystemBridge provides the audio, display and keyboard bridges.
import SystemBridge
// os provides the lock shared with the tap's thread.
import os

/// Plays the volume feedback sound.
@MainActor
protocol HUDSoundPlaying: AnyObject {
    /// Plays it once.
    func play()
}

/// The sound macOS plays when the volume changes, if "Play feedback" is on.
@MainActor
final class SystemFeedbackSound: HUDSoundPlaying {
    /// Where macOS keeps it.
    static let path = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"
    /// The sound, loaded on first use.
    private lazy var sound: NSSound? = NSSound(contentsOfFile: Self.path, byReference: true)

    /// Plays it from the start.
    func play() {
        // Restart if it's still playing from the last press.
        sound?.stop()
        // Play.
        sound?.play()
    }
}

/// Replaces the macOS volume, brightness and keyboard backlight overlays with a popup on the
/// island (AUD-01 to AUD-03), and shows Caps Lock turning on or off (AUD-04).
///
/// The keys are swallowed through the shared event tap and handled here, so the system overlay
/// never shows. A key is swallowed only while this feature can do its job (the output's volume can
/// change, the display's brightness can, a backlit keyboard exists) and an island would show the
/// new level; otherwise it passes through and macOS handles it as usual. When the feature stops or
/// the app quits, the subscription goes and the system overlay is back: nothing about macOS is changed.
@MainActor
final class HUDsFeature: Feature {
    /// Stable key; also names its settings (`huds.*`).
    static let id: FeatureID = "huds"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Swallowing keys needs an active tap, which needs Accessibility.
    static var requiredPermissions: Set<Permission> {
        // Accessibility only (it also lets the tap see Caps Lock).
        [.accessibility]
    }
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "HUDs", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Show volume, brightness and keyboard backlight on the notch instead of the macOS overlay.",
            bundle: .texts)
    }
    /// The virtual key code of Caps Lock (kVK_CapsLock).
    nonisolated static let capsLockKeyCode: Int64 = 57

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The shared event tap (a detached one in tests).
    private let tapCenter: EventTapCenter
    /// The audio devices.
    private let audio: any AudioHardware
    /// Display brightness.
    private let display: any DisplayBrightnessControlling
    /// Keyboard backlight.
    private let backlight: any KeyboardBacklightControlling
    /// Whether a Focus is on.
    private let focus: SystemFocus
    /// The feedback sound.
    private let sound: any HUDSoundPlaying
    /// Which display the brightness keys change.
    private let displayID: @MainActor () -> CGDirectDisplayID
    /// The keys to swallow, read on the tap's thread.
    private let policy = OSAllocatedUnfairLock(initialState: HUDKeyPolicy())
    /// Whether the display's brightness can change (checked at start).
    private var brightnessReady = false
    /// The backlit keyboard, if any (found at start).
    private var keyboard: UInt64?
    /// The keyboard level before the toggle key turned it off.
    private var backlightBeforeOff: Float = 0.5
    /// The special-key subscription, while any key is swallowed.
    private var keyToken: ResourceLedger.Token?
    /// The Caps Lock subscription, while shown.
    private var capsToken: ResourceLedger.Token?
    /// Watches the output device's volume being adjustable.
    private var outputObservation: AudioObservation?
    /// Brightness and backlight changes, one after another so fast presses don't race.
    private var levelTask: Task<Void, Never>?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real tap, hardware and sound.
        self.init(
            context: context, tapCenter: .shared, audio: CoreAudioHardware(), display: DisplayBrightnessBridge.shared,
            backlight: KeyboardBacklightBridge.shared, focus: .shared, sound: SystemFeedbackSound(),
            displayID: HUDsFeature.builtInDisplay)
    }

    /// Creates the feature with its collaborators (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - tapCenter: The event tap.
    ///   - audio: The audio devices.
    ///   - display: Display brightness.
    ///   - backlight: Keyboard backlight.
    ///   - focus: Whether a Focus is on.
    ///   - sound: The feedback sound.
    ///   - displayID: Which display the brightness keys change.
    init(
        context: FeatureContext, tapCenter: EventTapCenter, audio: any AudioHardware,
        display: any DisplayBrightnessControlling, backlight: any KeyboardBacklightControlling, focus: SystemFocus,
        sound: any HUDSoundPlaying, displayID: @escaping @MainActor () -> CGDirectDisplayID
    ) {
        // Keep each collaborator.
        self.context = context
        // The tap.
        self.tapCenter = tapCenter
        // Audio.
        self.audio = audio
        // Display.
        self.display = display
        // Backlight.
        self.backlight = backlight
        // Focus.
        self.focus = focus
        // Sound.
        self.sound = sound
        // Display choice.
        self.displayID = displayID
    }

    /// Checks what can be controlled, then swallows the keys it can handle.
    func start() async throws {
        // Brightness works when the bridge loads and the display supports it.
        let target = displayID()
        // The bridge loads.
        let bridgeReady = await display.availability().isAvailable
        // And the display supports it.
        brightnessReady = bridgeReady ? await display.canChange(target) : false
        // The first backlit keyboard.
        keyboard = await backlight.keyboardIDs().first
        // Follow the default output (a display's speakers can't change volume).
        watchOutput()
        // Each setting that changes what's swallowed.
        for key in [HUDSettings.volume, HUDSettings.brightness, HUDSettings.backlight, HUDSettings.capsLock] {
            // Re-plan on change.
            context.onSettingChange(key) { [weak self] _ in self?.reconcile() }
        }
        // Pending level changes are cancelled on stop.
        context.resources.track(.task) { [weak self] in self?.levelTask?.cancel() }
        // Subscribe.
        reconcile()
        // Note the start.
        context.logger.info(
            "huds started: brightness \(self.brightnessReady), keyboard \(self.keyboard != nil)")
    }

    /// Releases the subscriptions: the keys reach macOS again.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forget the tokens.
        keyToken = nil
        // And Caps Lock's.
        capsToken = nil
        // The observation was released with the ledger.
        outputObservation = nil
        // Nothing swallowed.
        policy.withLock { $0 = HUDKeyPolicy() }
        // Note the stop.
        context.logger.info("huds stopped")
    }

    // MARK: Planning

    /// Works out which keys to swallow and keeps the tap subscriptions in step.
    func reconcile() {
        // The settings.
        let settings = context.settings
        // The default output and whether its volume can change.
        let output = audio.defaultDevice(.output)
        // Only adjustable outputs are handled; the rest pass through to macOS.
        let volumeReady = output.map { audio.canSetVolume(of: $0, .output) } ?? false
        // The new policy.
        let wanted = HUDKeyPolicy(
            volume: settings[HUDSettings.volume] && volumeReady,
            brightness: settings[HUDSettings.brightness] && brightnessReady,
            backlight: settings[HUDSettings.backlight] && keyboard != nil)
        // Share it with the tap's thread.
        policy.withLock { $0 = wanted }
        // Subscribe to special keys while any is swallowed.
        if wanted.swallowsAny, keyToken == nil {
            // Subscribe.
            subscribeKeys()
        } else if !wanted.swallowsAny, let keyToken {
            // Unsubscribe.
            context.resources.release(keyToken)
            // Forget it.
            self.keyToken = nil
        }
        // Caps Lock.
        let wantsCaps = settings[HUDSettings.capsLock]
        // Subscribe or unsubscribe.
        if wantsCaps, capsToken == nil {
            // Subscribe.
            subscribeCapsLock()
        } else if !wantsCaps, let capsToken {
            // Unsubscribe.
            context.resources.release(capsToken)
            // Forget it.
            self.capsToken = nil
        }
    }

    /// Re-plans when the default output changes.
    private func watchOutput() {
        // Follow it.
        let observation = audio.observe(.defaultDevice(.output)) { [weak self] in self?.reconcile() }
        // Keep it.
        outputObservation = observation
        // Released with the feature.
        context.resources.track(.observer) { observation.cancel() }
    }

    /// Subscribes to the special keys, swallowing the ones the policy says while their level would be seen.
    private func subscribeKeys() {
        // The policy, shared with the tap's thread.
        let policy = policy
        // Whether an island would show the level, asked for every press.
        let reach = context.islandReach
        // The keys whose last press was swallowed.
        let held = OSAllocatedUnfairLock(initialState: Set<SystemKeyPress.Key>())
        // Filter system-defined events.
        keyToken = context.listen(to: .systemDefined, mode: .filter, center: tapCenter) { [weak self] event in
            // Not a key we know: let it through.
            guard let press = SystemKeyPress(event) else { return .pass }
            // Ours or macOS's.
            let isOurs = held.withLock { keys in
                // A release goes where its press went, even if the island came or went in between.
                guard press.isDown else { return keys.remove(press.key) != nil }
                // Not one we handle right now, or nobody would see its level.
                guard policy.withLock({ $0.swallows(press.key) }), reach.showsLevels else {
                    // Its release isn't ours either.
                    keys.remove(press.key)
                    // macOS's.
                    return false
                }
                // Its release is ours too.
                keys.insert(press.key)
                // Ours.
                return true
            }
            // macOS takes the others, and shows the level itself.
            guard isOurs else { return .pass }
            // Handle it on the main actor.
            Task { @MainActor [weak self] in self?.handle(press) }
            // The system overlay never sees it.
            return .swallow
        }
    }

    /// Subscribes to modifier changes for Caps Lock.
    private func subscribeCapsLock() {
        // Filter mode (passing everything) so the one Accessibility permission covers it.
        capsToken = context.listen(to: TapEventMask([.flagsChanged]), mode: .filter, center: tapCenter) {
            [weak self] event in
            // Only the Caps Lock key.
            guard event.keyCode == HUDsFeature.capsLockKeyCode else { return .pass }
            // On or off now.
            let isOn = event.flags.contains(.maskAlphaShift)
            // Show it on the main actor.
            Task { @MainActor [weak self] in self?.showCapsLock(isOn) }
            // Never swallowed.
            return .pass
        }
    }

    // MARK: Handling

    /// Handles a swallowed key press.
    /// - Parameter press: The press.
    func handle(_ press: SystemKeyPress) {
        // Releases do nothing (macOS acts on presses and repeats).
        guard press.isDown else { return }
        // Pick by key.
        switch press.key {
        // Louder or quieter.
        case .volumeUp, .volumeDown:
            changeVolume(up: press.key == .volumeUp, fine: press.wantsFineSteps, isRepeat: press.isRepeat)
        // Mute on or off (not on repeats, or holding it would flicker).
        case .mute: if !press.isRepeat { toggleMute() }
        // Display brightness.
        case .brightnessUp, .brightnessDown:
            // In order with earlier presses.
            enqueueLevelChange { [weak self] in
                await self?.changeBrightness(up: press.key == .brightnessUp, fine: press.wantsFineSteps)
            }
        // Keyboard backlight.
        case .backlightUp, .backlightDown, .backlightToggle:
            // In order with earlier presses.
            enqueueLevelChange { [weak self] in await self?.changeBacklight(press.key, fine: press.wantsFineSteps) }
        }
    }

    /// Runs a brightness or backlight change after the ones before it.
    /// - Parameter change: The change.
    private func enqueueLevelChange(_ change: @escaping @MainActor () async -> Void) {
        // The one before.
        let previous = levelTask
        // Chain after it.
        levelTask = Task { @MainActor in
            // Wait for the earlier change.
            await previous?.value
            // Then this one.
            await change()
        }
    }

    /// Moves the default output's volume one step and shows it.
    /// - Parameters:
    ///   - up: Louder or quieter.
    ///   - fine: Quarter steps.
    ///   - isRepeat: Whether the key is held (no sound on repeats).
    private func changeVolume(up: Bool, fine: Bool, isRepeat: Bool) {
        // The device.
        guard let output = audio.defaultDevice(.output) else { return }
        // Its level.
        let current = audio.volume(of: output, .output) ?? 0
        // Louder unmutes, like macOS.
        if up, audio.isMuted(output, .output) == true { audio.setMuted(false, output, .output) }
        // One step.
        let level = HUDLevels.step(from: current, up: up, fine: fine)
        // Set it.
        audio.setVolume(level, of: output, .output)
        // Show it.
        showVolume(output)
        // The feedback sound on a fresh press.
        if !isRepeat { playFeedback() }
    }

    /// Mutes or unmutes the default output and shows it.
    private func toggleMute() {
        // The device.
        guard let output = audio.defaultDevice(.output) else { return }
        // Devices with a mute flip it.
        if let muted = audio.isMuted(output, .output) {
            // Flip.
            audio.setMuted(!muted, output, .output)
        } else if (audio.volume(of: output, .output) ?? 0) > 0 {
            // No mute: silence by volume instead.
            audio.setVolume(0, of: output, .output)
        }
        // Show it.
        showVolume(output)
    }

    /// Shows a device's volume.
    /// - Parameter output: The device.
    private func showVolume(_ output: AudioObjectID) {
        // Its level.
        let level = audio.volume(of: output, .output) ?? 0
        // Muted or not.
        let muted = audio.isMuted(output, .output) ?? false
        // The popup.
        showLevel(
            symbol: HUDLevels.volumeSymbol(level: level, muted: muted),
            title: HUDLevels.volumeTitle(level: level, muted: muted), level: level, dimmed: muted)
    }

    /// Moves the display's brightness one step and shows it.
    /// - Parameters:
    ///   - up: Brighter or dimmer.
    ///   - fine: Quarter steps.
    private func changeBrightness(up: Bool, fine: Bool) async {
        // The display.
        let target = displayID()
        // Its level.
        guard let current = await display.brightness(of: target) else { return }
        // One step.
        let level = HUDLevels.step(from: current, up: up, fine: fine)
        // Set it.
        await display.setBrightness(level, of: target)
        // Show it.
        showLevel(
            symbol: HUDLevels.brightnessSymbol(level: level), title: HUDLevels.brightnessTitle(level: level),
            level: level, dimmed: false)
    }

    /// Moves or toggles the keyboard backlight and shows it.
    /// - Parameters:
    ///   - key: Up, down or toggle.
    ///   - fine: Quarter steps.
    private func changeBacklight(_ key: SystemKeyPress.Key, fine: Bool) async {
        // The keyboard.
        guard let keyboard, let current = await backlight.brightness(of: keyboard) else { return }
        // The new level.
        let level: Float
        // Pick by key.
        switch key {
        // Toggle: off, or back to where it was.
        case .backlightToggle:
            // Remember a lit level before turning it off.
            if current > 0 { backlightBeforeOff = current }
            // Off, or the remembered level.
            level = current > 0 ? 0 : backlightBeforeOff
        // One step.
        default: level = HUDLevels.step(from: current, up: key == .backlightUp, fine: fine)
        }
        // Set it.
        await backlight.setBrightness(level, of: keyboard)
        // Show it.
        showLevel(
            symbol: HUDLevels.backlightSymbol(level: level), title: HUDLevels.backlightTitle(level: level),
            level: level, dimmed: level <= 0)
    }

    /// Shows a level popup that updates in place while keys keep coming.
    /// - Parameters:
    ///   - symbol: The icon.
    ///   - title: What VoiceOver reads.
    ///   - level: From 0 to 1.
    ///   - dimmed: Draw the bar dimmed.
    private func showLevel(symbol: String, title: String, level: Float, dimmed: Bool) {
        // Segments or a smooth bar.
        let style = HUDStyle(rawValue: context.settings[HUDSettings.style]) ?? .steps
        // The popup. It also comes out over a full-screen app: the key was swallowed, so nobody else shows the level.
        context.showPopup(
            IslandPopup(
                systemImage: symbol, title: title, duration: HUDLevels.duration, level: Double(level),
                steps: style.segments, group: HUDLevels.group, isDimmed: dimmed, showsOverFullScreen: true))
    }

    /// Shows Caps Lock turning on or off.
    /// - Parameter isOn: Its new state.
    private func showCapsLock(_ isOn: Bool) {
        // The popup.
        context.showPopup(
            IslandPopup(
                systemImage: isOn ? "capslock.fill" : "capslock",
                title: isOn
                    ? String(localized: "Caps Lock on", bundle: .texts)
                    : String(localized: "Caps Lock off", bundle: .texts),
                duration: HUDLevels.duration, group: "huds.capsLock"))
    }

    /// Plays the feedback sound unless it's off or a Focus wants quiet.
    private func playFeedback() {
        // Off in settings.
        guard context.settings[HUDSettings.sounds] else { return }
        // Quiet during a Focus, when asked.
        guard !(context.settings[HUDSettings.quietInFocus] && focus.wantsQuiet) else { return }
        // Play.
        sound.play()
    }

    /// The built-in display, or the main one when there's none.
    static func builtInDisplay() -> CGDirectDisplayID {
        // Room for a few displays.
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        // How many there are.
        var count: UInt32 = 0
        // The online displays.
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else {
            return CGMainDisplayID()
        }
        // The first built-in one, else the main one.
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }
}
