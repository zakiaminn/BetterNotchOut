// NotchKit describes settings.
import NotchKit
// Observation redraws the tab.
import Observation

extension EmojiTone: SettingValue {}

/// The emoji picker's settings (INP-05).
enum EmojiSettings {
    /// The skin tone picked emoji get.
    static let tone = SettingKey<EmojiTone>("emoji.tone", default: .standard)
    /// The emoji used last, newest first.
    static let recent = SettingKey<[String]>("emoji.recent", default: [])
    /// How many are remembered: three rows of the grid.
    static let recentLimit = 36
}

/// What the emoji tab shows.
@MainActor
@Observable
final class EmojiModel {
    /// How many emoji are in a row.
    static let columns = 12

    /// What's typed.
    var query = "" {
        // Only real changes.
        didSet { if query != oldValue { changed() } }
    }
    /// The emoji shown, recent ones first when nothing is typed.
    var entries: [EmojiEntry] = []
    /// How many of them are recent.
    var recentCount = 0
    /// The chosen one's place.
    var selection = 0
    /// The skin tone they're shown in.
    var tone = EmojiTone.standard
    /// Whether the tab is on screen.
    var isVisible = false
    /// Tells the feature the query changed.
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    /// Tells the feature the tab appeared or went away.
    @ObservationIgnored var visibilityChanged: @MainActor (Bool) -> Void = { _ in }
    /// Types an emoji into the app in front.
    @ObservationIgnored var pick: @MainActor (EmojiEntry) -> Void = { _ in }
    /// Return: types the chosen one once the query is answered.
    @ObservationIgnored var submit: @MainActor () -> Void = {}
    /// Escape: clears the text, then closes.
    @ObservationIgnored var cancel: @MainActor () -> Void = {}

    /// The chosen emoji.
    var selected: EmojiEntry? {
        // If there's one there.
        entries.indices.contains(selection) ? entries[selection] : nil
    }

    /// Moves the choice, staying on the grid.
    /// - Parameter offset: How many places, forward or back.
    func move(by offset: Int) {
        // Where it would go.
        let target = selection + offset
        // Off the grid: only as far as it goes sideways, not at all up or down.
        guard entries.indices.contains(target) else { return }
        // There.
        selection = target
    }
}
