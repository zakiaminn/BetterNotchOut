import AppKit
import NotchKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The teleprompter's settings.
enum TeleprompterSettings {
    /// Points per second.
    static let speed = SettingKey<Double>("teleprompter.speed", default: 40)
    /// Text size in points.
    static let fontSize = SettingKey<Double>("teleprompter.fontSize", default: 24)
    /// Lines visible at once.
    static let lines = SettingKey<Int>("teleprompter.lines", default: 4)
    /// "narrow", "medium" or "wide".
    static let width = SettingKey<String>("teleprompter.width", default: "medium")
    /// "center" or "leading".
    static let alignment = SettingKey<String>("teleprompter.alignment", default: "center")
    /// Follow the speaker's voice instead of a steady speed.
    static let followVoice = SettingKey<Bool>("teleprompter.followVoice", default: false)

    /// The speeds allowed.
    static let speedRange = 5.0...200.0
}

/// Ready-made looks.
enum TeleprompterPreset: String, CaseIterable, Sendable {
    /// The defaults.
    case comfortable
    /// Quicker scrolling.
    case fastTalker
    /// Big text, fewer lines.
    case largePrint
    /// A thin strip.
    case compact

    /// The name in menus.
    var label: String {
        // Each preset.
        switch self {
        // Comfortable.
        case .comfortable: String(localized: "Comfortable", bundle: .texts)
        // Fast.
        case .fastTalker: String(localized: "Fast Talker", bundle: .texts)
        // Large.
        case .largePrint: String(localized: "Large Print", bundle: .texts)
        // Compact.
        case .compact: String(localized: "Compact", bundle: .texts)
        }
    }

    /// Writes the preset's values into settings.
    /// - Parameter settings: The store.
    @MainActor
    func apply(to settings: SettingsStore) {
        // Speed, size, lines, width.
        let values: (Double, Double, Int, String) =
            switch self {
            // Comfortable.
            case .comfortable: (40, 24, 4, "medium")
            // Fast.
            case .fastTalker: (70, 22, 4, "medium")
            // Large.
            case .largePrint: (30, 34, 3, "wide")
            // Compact.
            case .compact: (40, 17, 2, "narrow")
            }
        // Speed.
        settings.set(values.0, for: TeleprompterSettings.speed)
        // Size.
        settings.set(values.1, for: TeleprompterSettings.fontSize)
        // Lines.
        settings.set(values.2, for: TeleprompterSettings.lines)
        // Width.
        settings.set(values.3, for: TeleprompterSettings.width)
    }
}

/// What the tab shows.
@MainActor
@Observable
final class TeleprompterModel {
    /// The script being edited.
    var scriptText = ""
    /// Whether the strip is on screen.
    var isShowing = false
    /// Whether the voice is being followed.
    var isFollowing = false
    /// The last problem.
    var problem: String?
}

/// What the teleprompter needs from the outside world.
struct TeleprompterEnvironment {
    /// Hears the speaker.
    var voice: any VoiceListening
    /// Where the script is kept.
    var scriptFile: FeatureDataFile<String>
    /// Whether to put real windows on screen (tests don't).
    var showsWindows: Bool

    /// The real world.
    @MainActor static var live: TeleprompterEnvironment {
        // Each piece.
        TeleprompterEnvironment(
            voice: OnDeviceVoiceListener(),
            scriptFile: FeatureDataFile(feature: TeleprompterFeature.id, name: "script.json"),
            showsWindows: true)
    }
}

/// A script in a strip under the camera, scrolling at a steady speed or following your voice, and hidden
/// from screenshots, recordings and screen shares.
@MainActor
final class TeleprompterFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "teleprompter"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Teleprompter", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Your script under the camera, scrolling with you and hidden from screen shares.",
            bundle: .texts)
    }
    /// Shows or hides the strip.
    static let toggleShortcut = FeatureShortcut(id, "toggleTeleprompter")
    /// Plays or pauses.
    static let playShortcut = FeatureShortcut(id, "playPause")
    /// Faster.
    static let fasterShortcut = FeatureShortcut(id, "faster")
    /// Slower.
    static let slowerShortcut = FeatureShortcut(id, "slower")
    /// The tab's identifier.
    static let tabID = "teleprompter"

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: TeleprompterEnvironment
    /// The scrolling.
    let engine = TeleprompterEngine()
    /// What the tab shows.
    let model = TeleprompterModel()
    /// The parsed script.
    private(set) var script = TeleprompterScript("")
    /// Where the voice is in the script.
    private(set) var follower = ScriptFollower(words: [])
    /// The strip's window, while shown.
    private var panel: TeleprompterPanel?
    /// The strip's view.
    private var hosting: NSHostingView<TeleprompterStripView>?
    /// Ticks while the script moves.
    private var clock: Timer?
    /// When the clock last ticked.
    private var lastTick = Date()
    /// Saves the script a moment after typing stops.
    private var saveTask: Task<Void, Never>?
    /// The script as last read from or written to disk; nil while the example shows.
    private var savedText: String?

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
    init(context: FeatureContext, environment: TeleprompterEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Loads the script and adds the tab and shortcuts.
    func start() async throws {
        // Asked for only when following a voice.
        context.permissions.register(.microphone)
        // Likewise.
        context.permissions.register(.speechRecognition)
        // The saved script.
        savedText = environment.scriptFile.load()
        // Or a short example.
        model.scriptText = savedText ?? Self.example
        // Parsed.
        reparse()
        // The speed.
        engine.speed = context.settings.value(TeleprompterSettings.speed)
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Prompter", bundle: .texts), systemImage: "text.alignleft",
                preferredHeight: 260
            ) {
                [model, engine, settings = context.settings, weak self] in
                // The tab's view.
                TeleprompterView(
                    model: model, engine: engine, settings: settings, onToggle: { self?.toggle() },
                    onPlayPause: { self?.playPause() }, onRestart: { self?.restart() },
                    onFollow: { self?.setFollowing($0) }, onPreset: { self?.apply($0) }, onOpen: { self?.openScript() },
                    onEdit: { self?.scriptEdited() })
            })
        // Shortcuts.
        context.onShortcut(Self.toggleShortcut) { [weak self] in self?.toggle() }
        // Play or pause.
        context.onShortcut(Self.playShortcut) { [weak self] in self?.playPause() }
        // Faster.
        context.onShortcut(Self.fasterShortcut) { [weak self] in self?.changeSpeed(by: 10) }
        // Slower.
        context.onShortcut(Self.slowerShortcut) { [weak self] in self?.changeSpeed(by: -10) }
        // The look follows settings.
        for key in [TeleprompterSettings.width, TeleprompterSettings.alignment] {
            // Re-laid out.
            context.onSettingChange(key) { [weak self] _ in self?.relayout() }
        }
        // Size.
        context.onSettingChange(TeleprompterSettings.fontSize) { [weak self] _ in self?.relayout() }
        // Lines.
        context.onSettingChange(TeleprompterSettings.lines) { [weak self] _ in self?.relayout() }
        // Speed.
        context.onSettingChange(TeleprompterSettings.speed) { [weak self] speed in self?.engine.speed = speed }
        // Note it.
        context.logger.info("teleprompter started")
    }

    /// Hides the strip, stops listening, saves the script and releases everything.
    func stop() async {
        // Hidden (stops the voice and the clock too).
        hide()
        // Saved now rather than later.
        saveTask?.cancel()
        // Written, if edited.
        saveIfEdited()
        // Tab, shortcuts and observers.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("teleprompter stopped")
    }

    /// Shows or hides the strip.
    func toggle() {
        // Flip.
        model.isShowing ? hide() : show()
    }

    /// Puts the strip under the camera, paused at the top.
    func show() {
        // Not twice.
        guard !model.isShowing else { return }
        // At the top.
        engine.restart()
        // Showing.
        model.isShowing = true
        // A real window outside tests.
        if environment.showsWindows {
            // The window.
            let panel = TeleprompterPanel()
            // The wheel scrolls.
            panel.onScroll = { [weak self] points in
                // Moved.
                self?.engine.scroll(by: points)
            }
            // The view.
            let hosting = NSHostingView(rootView: strip())
            // In the window.
            panel.contentView = hosting
            // Placed.
            panel.place(style)
            // Shown without taking focus.
            panel.orderFrontRegardless()
            // Kept.
            self.panel = panel
            // Kept.
            self.hosting = hosting
        }
        // Following the voice, if chosen.
        if context.settings.value(TeleprompterSettings.followVoice) { setFollowing(true) }
    }

    /// Takes the strip away and stops the microphone.
    func hide() {
        // The voice stops.
        stopFollowing()
        // Paused.
        engine.isPlaying = false
        // The clock stops.
        updateClock()
        // The window goes.
        panel?.orderOut(nil)
        // Forgotten.
        panel = nil
        // Likewise.
        hosting = nil
        // Hidden.
        model.isShowing = false
    }

    /// Plays or pauses the steady scroll (not while following a voice).
    func playPause() {
        // Shown first.
        if !model.isShowing { show() }
        // The voice drives it instead.
        guard !model.isFollowing else { return }
        // At the end, start over.
        if !engine.isPlaying && engine.offset >= engine.maxOffset && engine.maxOffset > 0 { engine.restart() }
        // Flipped.
        engine.isPlaying.toggle()
        // The clock follows.
        updateClock()
    }

    /// Back to the top.
    func restart() {
        // The top.
        engine.restart()
        // The voice starts over too.
        follower.reset()
        // The clock follows.
        updateClock()
    }

    /// Changes the speed by a step.
    /// - Parameter step: Points per second to add.
    func changeSpeed(by step: Double) {
        // Within limits.
        let speed = min(
            TeleprompterSettings.speedRange.upperBound,
            max(TeleprompterSettings.speedRange.lowerBound, engine.speed + step))
        // Saved (the observer updates the engine).
        context.settings.set(speed, for: TeleprompterSettings.speed)
        // Applied now too.
        engine.speed = speed
    }

    /// Applies a preset.
    /// - Parameter preset: The preset.
    func apply(_ preset: TeleprompterPreset) {
        // Written into settings (observers re-lay out the strip).
        preset.apply(to: context.settings)
    }

    /// Turns voice following on or off.
    /// - Parameter on: On or off.
    func setFollowing(_ on: Bool) {
        // Remembered.
        context.settings.set(on, for: TeleprompterSettings.followVoice)
        // Off.
        guard on else {
            // Stopped.
            stopFollowing()
            // Done.
            return
        }
        // Only while the strip shows.
        guard model.isShowing, !model.isFollowing else { return }
        // Asked for and started.
        Task { await startFollowing() }
    }

    /// Asks for the microphone and speech recognition if needed, then listens.
    private func startFollowing() async {
        // Both needed.
        for permission in [Permission.microphone, .speechRecognition]
        where context.permissions.state(of: permission) != .granted {
            // Asked (the prompt shows only the first time).
            await context.permissions.request(permission)
        }
        // Read the answers.
        await context.permissions.refresh()
        // Still shown and wanted.
        guard model.isShowing, context.settings.value(TeleprompterSettings.followVoice) else { return }
        // Listening.
        do {
            // Words go to the follower.
            try environment.voice.start { [weak self] words in self?.heard(words) }
            // Following.
            model.isFollowing = true
            // The steady scroll stops.
            engine.isPlaying = false
            // The strip's play button follows.
            relayout()
            // No problem.
            model.problem = nil
            // Note it.
            context.logger.info("teleprompter following the voice on this mac")
        } catch {
            // Why not.
            model.problem = Self.describe(error)
        }
    }

    /// Stops listening.
    private func stopFollowing() {
        // Only if listening.
        guard model.isFollowing else { return }
        // Microphone off.
        environment.voice.stop()
        // Not following.
        model.isFollowing = false
        // The strip's play button follows.
        relayout()
    }

    /// Moves to what was just said.
    /// - Parameter words: The latest words heard.
    func heard(_ words: [String]) {
        // Matched in the script.
        guard let word = follower.hear(words) else { return }
        // Glided there.
        engine.follow(word: word, in: script)
        // The clock runs the glide.
        updateClock()
    }

    /// The script changed in the editor: parsed now, saved a moment later.
    func scriptEdited() {
        // Parsed.
        reparse()
        // The strip shows it.
        relayout()
        // The last save waits.
        saveTask?.cancel()
        // Saved after a pause in typing.
        saveTask = Task { [weak self] in
            // A pause.
            try? await Task.sleep(for: .seconds(1))
            // Still wanted.
            guard !Task.isCancelled else { return }
            // Written, if edited.
            self?.saveIfEdited()
        }
    }

    /// Writes the script only when it differs from what's on disk (or from the example), so an
    /// untouched script never creates a file.
    private func saveIfEdited() {
        // The text now.
        let text = model.scriptText
        // Unchanged.
        guard text != (savedText ?? Self.example) else { return }
        // Written.
        guard (try? environment.scriptFile.save(text)) != nil else { return }
        // Remembered.
        savedText = text
    }

    /// Loads a Markdown or text file as the script.
    func openScript() {
        // A file picker.
        let panel = NSOpenPanel()
        // Text files.
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
        // One.
        panel.allowsMultipleSelection = false
        // In front; when the user is done, their app has the keyboard again.
        WindowFront.shared.begin(panel, as: "Teleprompter script") { [weak self] response in
            // Chosen and readable.
            guard let self, response == .OK, let url = panel.url,
                let text = try? String(contentsOf: url, encoding: .utf8)
            else { return }
            // The script.
            model.scriptText = text
            // Applied and saved.
            scriptEdited()
            // From the top.
            restart()
        }
    }

    /// Re-reads the script's blocks and words.
    private func reparse() {
        // Parsed.
        script = TeleprompterScript(model.scriptText)
        // A follower for the new words, at the start.
        follower = ScriptFollower(words: script.words)
    }

    /// Applies the look to the strip.
    private func relayout() {
        // Only while shown.
        guard let panel, let hosting else { return }
        // The view.
        hosting.rootView = strip()
        // The size and place.
        panel.place(style)
    }

    /// The strip's view.
    private func strip() -> TeleprompterStripView {
        // Built from the current state.
        TeleprompterStripView(
            engine: engine, script: script, style: style, isFollowing: model.isFollowing,
            onPlayPause: { [weak self] in self?.playPause() }, onRestart: { [weak self] in self?.restart() },
            onSpeed: { [weak self] step in self?.changeSpeed(by: step) }, onClose: { [weak self] in self?.hide() })
    }

    /// The look, from settings.
    var style: PrompterStyle {
        // The store.
        let settings = context.settings
        // Width by name.
        let width: CGFloat =
            switch settings.value(TeleprompterSettings.width) {
            // Narrow.
            case "narrow": 420
            // Wide.
            case "wide": 760
            // Medium.
            default: 580
            }
        // Built.
        return PrompterStyle(
            fontSize: CGFloat(settings.value(TeleprompterSettings.fontSize)),
            lines: min(8, max(1, settings.value(TeleprompterSettings.lines))), width: width,
            centered: settings.value(TeleprompterSettings.alignment) != "leading")
    }

    /// Runs the clock while something moves, and stops it otherwise.
    private func updateClock() {
        // Should it run?
        let needed = engine.isMoving && model.isShowing
        // Already right.
        guard needed != (clock != nil) else { return }
        // Off.
        guard needed else {
            // Stopped.
            clock?.invalidate()
            // Forgotten.
            clock = nil
            // Done.
            return
        }
        // From now.
        lastTick = Date()
        // Sixty times a second.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            // On the main run loop.
            MainActor.assumeIsolated { self?.tick() }
        }
        // Runs during scrolling and menus too.
        RunLoop.main.add(timer, forMode: .common)
        // Kept.
        clock = timer
    }

    /// One clock tick.
    private func tick() {
        // Now.
        let now = Date()
        // Time since the last tick, capped so a stall doesn't jump.
        let seconds = min(0.1, now.timeIntervalSince(lastTick))
        // Remembered.
        lastTick = now
        // Moved.
        engine.tick(seconds)
        // Stopped when nothing moves.
        if !engine.isMoving { updateClock() }
    }

    /// Words for a listening problem.
    /// - Parameter error: The error.
    static func describe(_ error: any Error) -> String {
        // Ours have their own words.
        guard let error = error as? VoiceListenerError else { return error.localizedDescription }
        // Each case.
        switch error {
        // Not declared (a build problem).
        case .notDeclared: return String(localized: "This build can't use the microphone.", bundle: .texts)
        // Not allowed.
        case .notAllowed:
            return String(
                localized:
                    "Allow the microphone and speech recognition for BetterNotchOut in System Settings to follow your voice.",
                bundle: .texts)
        // No on-device model.
        case .noOnDeviceRecognition:
            return String(
                localized:
                    "Your Mac can't recognize this language on-device, so the teleprompter won't follow your voice.",
                bundle: .texts)
        // Microphone trouble.
        case .microphone(let reason):
            return String(localized: "The microphone couldn't start: \(reason)", bundle: .texts)
        }
    }

    /// The script shown before one is written.
    static var example: String {
        // Localized.
        String(
            localized: """
                # Welcome
                This is your teleprompter. Paste or write your script in the Prompter tab, then press play.

                Turn on **Follow my voice** and the script keeps pace as you speak. Recognition runs on this Mac.

                - The strip is hidden from screen shares and recordings.
                - Scroll it with your trackpad or mouse at any time.
                """, bundle: .texts)
    }
}
