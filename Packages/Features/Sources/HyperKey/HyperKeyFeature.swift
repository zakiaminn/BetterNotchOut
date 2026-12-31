// AppKit brings in the notification centers.
import AppKit
// CoreGraphics provides modifier flags.
import CoreGraphics
// NotchKit provides the Feature protocol and context.
import NotchKit
// Observation redraws the Settings page.
import Observation
// SystemBridge remaps Caps Lock and presses Escape.
import SystemBridge

/// The Hyper key's settings (INP-08).
enum HyperKeySettings {
    /// Whether tapping it alone is Escape.
    static let tapIsEscape = SettingKey<Bool>("hyperKey.escape", default: true)
    /// Whether ⇧ is part of it; without it, ⇧ still makes a second set of shortcuts.
    static let includesShift = SettingKey<Bool>("hyperKey.shift", default: true)
}

/// Whether the Hyper key works, for its Settings page.
@MainActor
@Observable
final class HyperKeyStatus {
    /// The running feature's status.
    static let shared = HyperKeyStatus()

    /// What it's doing.
    enum State: Equatable {
        /// Turned off, or waiting for the permission.
        case off
        /// Getting ready.
        case starting
        /// Caps Lock is the Hyper key.
        case on
        /// macOS didn't let the app remap Caps Lock or watch the keyboard.
        case refused
    }

    /// What it's doing now.
    var state = State.off
}

/// What the Hyper key needs from the outside world.
struct HyperKeyEnvironment {
    /// Remaps Caps Lock.
    var remapper: any KeyRemapping
    /// Presses Escape.
    var keys: any KeyTyping
    /// The event tap.
    var tapCenter: EventTapCenter
    /// Whether the tap is running, so Caps Lock is never remapped with nobody listening.
    var isListening: @MainActor () -> Bool
    /// Whether the remapped key is really down.
    var isDown: @Sendable () -> Bool
    /// How long to wait between looks at the tap.
    var pause: Duration
    /// Where it says how it's doing, for the Settings page.
    var status: HyperKeyStatus

    /// The real world.
    @MainActor static var live: HyperKeyEnvironment {
        // The system's tool, real keys and the shared tap.
        HyperKeyEnvironment(
            remapper: KeyRemapBridge.shared, keys: SyntheticKeys.shared, tapCenter: .shared,
            isListening: { EventTapCenter.shared.isInstalled && EventTapCenter.shared.wanted?.filters == true },
            isDown: { CGEventSource.keyState(.hidSystemState, key: CGKeyCode(HyperWatcher.hyperKeyCode)) },
            pause: .milliseconds(50), status: .shared)
    }
}

/// Caps Lock as a fifth modifier: held, it's ⌃⌥⇧⌘ for shortcuts nothing else uses; tapped alone,
/// it's Escape (INP-08).
///
/// Caps Lock is remapped only while the feature can listen for it, and put back when it stops,
/// when the screen locks, when the app quits and when it crashes.
@MainActor
final class HyperKeyFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "hyperKey"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Hyper Key", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Hold Caps Lock for ⌃⌥⇧⌘, tap it for Escape.", bundle: .texts)
    }

    /// The Escape key.
    static let escape = KeyCombination(keyCode: 53, flags: [])

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: HyperKeyEnvironment
    /// Decides on the tap's thread.
    private let watcher: HyperWatcher
    /// Open while Accessibility is granted.
    private var gate: PermissionGate?
    /// The key subscription, while on.
    private var tapToken: ResourceLedger.Token?
    /// Whether the screen is locked: the lock screen needs the real Caps Lock for passwords.
    private var isLocked = false
    /// Turns things on and off, one after another.
    private(set) var work: Task<Void, Never>?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: HyperKeyEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
        // With the keyboard's own answer.
        watcher = HyperWatcher(isDown: environment.isDown)
    }

    /// Remaps Caps Lock once Accessibility is granted.
    func start() async throws {
        // The rules now.
        updateRules()
        // And when they change.
        context.onSettingChange(HyperKeySettings.tapIsEscape) { [weak self] _ in self?.updateRules() }
        // Both.
        context.onSettingChange(HyperKeySettings.includesShift) { [weak self] _ in self?.updateRules() }
        // macOS announces locking to every app.
        context.resources.observe(
            Notification.Name("com.apple.screenIsLocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in self?.lockChanged(true) }
        // And unlocking.
        context.resources.observe(
            Notification.Name("com.apple.screenIsUnlocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in self?.lockChanged(false) }
        // While allowed.
        gate = context.whileGranted(
            [.accessibility],
            begin: { [weak self] in
                // On.
                self?.update(isAllowed: true)
                // Released by hand, after Caps Lock is back.
                return []
            }, end: { [weak self] in self?.update(isAllowed: false) })
        // Noted.
        context.logger.info("hyper key started")
    }

    /// Puts Caps Lock back and stops listening.
    func stop() async {
        // Off.
        update(isAllowed: false)
        // Until Caps Lock is really back.
        await work?.value
        // Closed.
        gate = nil
        // The observers.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("hyper key stopped")
    }

    /// Hands the settings to the tap's thread.
    private func updateRules() {
        // As set.
        let settings = context.settings
        // With or without ⇧.
        let shift: CGEventFlags = settings.value(HyperKeySettings.includesShift) ? .maskShift : []
        // Used from the next key on.
        watcher.setRules(
            HyperRules(
                flags: [.maskControl, .maskAlternate, .maskCommand, shift],
                tapIsEscape: settings.value(HyperKeySettings.tapIsEscape)))
    }

    /// The screen was locked or unlocked.
    /// - Parameter locked: Which.
    func lockChanged(_ locked: Bool) {
        // Kept.
        isLocked = locked
        // Off while locked.
        update(isAllowed: gate?.isOpen ?? false)
    }

    /// Turns the Hyper key on or off.
    /// - Parameter isAllowed: Whether Accessibility is granted.
    private func update(isAllowed: Bool) {
        // Wanted now.
        let isWanted = isAllowed && !isLocked
        // After what's still happening.
        let previous = work
        // In order, so on and off never overlap.
        work = Task { [weak self] in
            // The last change.
            await previous?.value
            // This one.
            if isWanted { await self?.turnOn() } else { await self?.turnOff() }
        }
    }

    /// Starts listening, then remaps Caps Lock.
    private func turnOn() async {
        // Already on.
        guard tapToken == nil else { return }
        // On the way.
        environment.status.state = .starting
        // Nothing held.
        watcher.reset()
        // Used on the tap's thread.
        let watcher = watcher
        // Used for a tap alone.
        let keys = environment.keys
        // Every key, because any of them may need the modifiers.
        tapToken = context.listen(to: .keys, mode: .filter, center: environment.tapCenter) { event in
            // Decided at once.
            let answer = watcher.record(event)
            // Escape, posted from another thread so this one stays quick.
            if answer.isTap { Task { await keys.press(Self.escape) } }
            // Swallowed, changed or passed on.
            return answer.decision
        }
        // The tap needs a moment; two seconds is plenty.
        for _ in 0..<40 where !environment.isListening() { try? await Task.sleep(for: environment.pause) }
        // Only with somebody listening: a remapped key nobody hears would be a dead key.
        guard environment.isListening(), await environment.remapper.begin() else {
            // As before.
            await turnOff()
            // Say so on the Settings page.
            environment.status.state = .refused
            // And in the log.
            return context.logger.error("caps lock couldn't be remapped")
        }
        // Working.
        environment.status.state = .on
    }

    /// Puts Caps Lock back, then stops listening.
    private func turnOff() async {
        // First, so it's never a dead key.
        await environment.remapper.end()
        // Not listening any more.
        if let tapToken { context.resources.release(tapToken) }
        // Gone.
        tapToken = nil
        // Nothing held.
        watcher.reset()
        // Off.
        environment.status.state = .off
    }
}
