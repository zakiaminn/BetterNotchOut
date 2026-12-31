// AppKit provides the clipboard.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge names the emoji and types them.
import SystemBridge

/// What the emoji picker needs from the outside world.
struct EmojiEnvironment {
    /// The system's emoji and their names.
    var names: any EmojiNaming
    /// Types into the app in front.
    var keys: any KeyTyping
    /// Copies an emoji when it can't be typed.
    var copy: @MainActor (String) -> Void
    /// How long the app behind needs to get the keyboard back after the island closes.
    var delay: Duration

    /// The real world.
    @MainActor static var live: EmojiEnvironment {
        // The system's list, real keys and the real clipboard.
        EmojiEnvironment(
            names: SystemEmojiNames(), keys: SyntheticKeys.shared,
            copy: { text in
                // Replaces what's there.
                NSPasteboard.general.clearContents()
                // As text.
                NSPasteboard.general.setString(text, forType: .string)
            }, delay: .milliseconds(120))
    }
}

/// An emoji picker in the island: search by name, recent ones first, Return types the chosen one
/// into the app in front (INP-05).
///
/// Typed as keys rather than pasted, so the clipboard is left alone. The list is loaded when the
/// tab opens and dropped when it closes.
@MainActor
final class EmojiFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "emoji"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Emoji", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Find an emoji by name and type it into any app.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "emoji"
    /// Opens the picker.
    static let openShortcut = FeatureShortcut(id, "open")

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: EmojiEnvironment
    /// What the tab shows.
    let model = EmojiModel()
    /// Every emoji, while the tab is open.
    private var list: EmojiList?
    /// Loads the list.
    private(set) var loading: Task<Void, Never>?
    /// Answers the query.
    private(set) var searching: Task<Void, Never>?
    /// Types the picked one.
    private(set) var typing: Task<Void, Never>?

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
    init(context: FeatureContext, environment: EmojiEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Adds the tab and the shortcut.
    func start() async throws {
        // Typing in the field.
        model.changed = { [weak self] in self?.search() }
        // Opening and closing.
        model.visibilityChanged = { [weak self] visible in self?.visibilityChanged(visible) }
        // A click.
        model.pick = { [weak self] entry in self?.pick(entry) }
        // Return.
        model.submit = { [weak self] in self?.submit() }
        // Escape.
        model.cancel = { [weak self] in self?.cancel() }
        // The tone, now and when it changes.
        model.tone = context.settings.value(EmojiSettings.tone)
        // From the Settings page.
        context.onSettingChange(EmojiSettings.tone) { [weak self] tone in self?.model.tone = tone }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Emoji", bundle: .texts), systemImage: "face.smiling",
                order: 42, preferredHeight: 230
            ) { [model] in EmojiTabView(model: model) })
        // The shortcut.
        context.onShortcut(Self.openShortcut) { [weak self] in
            // Gone in the meantime.
            guard let self else { return }
            // A second press closes it.
            if model.isVisible { context.closeIsland() } else { context.openTab(Self.tabID, takesTyping: true) }
        }
        // Noted.
        context.logger.info("emoji started")
    }

    /// Removes the tab and the shortcut.
    func stop() async {
        // Nothing more arrives.
        forget()
        // The tab and shortcut.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("emoji stopped")
    }

    /// Loads the list when the tab appears, and drops it when it goes.
    /// - Parameter visible: Whether it's on screen.
    func visibilityChanged(_ visible: Bool) {
        // Kept.
        model.isVisible = visible
        // Gone.
        guard visible else { return forget() }
        // Off the main thread.
        loading = Task { [weak self, names = environment.names] in
            // Sorted and ready to search.
            let list = EmojiList(await names.names())
            // Closed in the meantime.
            guard !Task.isCancelled else { return }
            // Kept while it's open.
            self?.list = list
            // Shown.
            self?.search()
        }
    }

    /// Drops everything loaded.
    private func forget() {
        // No more loading.
        loading?.cancel()
        // No more answers.
        searching?.cancel()
        // The list.
        list = nil
        // The grid.
        model.entries = []
        // Back to the start.
        model.selection = 0
        // Nothing typed; without a list this answers nothing.
        model.query = ""
    }

    /// Answers the query as it stands.
    func search() {
        // The last one doesn't matter any more.
        searching?.cancel()
        // Nothing to search yet.
        guard let list else { return }
        // As typed.
        let query = model.query
        // Recent ones come first when nothing is typed.
        let recent = query.isEmpty ? context.settings.value(EmojiSettings.recent) : []
        // Off the main thread.
        searching = Task { [weak self] in
            // Every match.
            let found = await list.search(query)
            // Another key was pressed.
            guard !Task.isCancelled, let self else { return }
            // By emoji, only when needed.
            let known =
                recent.isEmpty ? [:] : Dictionary(found.map { ($0.emoji, $0) }, uniquingKeysWith: { first, _ in first })
            // The recent ones this system has.
            let first = recent.compactMap { known[$0] }
            // How many there are.
            model.recentCount = first.count
            // Then everything else.
            model.entries =
                first.isEmpty ? found : first + found.filter { entry in !first.contains { $0.emoji == entry.emoji } }
            // The first one.
            model.selection = 0
        }
    }

    /// Return: types the chosen one, even if its answer is still on the way.
    private func submit() {
        // After the last key.
        context.resources.task { [weak self, searching] in
            // Its answer.
            await searching?.value
            // The chosen one.
            if let entry = self?.model.selected { self?.pick(entry) }
        }
    }

    /// Escape: clears the text, then closes.
    private func cancel() {
        // Start over, or leave.
        if model.query.isEmpty { context.closeIsland() } else { model.query = "" }
    }

    /// Types an emoji into the app in front, or copies it when keys can't be typed.
    /// - Parameter entry: The emoji.
    func pick(_ entry: EmojiEntry) {
        // First next time.
        let recent = [entry.emoji] + context.settings.value(EmojiSettings.recent).filter { $0 != entry.emoji }
        // Not forever.
        context.settings[EmojiSettings.recent] = Array(recent.prefix(EmojiSettings.recentLimit))
        // In the user's tone.
        let text = model.tone.applied(to: entry.emoji)
        // Back to the app behind.
        context.closeIsland()
        // Without Accessibility it can only be copied.
        guard environment.keys.isAllowed() else {
            // On the clipboard.
            environment.copy(text)
            // Say so.
            return context.showPopup(
                IslandPopup(
                    systemImage: "doc.on.clipboard", title: String(localized: "Copied \(text)", bundle: .texts)))
        }
        // After the one before.
        let previous = typing
        // Off the main thread.
        typing = Task { [keys = environment.keys, delay = environment.delay] in
            // In order.
            await previous?.value
            // The app behind gets the keyboard back first.
            try? await Task.sleep(for: delay)
            // Typed.
            await keys.type(text)
        }
    }
}
