// AppKit opens pages and copies text.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// QuickSearch knows the search engines.
import QuickSearch
// SystemBridge reads the selection.
import SystemBridge
// Translate knows the languages.
import Translate

/// What the text actions need from the outside world.
struct TextActionsEnvironment {
    /// What's selected in other apps.
    var selection: any SelectionReading
    /// The event tap.
    var tapCenter: EventTapCenter
    /// The bar.
    var bar: any TextBarPresenting
    /// The app in front, unless it's this one.
    var frontApp: @MainActor () -> OtherApp?
    /// Whether a point is on one of this app's own windows, in global top-left points.
    var isOurs: @MainActor (CGPoint) -> Bool
    /// The pointer, in global top-left points.
    var pointer: @MainActor () -> CGPoint
    /// Seconds since a key was pressed or something was scrolled.
    var quiet: @MainActor () -> TimeInterval
    /// Opens a page or the dictionary.
    var open: @MainActor (URL) -> Void
    /// Copies text.
    var copy: @MainActor (String) -> Void
    /// How long apps need to update their selection after the mouse comes up.
    var settleDelay: Duration
    /// How long the bar stays when it isn't used.
    var lifetime: Duration
    /// Tells when another app comes to the front.
    var workspace = NSWorkspace.shared.notificationCenter

    /// The real world.
    @MainActor static var live: TextActionsEnvironment {
        // Accessibility, the shared tap, a real bar, the workspace and the clipboard.
        TextActionsEnvironment(
            selection: SelectionBridge.shared, tapCenter: .shared, bar: TextBarPanel(),
            frontApp: { OtherApp.frontmost() },
            isOurs: { point in
                // As windows count.
                let place = ScreenMap.flip(point, primaryHeight: ScreenMap.primaryHeight)
                // The island, Settings, the bar.
                return NSApp.windows.contains { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(place) }
            }, pointer: { ScreenMap.flip(NSEvent.mouseLocation, primaryHeight: ScreenMap.primaryHeight) },
            quiet: {
                // The latest of the two; neither needs a permission or says what was pressed.
                min(
                    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
                    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .scrollWheel))
            }, open: { NSWorkspace.shared.open($0) },
            copy: { text in
                // Replaces what's there.
                NSPasteboard.general.clearContents()
                // As text.
                NSPasteboard.general.setString(text, forType: .string)
            }, settleDelay: .milliseconds(90), lifetime: .seconds(8))
    }
}

/// A small bar next to text selected in any app: copy it, search for it, look it up or translate it
/// (INP-07).
///
/// The selection is read only after a drag or double click ends, or when the shortcut is pressed,
/// never from password fields, and it stays in memory only while the bar is shown.
@MainActor
final class TextActionsFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "textActions"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Text Actions", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Select text anywhere to copy, search, look up or translate it.", bundle: .texts)
    }

    /// Shows the bar for text selected with the keyboard.
    static let showShortcut = FeatureShortcut(id, "show")
    /// The longest text offered; more is somebody selecting a whole document.
    static let longest = 5000

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: TextActionsEnvironment
    /// What's on the bar.
    let model = TextActionsModel()
    /// Decides on the tap's thread.
    private let watcher = SelectionWatcher()
    /// Open while Accessibility is granted.
    private var gate: PermissionGate?
    /// The mouse subscription, while wanted.
    private var tapToken: ResourceLedger.Token?
    /// News, handled one piece after another.
    private(set) var work: Task<Void, Never>?
    /// Takes the bar away when it isn't used.
    private(set) var fading: Task<Void, Never>?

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
    init(context: FeatureContext, environment: TextActionsEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Watches for selections once Accessibility is granted.
    func start() async throws {
        // A click on the bar.
        model.perform = { [weak self] action in self?.perform(action) }
        // A click on the translation.
        model.copyTranslation = { [weak self] in self?.copyTranslation() }
        // Turned on or off.
        context.onSettingChange(TextActionsSettings.appears) { [weak self] _ in self?.subscribe() }
        // For text selected with the keyboard.
        context.onShortcut(Self.showShortcut) { [weak self] in self?.showForSelection() }
        // Another app came to the front: its selection is another one.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: environment.workspace
        ) { [weak self] in self?.hide() }
        // The mouse, while allowed.
        gate = context.whileGranted(
            [.accessibility],
            begin: { [weak self] in
                // Watching.
                self?.subscribe(allowed: true)
                // Released by hand, because settings change it too.
                return []
            }, end: { [weak self] in self?.subscribe(allowed: false) })
        // Noted.
        context.logger.info("text actions started")
    }

    /// Stops watching and takes the bar away.
    func stop() async {
        // No more news.
        subscribe(allowed: false)
        // The last of it.
        await work?.value
        // No bar left behind.
        hide()
        // Closed.
        gate = nil
        // The shortcut and observers.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("text actions stopped")
    }

    // MARK: Watching

    /// Subscribes to the mouse button, or stops.
    /// - Parameter allowed: Whether Accessibility is granted; nil asks the gate.
    private func subscribe(allowed: Bool? = nil) {
        // The old one.
        if let tapToken { context.resources.release(tapToken) }
        // Gone.
        tapToken = nil
        // Nothing half-finished.
        watcher.reset()
        // Allowed and wanted.
        guard allowed ?? gate?.isOpen ?? false, context.settings.value(TextActionsSettings.appears) else { return }
        // Used on the tap's thread.
        let watcher = watcher
        // Only presses and releases: moves would wake the tap all day.
        tapToken = context.listen(
            to: TapEventMask([.leftMouseDown, .leftMouseUp]), mode: .listen, center: environment.tapCenter
        ) { [weak self] event in
            // Something to look at.
            if watcher.record(event) { Task { @MainActor [weak self] in self?.collectNews() } }
            // Never in the way.
            return .pass
        }
    }

    /// Handles news in order.
    func collectNews() {
        // After what's still being handled.
        let previous = work
        // The next piece.
        work = Task { [weak self] in
            // In order.
            await previous?.value
            // Each one.
            for item in self?.watcher.drain() ?? [] { await self?.handle(item) }
        }
    }

    /// Handles one piece of news.
    /// - Parameter news: What happened.
    private func handle(_ news: SelectionNews) async {
        // By kind.
        switch news {
        // A press while the bar is shown.
        case .pressed(let point):
            // On the bar it's a button; anywhere else closes it.
            if environment.bar.frame?.contains(point) != true { hide() }
        // Text may be selected.
        case .selected(let point):
            // Not in the island or on the bar.
            guard !environment.isOurs(point), let app = environment.frontApp(), !isIgnored(app) else { return }
            // The app catches up.
            try? await Task.sleep(for: environment.settleDelay)
            // What's selected, if this drag can have done it.
            guard let selection = await environment.selection.selection(of: app.processID),
                BarPlacement.isPlausible(point, for: selection.frame)
            else { return }
            // Near it.
            show(selection, pointer: point)
        }
    }

    /// Whether the user doesn't want the bar in an app.
    /// - Parameter app: The app.
    private func isIgnored(_ app: OtherApp) -> Bool {
        // By bundle ID.
        app.bundleID.map(context.settings.value(TextActionsSettings.ignoredApps).contains) == true
    }

    /// The shortcut: shows the bar for whatever is selected now.
    private func showForSelection() {
        // Needs Accessibility.
        guard gate?.isOpen == true else {
            // Say so.
            return context.showPopup(
                IslandPopup(
                    systemImage: "lock.fill",
                    title: String(localized: "Text actions need Accessibility", bundle: .texts)
                ))
        }
        // After what's still being handled.
        let previous = work
        // The question.
        work = Task { [weak self] in
            // In order.
            await previous?.value
            // An app to ask.
            guard let self, let app = environment.frontApp() else { return }
            // What's selected.
            guard let selection = await environment.selection.selection(of: app.processID), !selection.text.isEmpty
            else {
                // Nothing.
                return context.showPopup(
                    IslandPopup(
                        systemImage: "text.cursor", title: String(localized: "No text selected", bundle: .texts)))
            }
            // Near it.
            show(selection, pointer: environment.pointer())
        }
    }

    // MARK: The bar

    /// Shows the bar for some text.
    /// - Parameters:
    ///   - selection: The text and its place.
    ///   - pointer: The pointer.
    private func show(_ selection: SelectedText, pointer: CGPoint) {
        // Without the spaces a sloppy drag adds.
        let text = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Something, but not a whole document.
        guard !text.isEmpty, text.count <= Self.longest else { return }
        // The ones the user wants that suit it.
        let hidden = context.settings.value(TextActionsSettings.hidden)
        // In order.
        let actions = TextAction.allCases.filter { !hidden.contains($0.rawValue) && $0.suits(text) }
        // All turned off.
        guard !actions.isEmpty else { return }
        // The last one's translation.
        model.translating = nil
        // Nothing points at it yet.
        model.isHovered = false
        // The text.
        model.text = text
        // The buttons.
        model.actions = actions
        // Near it.
        environment.bar.show(model, for: selection.frame, pointer: pointer)
        // Presses matter now.
        watcher.setShown(true)
        // Not forever.
        fade()
    }

    /// Takes the bar away once something is typed or scrolled, or when it isn't used for a while.
    private func fade() {
        // Start over.
        fading?.cancel()
        // While it's shown.
        fading = Task { [weak self, lifetime = environment.lifetime] in
            // From now.
            let start = ContinuousClock.now
            // Until it's gone.
            while !Task.isCancelled {
                // Often enough to feel immediate, for a few seconds at most.
                try? await Task.sleep(for: .milliseconds(200))
                // Gone in the meantime.
                guard !Task.isCancelled, let self else { return }
                // Pointed at: somebody's deciding.
                if model.isHovered { continue }
                // A translation takes longer to read.
                let life = model.translating == nil ? lifetime : lifetime * 4
                // How long it has been there.
                let age = ContinuousClock.now - start
                // Typing or scrolling since it appeared, or ignored, ends it.
                if Duration.seconds(environment.quiet()) < age || age >= life { return hide() }
            }
        }
    }

    /// Takes the bar away and forgets the text.
    func hide() {
        // Nothing left to fade.
        fading?.cancel()
        // Done.
        fading = nil
        // Off the screen.
        environment.bar.hide()
        // Presses don't matter any more.
        watcher.setShown(false)
        // No panel to resize.
        model.resized = {}
        // Forgotten.
        model.text = ""
        // Forgotten too.
        model.translating = nil
    }

    // MARK: Actions

    /// Does something with the text.
    /// - Parameter action: What to do.
    func perform(_ action: TextAction) {
        // The text, before it's forgotten.
        let text = model.text
        // By kind.
        switch action {
        // On the clipboard.
        case .copy:
            // Copied.
            environment.copy(text)
            // Done.
            hide()
        // In the browser.
        case .search:
            // With the usual engine, every word as it is.
            if let search = WebSearch(text, settings: context.settings, allowsKeyword: false) {
                // The results.
                environment.open(search.url)
            }
            // Done.
            hide()
        // In the Dictionary app.
        case .lookUp:
            // Its address for a word.
            if let word = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                let url = URL(string: "dict://\(word)")
            {
                // The definition.
                environment.open(url)
            }
            // Done.
            hide()
        // In the bar; it runs the translation itself.
        case .translate: model.translating = .running(TextTranslation(text, settings: context.settings))
        }
    }

    /// Copies a finished translation.
    private func copyTranslation() {
        // Done.
        guard case .done(_, let text) = model.translating else { return }
        // On the clipboard.
        environment.copy(text)
        // Nothing more to do.
        hide()
    }
}
