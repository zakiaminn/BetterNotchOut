// NotchKit provides typed settings and the kinds of data.
import NotchKit
// NotchUI provides the backgrounds.
import NotchUI
// SwiftUI provides alignments.
import SwiftUI

/// Separate cards, or everything in one line.
enum LockWidgetLayout: String, SettingValue, CaseIterable {
    /// One card for each.
    case cards
    /// A single strip.
    case strip
}

/// Where the widgets are from left to right.
enum LockWidgetSide: String, SettingValue, CaseIterable {
    /// At the left edge.
    case left
    /// In the middle, under the clock.
    case center
    /// At the right edge.
    case right

    /// The same for SwiftUI.
    var alignment: HorizontalAlignment {
        // One each.
        switch self {
        // Left, also where people read from right to left: it's a place on the screen.
        case .left: .leading
        // The middle.
        case .center: .center
        // Right.
        case .right: .trailing
        }
    }
}

/// How much a card says.
enum LockWidgetDensity: String, SettingValue, CaseIterable {
    /// Everything it knows.
    case regular
    /// One line.
    case compact
}

/// What's behind each card. The same three as every widget has, stored for the lock screen.
enum LockWidgetPlate: String, SettingValue, CaseIterable {
    /// Glass.
    case glass
    /// A flat dark fill.
    case dark
    /// Nothing.
    case none

    /// The background it stands for.
    var style: WidgetPlateStyle {
        // One each.
        switch self {
        // Glass.
        case .glass: .glass
        // Dark.
        case .dark: .solid
        // Nothing.
        case .none: .none
        }
    }
}

/// How the cover of what's playing is shown behind the widgets.
enum LockArtworkStyle: String, SettingValue, CaseIterable {
    /// Not at all.
    case off
    /// Its colors, blurred across the screen.
    case colors
    /// The whole cover, with soft edges.
    case cover
}

/// How large the lyrics are.
enum LockLyricsSize: String, SettingValue, CaseIterable {
    /// More lines.
    case small
    /// In between.
    case medium
    /// Readable from across the room.
    case large

    /// The size of the line that's being sung, in points.
    var points: CGFloat {
        // One each.
        switch self {
        // Small.
        case .small: 26
        // Medium.
        case .medium: 36
        // Large.
        case .large: 50
        }
    }
}

/// Settings of the lock screen widgets.
enum LockWidgetsSettings {
    /// The cards that can be shown, in the order they start with.
    static let allCards: [GlanceKind] = [
        .music, .timers, .events, .reminders, .focus, .weather, .battery, .devices,
    ]
    /// The cards that are on, in order.
    static let cards = SettingKey<[String]>(
        "lockWidgets.cards", default: [GlanceKind.music, .timers, .events, .weather, .battery].map(\.rawValue))
    /// Cards or a strip.
    static let layout = SettingKey<LockWidgetLayout>("lockWidgets.layout", default: .cards)
    /// Left, center or right.
    static let side = SettingKey<LockWidgetSide>("lockWidgets.side", default: .center)
    /// From right under the clock (0) to right above the password field (1), which is where they are until
    /// somebody moves them.
    static let height = SettingKey<Double>("lockWidgets.height", default: 1)
    /// Everything, or one line each.
    static let density = SettingKey<LockWidgetDensity>("lockWidgets.density", default: .regular)
    /// What's behind each card.
    static let plate = SettingKey<LockWidgetPlate>("lockWidgets.plate", default: .glass)
    /// The cover behind everything.
    static let artwork = SettingKey<LockArtworkStyle>("lockWidgets.artwork", default: .off)
    /// The weather under the clock.
    static let glanceWeather = SettingKey<Bool>("lockWidgets.glanceWeather", default: false)
    /// The next sunrise or sunset under the clock.
    static let glanceSun = SettingKey<Bool>("lockWidgets.glanceSun", default: false)
    /// The time of the next event under the clock.
    static let glanceEvent = SettingKey<Bool>("lockWidgets.glanceEvent", default: false)
    /// Whether anybody at the locked Mac can read what events and reminders are about. Off at first.
    static let showsTitles = SettingKey<Bool>("lockWidgets.showsTitles", default: false)
    /// The words of the song across the screen.
    static let lyrics = SettingKey<Bool>("lockWidgets.lyrics", default: false)
    /// How large they are.
    static let lyricsSize = SettingKey<LockLyricsSize>("lockWidgets.lyricsSize", default: .medium)
    /// Their translation, where there is one.
    static let lyricsTranslation = SettingKey<Bool>("lockWidgets.lyricsTranslation", default: false)

    /// The cards that are on, in order, without anything unknown or twice.
    /// - Parameter settings: The settings.
    @MainActor
    static func shownCards(in settings: SettingsStore) -> [GlanceKind] {
        // Each once.
        var seen: Set<GlanceKind> = []
        // Only cards that exist here.
        return settings[cards].compactMap(GlanceKind.init(rawValue:)).filter { kind in
            // Known, and the first of its kind.
            allCards.contains(kind) && seen.insert(kind).inserted
        }
    }

    /// Turns a card on or off. A new one goes to the end.
    /// - Parameters:
    ///   - kind: Which card.
    ///   - isOn: Whether it's shown.
    ///   - settings: The settings.
    @MainActor
    static func set(_ kind: GlanceKind, isOn: Bool, in settings: SettingsStore) {
        // Without it.
        var shown = shownCards(in: settings).filter { $0 != kind }
        // Then at the end, if wanted.
        if isOn { shown.append(kind) }
        // Stored.
        settings[cards] = shown.map(\.rawValue)
    }

    /// Moves a card one place.
    /// - Parameters:
    ///   - kind: Which card.
    ///   - step: One place up (-1) or down (1).
    ///   - settings: The settings.
    @MainActor
    static func move(_ kind: GlanceKind, by step: Int, in settings: SettingsStore) {
        // The order now.
        var shown = shownCards(in: settings)
        // Where it is, and where it goes.
        guard let from = shown.firstIndex(of: kind), shown.indices.contains(from + step) else { return }
        // Change places with its neighbor.
        shown.swapAt(from, from + step)
        // Stored.
        settings[cards] = shown.map(\.rawValue)
    }
}
