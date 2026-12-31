// AppKit provides the pasteboard and notification centers.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SwiftUI erases the view under the notch.
import SwiftUI
// SystemBridge types into other apps.
import SystemBridge

/// The dictation settings (INP-10).
enum DictationSettings {
    /// Whether holding fn dictates.
    static let usesFunctionKey = SettingKey<Bool>("dictation.fn", default: true)
    /// The language, as an identifier; empty follows macOS.
    static let language = SettingKey<String>("dictation.language", default: "")
    /// Whether a space is typed after the text, so the next words don't stick to it.
    static let addsSpace = SettingKey<Bool>("dictation.space", default: true)

    /// The language to listen for.
    /// - Parameter settings: The store.
    @MainActor static func locale(in settings: SettingsStore) -> Locale {
        // As chosen.
        let identifier = settings.value(language)
        // Or the Mac's.
        return identifier.isEmpty ? .current : Locale(identifier: identifier)
    }
}

/// What dictation needs from the outside world.
struct DictationEnvironment {
    /// The microphone.
    var sound: any SoundSourcing
    /// Finds a recognizer for a language.
    var engine: @Sendable (Locale) async -> (any SpeechTranscribing)?
    /// Types the text.
    var keys: any KeyTyping
    /// Copies the text when it can't be typed.
    var copy: @MainActor (String) -> Void
    /// The event tap.
    var tapCenter: EventTapCenter
    /// How long fn is held before the microphone goes on, so a tap still does what macOS does.
    var holdDelay: Duration
    /// How long a press of the shortcut lasts to mean "while held".
    var tapLength: Duration
    /// How long nothing may be understood before it stops by itself.
    var silenceLimit: Duration
    /// How long the last words may take to be worked out.
    var finishLimit: Duration

    /// The real world.
    @MainActor static var live: DictationEnvironment {
        // The real microphone, recognizers that work on this Mac, and real keys.
        DictationEnvironment(
            sound: Microphone(), engine: { await SpeechEngine.best(for: $0) }, keys: SyntheticKeys.shared,
            copy: { text in
                // Emptied first.
                NSPasteboard.general.clearContents()
                // The text.
                NSPasteboard.general.setString(text, forType: .string)
            }, tapCenter: .shared, holdDelay: .milliseconds(250), tapLength: .milliseconds(400),
            silenceLimit: .seconds(30), finishLimit: .seconds(10))
    }
}

/// Types what you say into the app in front: hold fn, or press a shortcut (INP-10).
///
/// Speech is recognized on this Mac, so it works offline and the sound goes nowhere. The microphone
/// is on only while the island shows it.
@MainActor
final class DictationFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "dictation"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Dictation", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Hold fn and speak to type into any app. Works offline.", bundle: .texts)
    }

    /// ⌃⌥D: hold it while speaking, or press it once to start and once to stop.
    static let shortcut = FeatureShortcut(id, "dictate", initial: ShortcutKeys(2, [.control, .option]))
    /// The live activity's ID.
    static let activityID = "dictation.listening"
    /// Everything that's needed, in the order it's asked for.
    static let permissions: [Permission] = [.microphone, .speechRecognition]

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: DictationEnvironment
    /// What the island shows.
    let model = DictationModel()
    /// Watches fn on the tap's thread.
    private let watcher = FnHoldWatcher()
    /// Open while Input Monitoring is granted.
    private var gate: PermissionGate?
    /// The key subscription, while fn is used.
    private var tapToken: ResourceLedger.Token?
    /// The dictation going on.
    private(set) var session: Task<Void, Never>?
    /// Counts dictations, so a late answer from an old one is ignored.
    private var generation = 0
    /// Waits until fn has been held long enough.
    private var holding: Task<Void, Never>?
    /// Stops a dictation nobody speaks in, or whose recognizer doesn't answer.
    private var silence: Task<Void, Never>?
    /// Whether fn started the dictation.
    private var isFromFunctionKey = false
    /// When the shortcut started a dictation; nil when the press that's down stopped one.
    private var pressedAt: ContinuousClock.Instant?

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
    init(context: FeatureContext, environment: DictationEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Registers the shortcut and watches fn; the microphone stays off.
    func start() async throws {
        // Known to the permissions page.
        Self.register(in: context.permissions)
        // Held or pressed.
        context.onShortcutHold(
            Self.shortcut, pressed: { [weak self] in self?.shortcutPressed() },
            released: { [weak self] in self?.shortcutReleased() })
        // For the palette, the launcher and knocks.
        context.addCommands { [weak self] in
            // Starts or stops.
            [
                IslandCommand(
                    id: "dictation.toggle", title: String(localized: "Start or Stop Dictation", bundle: .texts),
                    systemImage: "mic", keywords: ["speech", "voice", "type"]
                ) { self?.toggle() }
            ]
        }
        // fn needs a permission.
        gate = context.whileGranted(
            [.inputMonitoring],
            begin: { [weak self] in
                // Maybe listen.
                self?.updateFunctionKey()
                // Released by hand.
                return []
            }, end: { [weak self] in self?.updateFunctionKey() })
        // The gate may have opened before it was kept.
        updateFunctionKey()
        // On or off.
        context.onSettingChange(DictationSettings.usesFunctionKey) { [weak self] _ in self?.updateFunctionKey() }
        // Nobody is speaking to a locked Mac.
        context.resources.observe(
            Notification.Name("com.apple.screenIsLocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in self?.cancel() }
        // Noted.
        context.logger.info("dictation started")
    }

    /// Stops listening, without typing anything.
    func stop() async {
        // Thrown away; a recognizer that's slow to end has nothing left to change.
        cancel()
        // Closed.
        gate = nil
        // Not watching fn.
        updateFunctionKey()
        // The shortcut and observers.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("dictation stopped")
    }

    /// Makes the permissions known, so Settings can show them.
    /// - Parameter center: The permissions.
    static func register(in center: PermissionsCenter) {
        // The microphone.
        if center.descriptor(for: .microphone) == nil { center.register(.microphone) }
        // Speech recognition.
        if center.descriptor(for: .speechRecognition) == nil { center.register(.speechRecognition) }
    }

    // MARK: - fn

    /// Listens for fn while it's wanted and allowed.
    private func updateFunctionKey() {
        // Wanted now.
        let isWanted = gate?.isOpen == true && context.settings.value(DictationSettings.usesFunctionKey)
        // Already so.
        guard isWanted != (tapToken != nil) else { return }
        // Off.
        guard isWanted else {
            // Not listening.
            if let tapToken { context.resources.release(tapToken) }
            // Gone.
            tapToken = nil
            // Nothing held.
            return watcher.reset()
        }
        // Used on the tap's thread.
        let watcher = watcher
        // Keys, only listened to.
        tapToken = context.listen(to: .allKeys, mode: .listen, center: environment.tapCenter) { [weak self] event in
            // Rarely anything.
            if watcher.record(event) { Task { @MainActor [weak self] in self?.collectNews() } }
            // Never changed.
            return .pass
        }
    }

    /// Follows what happened to fn.
    private func collectNews() {
        // In order.
        for news in watcher.drain() {
            // Each one.
            switch news {
            // Down.
            case .pressed:
                // Not while another dictation is going on.
                guard model.phase == .idle else { continue }
                // Long enough?
                let delay = environment.holdDelay
                // A tap does nothing here.
                holding = Task { [weak self] in
                    // A moment.
                    try? await Task.sleep(for: delay)
                    // Let go or used for something else.
                    guard !Task.isCancelled else { return }
                    // Held.
                    self?.isFromFunctionKey = true
                    // Listening.
                    self?.begin()
                }
            // Up.
            case .released:
                // Too short to count.
                holding?.cancel()
                // Done speaking.
                if isFromFunctionKey { finish() }
            // Another key.
            case .interrupted:
                // Not a dictation.
                holding?.cancel()
                // Thrown away.
                if isFromFunctionKey { cancel() }
            }
        }
    }

    // MARK: - Shortcut

    /// The shortcut went down.
    func shortcutPressed() {
        // The second press ends it.
        guard model.phase == .idle else {
            // Its release means nothing.
            pressedAt = nil
            // Typed.
            return finish()
        }
        // From now.
        pressedAt = .now
        // Listening.
        begin()
    }

    /// The shortcut came up.
    func shortcutReleased() {
        // Held like a walkie-talkie: letting go ends it. A tap keeps listening.
        guard let pressedAt, ContinuousClock.now - pressedAt > environment.tapLength else { return }
        // Only once.
        self.pressedAt = nil
        // Typed.
        finish()
    }

    /// Starts, or ends and types.
    func toggle() {
        // By what's going on.
        if model.phase == .idle { begin() } else { finish() }
    }

    // MARK: - Dictating

    /// Starts listening.
    private func begin() {
        // One at a time.
        guard model.phase == .idle else { return }
        // On the way.
        model.phase = .preparing
        // Nothing yet.
        model.text = ""
        // Silent.
        model.level = 0
        // This one.
        generation += 1
        // Its number.
        let number = generation
        // Until the text is typed. An older one that's still ending changes nothing any more: its
        // number has passed and its microphone is off.
        session = Task { [weak self] in await self?.dictate(number) }
    }

    /// Stops the microphone; the text is typed once the last words are clear.
    func finish() {
        // By what's going on.
        switch model.phase {
        // Nothing to type.
        case .preparing: cancel()
        // The sound ends, and then the recognizer does.
        case .listening:
            // Working.
            model.phase = .finishing
            // Not waiting for silence, but not forever for the recognizer either.
            waitForAnswer()
            // Off.
            environment.sound.stop()
        // Already, or nothing.
        case .idle, .finishing: break
        }
    }

    /// Ends a dictation without typing.
    func cancel() {
        // Not starting.
        holding?.cancel()
        // Its answers are ignored.
        generation += 1
        // Stopped.
        session?.cancel()
        // Off.
        environment.sound.stop()
        // Gone.
        reset()
    }

    /// Takes everything down.
    private func reset() {
        // Not waiting for silence.
        silence?.cancel()
        // None going on.
        model.phase = .idle
        // Not by fn.
        isFromFunctionKey = false
        // Off the island.
        context.hideActivity(id: Self.activityID)
    }

    /// Listens, shows the words and types them.
    /// - Parameter number: Which dictation this is.
    private func dictate(_ number: Int) async {
        // Cancelled before it began.
        guard number == generation else { return }
        // Whatever happens, unless another has begun.
        defer { if number == generation { reset() } }
        // Allowed.
        guard await isAllowed() else {
            // Cancelled meanwhile.
            guard number == generation else { return }
            // What's missing.
            return report(.notAllowed)
        }
        // Cancelled meanwhile.
        guard number == generation else { return }
        // May fail at any point.
        do {
            // Recording first, so the first words aren't lost while the recognizer loads.
            let sound = try environment.sound.start { [weak self] level in
                // For the bars.
                Task { @MainActor [weak self] in self?.model.level = level }
            }
            // On.
            model.phase = .listening
            // Shown.
            context.showActivity(activity)
            // Not forever.
            waitForSilence()
            // For the language.
            guard let engine = await environment.engine(DictationSettings.locale(in: context.settings)) else {
                throw DictationProblem.languageMissing
            }
            // Until the sound ends.
            let text = try await engine.transcribe(sound) { [weak self] text in
                // Shown as it comes.
                Task { @MainActor [weak self] in self?.heard(text, in: number) }
            }
            // Cancelled meanwhile.
            guard number == generation else { return }
            // Off, if the sound ended by itself.
            environment.sound.stop()
            // Typed.
            await deliver(text)
        } catch {
            // Cancelled: nothing to say.
            guard number == generation else { return }
            // Off.
            environment.sound.stop()
            // Why.
            report(error as? DictationProblem ?? .recognition)
        }
    }

    /// Asks for what's missing.
    /// - Returns: Whether the microphone and speech recognition are allowed.
    private func isAllowed() async -> Bool {
        // Each one that isn't.
        for permission in Self.permissions where context.permissions.state(of: permission) != .granted {
            // macOS asks the first time.
            await context.permissions.request(permission)
        }
        // All of them.
        return Self.permissions.allSatisfy { context.permissions.state(of: $0) == .granted }
    }

    /// Shows the words so far.
    /// - Parameters:
    ///   - text: The words.
    ///   - number: The dictation they're from.
    private func heard(_ text: String, in number: Int) {
        // Not from an older one, nor after it's typed.
        guard number == generation, model.phase == .listening || model.phase == .finishing else { return }
        // Nothing new.
        guard text != model.text else { return }
        // Shown.
        model.text = text
        // Still speaking.
        if model.phase == .listening { waitForSilence() }
    }

    /// Ends the dictation when nothing has been understood for a while.
    private func waitForSilence() {
        // From now.
        silence?.cancel()
        // How long.
        let limit = environment.silenceLimit
        // Waits.
        silence = Task { [weak self] in
            // A while.
            try? await Task.sleep(for: limit)
            // Something was said.
            guard !Task.isCancelled else { return }
            // Typed, if there's anything.
            self?.finish()
        }
    }

    /// Gives up when the recognizer doesn't answer.
    private func waitForAnswer() {
        // Instead of waiting for silence.
        silence?.cancel()
        // How long.
        let limit = environment.finishLimit
        // Waits.
        silence = Task { [weak self] in
            // A while.
            try? await Task.sleep(for: limit)
            // It answered.
            guard !Task.isCancelled else { return }
            // Free for the next time.
            self?.cancel()
            // Said so.
            self?.report(.recognition)
        }
    }

    /// Types the text into the app in front.
    /// - Parameter text: The text.
    private func deliver(_ text: String) async {
        // Nothing was said.
        guard !text.isEmpty else {
            // Said so.
            return context.showPopup(
                IslandPopup(systemImage: "mic.slash", title: String(localized: "Nothing heard", bundle: .texts)))
        }
        // With a space for what comes next.
        let typed = context.settings.value(DictationSettings.addsSpace) ? text + " " : text
        // Into the app in front.
        if environment.keys.isAllowed(), await environment.keys.type(typed) { return }
        // Not allowed to type: at least it isn't lost.
        environment.copy(text)
        // Said so.
        context.showPopup(
            IslandPopup(
                systemImage: "doc.on.clipboard",
                title: String(localized: "Copied. Allow Accessibility to type it.", bundle: .texts), duration: 4))
    }

    /// Says why it didn't work.
    /// - Parameter problem: The problem.
    private func report(_ problem: DictationProblem) {
        // In words.
        let title =
            switch problem {
            // A permission.
            case .notAllowed: String(localized: "Allow the microphone in Settings to dictate", bundle: .texts)
            // No model.
            case .languageMissing: String(localized: "Download this language in Settings to dictate", bundle: .texts)
            // No sound.
            case .microphone: String(localized: "The microphone didn't start", bundle: .texts)
            // Something else.
            case .recognition: String(localized: "Dictation stopped. Try again.", bundle: .texts)
            }
        // Long enough to read.
        context.showPopup(IslandPopup(systemImage: "mic.slash", title: title, duration: 4))
        // Noted, without any words.
        context.logger.error("dictation failed: \(String(describing: problem), privacy: .public)")
    }

    /// The microphone, the level and the words around the notch.
    private var activity: LiveActivity {
        // For the views.
        let model = model
        // Above music, below calls and ringing timers.
        return LiveActivity(
            id: Self.activityID, priority: ActivityPriority(rawValue: 800), wingWidth: 34,
            leading: { DictationIcon(model: model) }, trailing: { DictationLevel(model: model) },
            minimal: { DictationIcon(model: model) }, belowHeight: 22,
            below: { AnyView(DictationStrip(model: model)) })
    }
}
