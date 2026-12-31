import AppKit
import NotchKit
import NotchUI
import SwiftUI
import SystemBridge

/// The cursor effects' settings.
enum CursorEffectsSettings {
    /// Rings where you click.
    static let ripples = SettingKey<Bool>("cursorEffects.ripples", default: true)
    /// A soft circle around the pointer.
    static let halo = SettingKey<Bool>("cursorEffects.halo", default: true)
    /// A fading line behind the pointer.
    static let trail = SettingKey<Bool>("cursorEffects.trail", default: false)
    /// Dim everything but the pointer while ⌃⌥ is held.
    static let spotlight = SettingKey<Bool>("cursorEffects.spotlight", default: true)
    /// "yellow", "red", "blue" or "green".
    static let color = SettingKey<String>("cursorEffects.color", default: "yellow")
    /// The pointer's size while the effects are on (1 leaves it alone).
    static let pointerScale = SettingKey<Double>("cursorEffects.pointerScale", default: 1)
    /// Hide the pointer when it hasn't moved for a while.
    static let hideWhenIdle = SettingKey<Bool>("cursorEffects.hideWhenIdle", default: false)
    /// Seconds before an idle pointer hides.
    static let idleSeconds = SettingKey<Double>("cursorEffects.idleSeconds", default: 3)
}

/// The colors on offer.
enum CursorColor {
    /// The color for a setting value.
    /// - Parameter name: The setting value.
    static func color(_ name: String) -> Color {
        // By name.
        switch name {
        // Red.
        case "red": Color(red: 1, green: 0.27, blue: 0.23)
        // Blue.
        case "blue": Color(red: 0.2, green: 0.55, blue: 1)
        // Green.
        case "green": Color(red: 0.2, green: 0.84, blue: 0.4)
        // Yellow.
        default: Color(red: 1, green: 0.8, blue: 0.1)
        }
    }
}

/// Whether the effects are on, for the header button.
@MainActor
@Observable
final class CursorEffectsModel {
    /// On or off.
    var isOn = false
}

/// What the cursor effects need from the outside world.
struct CursorEffectsEnvironment {
    /// The event tap.
    var tapCenter: EventTapCenter
    /// The pointer's size and visibility.
    var pointer: any PointerControlling
    /// Frames for the overlay, paced by the given view's display when there is one.
    var makeFrames: @MainActor (NSView?) -> (any FrameSource)?
    /// The modifier keys held right now.
    var modifiers: @MainActor () -> NSEvent.ModifierFlags
    /// Whether to put real windows on screen (tests don't).
    var showsWindows: Bool

    /// The real world.
    @MainActor static var live: CursorEffectsEnvironment {
        // Each piece.
        CursorEffectsEnvironment(
            tapCenter: .shared, pointer: CursorBridge.shared,
            makeFrames: { view in view.map { DisplayLinkFrameSource(view: $0) } }, modifiers: { NSEvent.modifierFlags },
            showsWindows: true)
    }
}

/// Click ripples, a halo, a trail and a ⌃⌥ spotlight for presentations, plus a bigger pointer and
/// hiding it when idle (PRES-04). Everything runs only while the effects are on.
@MainActor
final class CursorEffectsFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "cursorEffects"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Cursor Effects", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Click ripples, a halo, a trail and a spotlight to show where you're pointing.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("cursorEffects.toggle")
    /// Turns the effects on or off.
    static let toggleShortcut = FeatureShortcut(id, "toggleCursorEffects")
    /// How long after the last movement frames stop.
    static let settleTime: TimeInterval = 0.25

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: CursorEffectsEnvironment
    /// On or off.
    let model = CursorEffectsModel()
    /// What the overlays draw.
    let scene = CursorScene()
    /// Events from the tap's thread.
    let inbox = PointerInbox()
    /// The tap subscription, while on.
    private var tapToken: ResourceLedger.Token?
    /// One overlay per screen, while on.
    private var panels: [CursorOverlayPanel] = []
    /// The frames, while on.
    private var frames: (any FrameSource)?
    /// Whether frames are running.
    private(set) var isLooping = false
    /// When the pointer last moved.
    private var lastMove: TimeInterval = 0
    /// The pointer's size before the effects changed it.
    private var originalScale: Double?
    /// Whether the effects hid the pointer.
    private(set) var pointerHidden = false
    /// Hides the pointer after a pause.
    private var idleTask: Task<Void, Never>?
    /// Pointer changes, run one after another.
    private var pointerWork: Task<Void, Never>?
    /// Watches for screens being added or removed.
    private var screenToken: ResourceLedger.Token?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // The live environment.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: CursorEffectsEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Adds the header button and the shortcut; the effects start off.
    func start() async throws {
        // On or off from the header.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "cursorEffects.toggle", title: String(localized: "Cursor Effects", bundle: .texts),
                systemImage: "cursorarrow.rays", activeSystemImage: "cursorarrow.motionlines",
                isActive: { [model] _ in model.isOn }
            ) { [weak self] _ in self?.toggle() })
        // The shortcut.
        context.onShortcut(Self.toggleShortcut) { [weak self] in self?.toggle() }
        // A new size applies at once.
        context.onSettingChange(CursorEffectsSettings.pointerScale) { [weak self] _ in self?.applyScale() }
        // Turning idle hiding off shows the pointer.
        context.onSettingChange(CursorEffectsSettings.hideWhenIdle) { [weak self] on in if !on { self?.showPointer() } }
        // Colors and toggles redraw the overlays.
        for key in [CursorEffectsSettings.halo, CursorEffectsSettings.ripples, CursorEffectsSettings.trail] {
            // Restyled.
            context.onSettingChange(key) { [weak self] _ in self?.restyle() }
        }
        // The color.
        context.onSettingChange(CursorEffectsSettings.color) { [weak self] _ in self?.restyle() }
        // Note it.
        context.logger.info("cursor effects ready")
    }

    /// Turns the effects off, puts the pointer back and releases everything.
    func stop() async {
        // Off.
        turnOff()
        // The pointer's size and visibility restored before the feature goes.
        await pointerWork?.value
        // Button, shortcut and observers.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("cursor effects stopped")
    }

    /// Turns the effects on or off.
    func toggle() {
        // Flip.
        model.isOn ? turnOff() : turnOn()
    }

    /// Starts listening to the pointer and puts the overlays up.
    func turnOn() {
        // Not twice.
        guard !model.isOn else { return }
        // On.
        model.isOn = true
        // Nothing stale.
        inbox.reset()
        // The inbox, for the tap's thread.
        let inbox = inbox
        // Pointer movement and clicks only (no keys, so no permission is needed).
        tapToken = context.listen(to: TapEventMask.movement.union(.clicks), center: environment.tapCenter) {
            [weak self] event in
            // Collected; the main actor is woken once per burst.
            if inbox.record(event) {
                // Frames start.
                Task { @MainActor [weak self] in self?.startFrames() }
            }
            // Never changed.
            return .pass
        }
        // The overlays.
        buildPanels()
        // Screens coming and going rebuild them.
        if environment.showsWindows {
            // Watched until off.
            screenToken = context.resources.observe(NSApplication.didChangeScreenParametersNotification) {
                [weak self] in
                // Rebuilt.
                self?.buildPanels()
            }
        }
        // The bigger pointer.
        applyScale()
        // Hidden later if still.
        scheduleIdleHide(after: idleDelay)
    }

    /// Stops listening, takes the overlays down and puts the pointer back.
    func turnOff() {
        // Only when on.
        guard model.isOn else { return }
        // Off.
        model.isOn = false
        // No more events.
        if let tapToken { context.resources.release(tapToken) }
        // Forgotten.
        tapToken = nil
        // No more screen changes.
        if let screenToken { context.resources.release(screenToken) }
        // Forgotten.
        screenToken = nil
        // Frames stop.
        stopFrames()
        // Nothing pending.
        inbox.reset()
        // No idle hiding.
        idleTask?.cancel()
        // The pointer shows.
        showPointer()
        // Its size comes back.
        restoreScale()
        // The overlays go.
        for panel in panels { panel.orderOut(nil) }
        // Forgotten.
        panels = []
        // Nothing drawn.
        scene.forgetPointer()
    }

    /// Starts frames, if not already running.
    func startFrames() {
        // Only while on.
        guard model.isOn, !isLooping else { return }
        // A source, built once per session.
        if frames == nil { frames = environment.makeFrames(panels.first?.contentView) }
        // Running.
        isLooping = true
        // Each refresh.
        frames?.start { [weak self] time in self?.frame(at: time) }
    }

    /// Stops frames.
    private func stopFrames() {
        // Stopped.
        frames?.stop()
        // Not running.
        isLooping = false
    }

    /// One frame: takes the new events, moves the scene on, and stops when everything is still.
    /// - Parameter time: The frame's time.
    func frame(at time: TimeInterval) {
        // What arrived.
        let contents = inbox.drain()
        // The settings.
        let settings = context.settings
        // A movement.
        if let location = contents.location {
            // The scene follows.
            scene.moved(to: location, at: time, keepsTrail: settings.value(CursorEffectsSettings.trail))
            // Remembered.
            lastMove = time
            // A hidden pointer comes back.
            showPointer()
        }
        // Clicks ripple.
        if settings.value(CursorEffectsSettings.ripples) {
            // Each one.
            for click in contents.clicks { scene.clicked(at: click.location, isSecondary: click.isSecondary, at: time) }
        }
        // The spotlight follows ⌃⌥.
        scene.setSpotlight(
            settings.value(CursorEffectsSettings.spotlight)
                && environment.modifiers().isSuperset(of: [.control, .option]))
        // Time moves on.
        scene.advance(to: time)
        // Still settling.
        guard !scene.isAnimating, time - lastMove >= Self.settleTime else { return }
        // Nothing new since the drain: stop until the next event.
        guard inbox.stopIfQuiet() else { return }
        // Stopped.
        stopFrames()
        // Hidden later if still.
        scheduleIdleHide(after: max(0, idleDelay - (time - lastMove)))
    }

    /// Seconds before an idle pointer hides.
    private var idleDelay: TimeInterval {
        // At least a tenth of a second.
        max(0.1, context.settings.value(CursorEffectsSettings.idleSeconds))
    }

    /// Hides the pointer after a delay, if idle hiding is on.
    /// - Parameter delay: Seconds.
    private func scheduleIdleHide(after delay: TimeInterval) {
        // The last one is replaced.
        idleTask?.cancel()
        // Only when wanted.
        guard context.settings.value(CursorEffectsSettings.hideWhenIdle) else { return }
        // Waits, then hides.
        idleTask = Task { [weak self] in
            // The pause.
            try? await Task.sleep(for: .seconds(delay))
            // Still wanted and still idle.
            guard !Task.isCancelled, let self, self.model.isOn, !self.isLooping else { return }
            // Hidden.
            self.hidePointer()
        }
    }

    /// Hides the pointer and its halo.
    private func hidePointer() {
        // Not twice.
        guard !pointerHidden else { return }
        // Hidden.
        pointerHidden = true
        // No halo over nothing.
        scene.forgetPointer()
        // Done in order with other pointer changes.
        enqueue { pointer in await pointer.setHidden(true) }
    }

    /// Shows the pointer if the effects hid it.
    private func showPointer() {
        // Only if hidden.
        guard pointerHidden else { return }
        // Shown.
        pointerHidden = false
        // Done in order.
        enqueue { pointer in await pointer.setHidden(false) }
    }

    /// Applies the size setting.
    private func applyScale() {
        // Only while on.
        guard model.isOn else { return }
        // The wanted multiplier.
        let multiplier = context.settings.value(CursorEffectsSettings.pointerScale)
        // Remembered here so the work can't outlive a later restore.
        enqueue { [weak self] pointer in
            // The size before any change, read once per session.
            let original: Double
            // Already known.
            if let known = await self?.originalScale {
                // Kept.
                original = known
            } else {
                // Read.
                guard let read = await pointer.scale() else { return }
                // Kept.
                original = read
                // Remembered.
                await self?.rememberOriginal(read)
            }
            // Set.
            await pointer.setScale(original * max(1, multiplier))
        }
    }

    /// Remembers the size before the effects changed it.
    /// - Parameter scale: The size.
    private func rememberOriginal(_ scale: Double) {
        // Remembered.
        originalScale = scale
    }

    /// Puts the pointer's size back.
    private func restoreScale() {
        // Only if changed.
        guard let original = originalScale else { return }
        // Forgotten.
        originalScale = nil
        // Restored.
        enqueue { pointer in await pointer.setScale(original) }
    }

    /// Runs pointer work after the work before it, off the main thread.
    /// - Parameter work: The work.
    private func enqueue(_ work: @escaping @Sendable (any PointerControlling) async -> Void) {
        // The previous work.
        let previous = pointerWork
        // The pointer.
        let pointer = environment.pointer
        // Chained.
        pointerWork = Task {
            // After the last.
            await previous?.value
            // This one.
            await work(pointer)
        }
    }

    /// Builds one overlay per screen.
    private func buildPanels() {
        // Old ones go.
        for panel in panels { panel.orderOut(nil) }
        // Forgotten.
        panels = []
        // Only with windows.
        guard environment.showsWindows, model.isOn else { return }
        // The primary screen's height, for flipping coordinates.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        // One per screen.
        panels = NSScreen.screens.map { screen in
            // Built.
            let panel = CursorOverlayPanel(screen: screen, primaryHeight: primaryHeight, scene: scene, style: style)
            // Shown.
            panel.orderFrontRegardless()
            // Kept.
            return panel
        }
        // The frames follow the new main overlay.
        let wasLooping = isLooping
        // Stopped.
        stopFrames()
        // Rebuilt on the next start.
        frames = nil
        // Restarted if they were running.
        if wasLooping { startFrames() }
    }

    /// Redraws the overlays with the current style.
    private func restyle() {
        // Each overlay.
        for panel in panels { panel.apply(style) }
    }

    /// The look, from settings.
    var style: CursorStyle {
        // The store.
        let settings = context.settings
        // Built.
        return CursorStyle(
            color: CursorColor.color(settings.value(CursorEffectsSettings.color)),
            halo: settings.value(CursorEffectsSettings.halo), ripples: settings.value(CursorEffectsSettings.ripples),
            trail: settings.value(CursorEffectsSettings.trail))
    }
}
