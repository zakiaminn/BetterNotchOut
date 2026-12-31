import AppKit
import CoreAudio
import NotchKit
import SystemBridge
import os

/// What an edge controls.
enum EdgeAction: String, CaseIterable, Sendable {
    /// Nothing.
    case none
    /// The output volume.
    case volume
    /// The built-in display's brightness.
    case brightness
    /// The keyboard backlight.
    case backlight
}

/// The edge sliders' settings.
enum EdgeSlidersSettings {
    /// What the left edge controls.
    static let left = SettingKey<String>("edgeSliders.left", default: EdgeAction.brightness.rawValue)
    /// What the right edge controls.
    static let right = SettingKey<String>("edgeSliders.right", default: EdgeAction.volume.rawValue)
    /// What the far edge controls.
    static let top = SettingKey<String>("edgeSliders.top", default: EdgeAction.none.rawValue)
    /// What the near edge controls.
    static let bottom = SettingKey<String>("edgeSliders.bottom", default: EdgeAction.none.rawValue)

    /// The setting for an edge.
    /// - Parameter edge: The edge.
    static func key(for edge: TrackpadEdge) -> SettingKey<String> {
        // By edge.
        switch edge {
        // Left.
        case .left: left
        // Right.
        case .right: right
        // Far.
        case .top: top
        // Near.
        case .bottom: bottom
        }
    }

    /// How much one step changes a level.
    static let stepSize: Float = 0.04
}

/// What the edge sliders need from the outside world.
struct EdgeSlidersEnvironment {
    /// The trackpad's fingers.
    var touches: any TouchSourcing
    /// The output volume.
    var audio: any AudioHardware
    /// Display brightness.
    var display: any DisplayBrightnessControlling
    /// The keyboard backlight.
    var backlight: any KeyboardBacklightControlling
    /// The display whose brightness changes.
    var displayID: @MainActor () -> CGDirectDisplayID

    /// The real world.
    @MainActor static var live: EdgeSlidersEnvironment {
        // Each piece.
        EdgeSlidersEnvironment(
            touches: MultitouchBridge.shared, audio: CoreAudioHardware(), display: DisplayBrightnessBridge.shared,
            backlight: KeyboardBacklightBridge.shared, displayID: { EdgeSlidersFeature.builtInDisplay() })
    }
}

/// One finger along a trackpad edge changes the volume, brightness or keyboard backlight (PRES-06).
@MainActor
final class EdgeSlidersFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "edgeSliders"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Trackpad Edge Sliders", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Slide one finger along a trackpad edge to change volume, brightness or the backlight.",
            bundle: .texts)
    }

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: EdgeSlidersEnvironment
    /// The recognizer, shared with the touch thread.
    private let recognizer = OSAllocatedUnfairLock(initialState: EdgeRecognizer(edges: []))
    /// Level changes, run one after another so quick steps never race.
    private var work: Task<Void, Never>?
    /// Whether the trackpad is being read.
    private(set) var isListening = false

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
    init(context: FeatureContext, environment: EdgeSlidersEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Starts reading the trackpad when an edge has something to control.
    func start() async throws {
        // Each edge's setting.
        for edge in TrackpadEdge.allCases {
            // Changes apply at once.
            context.onSettingChange(EdgeSlidersSettings.key(for: edge)) { [weak self] _ in
                // Re-applied.
                Task { await self?.update() }
            }
        }
        // Applied now.
        await update()
        // Note it.
        context.logger.info("edge sliders started")
    }

    /// Stops reading the trackpad.
    func stop() async {
        // Stopped.
        await environment.touches.stop()
        // Not listening.
        isListening = false
        // Pending changes finish.
        await work?.value
        // Observers.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("edge sliders stopped")
    }

    /// The edges with something to control.
    var activeEdges: Set<TrackpadEdge> {
        // Each edge whose action isn't none.
        Set(TrackpadEdge.allCases.filter { action(for: $0) != .none })
    }

    /// What an edge controls.
    /// - Parameter edge: The edge.
    func action(for edge: TrackpadEdge) -> EdgeAction {
        // From settings.
        EdgeAction(rawValue: context.settings.value(EdgeSlidersSettings.key(for: edge))) ?? .none
    }

    /// Reads the trackpad only while an edge is in use.
    func update() async {
        // The edges.
        let edges = activeEdges
        // Given to the recognizer.
        recognizer.withLock { $0.edges = edges }
        // Nothing to do: the trackpad isn't read at all.
        if edges.isEmpty {
            // Stopped.
            if isListening { await environment.touches.stop() }
            // Not listening.
            isListening = false
            // Done.
            return
        }
        // Already reading.
        guard !isListening else { return }
        // The recognizer, for the touch thread.
        let recognizer = recognizer
        // Started.
        isListening = await environment.touches.start { [weak self] touches in
            // Recognized on the touch thread.
            guard let steps = recognizer.withLock({ $0.feed(touches) }) else { return }
            // Applied on the main actor.
            Task { @MainActor [weak self] in self?.apply(steps) }
        }
        // No trackpad, or the bridge is off.
        if !isListening { context.logger.info("edge sliders found no built-in trackpad") }
    }

    /// Applies steps along an edge.
    /// - Parameter steps: The steps.
    func apply(_ steps: EdgeSteps) {
        // The change.
        let delta = Float(steps.count) * EdgeSlidersSettings.stepSize
        // By action.
        switch action(for: steps.edge) {
        // Nothing.
        case .none: return
        // Volume, right away (audio is read and set here).
        case .volume: changeVolume(by: delta)
        // Brightness, in order.
        case .brightness: enqueue { [weak self] in await self?.changeBrightness(by: delta) }
        // Backlight, in order.
        case .backlight: enqueue { [weak self] in await self?.changeBacklight(by: delta) }
        }
    }

    /// Runs a change after the ones before it.
    /// - Parameter change: The change.
    private func enqueue(_ change: @escaping @MainActor () async -> Void) {
        // The previous one.
        let previous = work
        // Chained.
        work = Task {
            // After it.
            await previous?.value
            // This one.
            await change()
        }
    }

    /// Changes the output volume and shows it.
    /// - Parameter delta: The change.
    private func changeVolume(by delta: Float) {
        // The audio.
        let audio = environment.audio
        // The device.
        guard let output = audio.defaultDevice(.output), audio.canSetVolume(of: output, .output) else { return }
        // Louder unmutes, like the volume keys.
        if delta > 0, audio.isMuted(output, .output) == true { audio.setMuted(false, output, .output) }
        // The new level.
        let level = Self.clamp((audio.volume(of: output, .output) ?? 0) + delta)
        // Set.
        audio.setVolume(level, of: output, .output)
        // Shown.
        show(
            symbol: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
            title: String(localized: "Volume", bundle: .texts), level: level)
    }

    /// Changes the display's brightness and shows it.
    /// - Parameter delta: The change.
    private func changeBrightness(by delta: Float) async {
        // The display.
        let display = environment.displayID()
        // Its level.
        guard let current = await environment.display.brightness(of: display) else { return }
        // The new level.
        let level = Self.clamp(current + delta)
        // Set.
        await environment.display.setBrightness(level, of: display)
        // Shown.
        show(symbol: "sun.max.fill", title: String(localized: "Brightness", bundle: .texts), level: level)
    }

    /// Changes the keyboard backlight and shows it.
    /// - Parameter delta: The change.
    private func changeBacklight(by delta: Float) async {
        // The keyboard.
        guard let keyboard = await environment.backlight.keyboardIDs().first else { return }
        // Its level.
        guard let current = await environment.backlight.brightness(of: keyboard) else { return }
        // The new level.
        let level = Self.clamp(current + delta)
        // Set.
        await environment.backlight.setBrightness(level, of: keyboard)
        // Shown.
        show(symbol: "light.max", title: String(localized: "Keyboard Brightness", bundle: .texts), level: level)
    }

    /// Shows a level popup that updates in place while the finger keeps sliding.
    /// - Parameters:
    ///   - symbol: The icon.
    ///   - title: What VoiceOver reads.
    ///   - level: From 0 to 1.
    private func show(symbol: String, title: String, level: Float) {
        // The popup.
        context.showPopup(
            IslandPopup(systemImage: symbol, title: title, duration: 1.5, level: Double(level), group: "edgeSliders"))
    }

    /// A level kept between 0 and 1.
    /// - Parameter value: The level.
    static func clamp(_ value: Float) -> Float {
        // Within range.
        min(1, max(0, value))
    }

    /// The built-in display, or the main one.
    static func builtInDisplay() -> CGDirectDisplayID {
        // Each screen's display.
        let displays = NSScreen.screens.compactMap {
            $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        }
        // The built-in one, or the main one.
        return displays.first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }
}
