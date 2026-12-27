// Foundation provides UUID and TimeInterval.
import Foundation

/// The island's base state: hidden → closed → peek → open.
public enum IslandState: String, Sendable, CaseIterable {
    /// Not on screen at all.
    case hidden
    /// Resting on the notch.
    case closed
    /// The pointer is resting on it; it has grown slightly and will open after the hover delay.
    case peek
    /// Showing the full panel.
    case open
}

/// Something that can change the island's state.
public enum IslandEvent: String, Sendable, CaseIterable {
    /// Put the island on screen.
    case show
    /// Take the island off screen.
    case hide
    /// The pointer entered the island.
    case pointerEntered
    /// The pointer left the island.
    case pointerExited
    /// The user clicked the closed or peeking island.
    case click
    /// The global shortcut or the menu item asked to open or close.
    case toggle
    /// Something asked the island to open.
    case open
    /// Something asked the island to close.
    case close
    /// The user pressed Esc while it was open.
    case escape
    /// The user clicked somewhere else while it was open.
    case clickOutside
    /// The pointer rested for the hover delay.
    case hoverDelayElapsed
    /// The pointer stayed away for the exit delay.
    case exitDelayElapsed
    /// The open island sat untouched for the idle timeout.
    case idleTimeoutElapsed
}

/// The transition table. Pure, so every rule is unit-tested.
public enum IslandStateMachine {
    /// The state after `event`, or nil when the event doesn't change anything.
    /// - Parameters:
    ///   - state: The current state.
    ///   - event: What happened.
    ///   - pointerInside: Whether the pointer is over the island right now.
    public static func next(from state: IslandState, on event: IslandEvent, pointerInside: Bool) -> IslandState? {
        // `hide` works from anywhere except hidden.
        if event == .hide {
            // Already hidden means no change.
            return state == .hidden ? nil : .hidden
        }
        // Each state accepts its own events.
        switch state {
        case .hidden:
            // Only `show` brings a hidden island back.
            return event == .show ? .closed : nil
        case .closed:
            // Pick the closed state's transitions.
            switch event {
            // Hovering grows the island a little.
            case .pointerEntered: return .peek
            // A click, the shortcut or an explicit request opens it straight away.
            case .click, .toggle, .open: return .open
            // Everything else leaves it closed.
            default: return nil
            }
        case .peek:
            // Pick the peeking state's transitions.
            switch event {
            // Resting long enough, a click, the shortcut or a request opens it.
            case .hoverDelayElapsed, .click, .toggle, .open: return .open
            // Leaving early, Esc or a close request shrinks it back.
            case .pointerExited, .escape, .close: return .closed
            // Everything else leaves it peeking.
            default: return nil
            }
        case .open:
            // Pick the open state's transitions.
            switch event {
            // Esc, a click elsewhere, the shortcut and close requests always close it.
            case .escape, .clickOutside, .toggle, .close: return .closed
            // Timers close it only if the pointer hasn't come back in the meantime.
            case .exitDelayElapsed, .idleTimeoutElapsed: return pointerInside ? nil : .closed
            // Everything else leaves it open.
            default: return nil
            }
        }
    }
}

/// A transient message shown over the closed island (a HUD, a notification): the popup slot.
public struct IslandPopup: Identifiable, Equatable, Sendable {
    /// Unique per popup, so a newer popup replaces an older one. A card shown again under its own ID stays the same
    /// view, which keeps what was typed in it.
    public let id: UUID
    /// SF Symbol shown on the left wing.
    public let systemImage: String
    /// Short text shown below the notch.
    public let title: String
    /// How long it stays, in seconds.
    public let duration: TimeInterval
    /// A level from 0 to 1 drawn as a bar in place of the text (volume, brightness); nil for text.
    public let level: Double?
    /// How many segments the bar has (16, like macOS), or nil for a smooth bar.
    public let steps: Int?
    /// Popups in the same group replace each other in place instead of animating in again, so a
    /// held volume key moves the bar without restarting the popup.
    public let group: String?
    /// Whether the bar is drawn dimmed (muted).
    public let isDimmed: Bool
    /// How much it matters, for a feature that holds popups back while a Focus is on.
    public let importance: PopupImportance
    /// What kind of news it is; nil when it answers something the user just did.
    public let alert: AlertKind?
    /// Its own view with buttons in place of the text; nil for a plain popup.
    public let card: IslandPopupCard?
    /// Whether it may be shown on the lock screen, where anybody can read it (LOCK-01).
    public let showsWhenLocked: Bool
    /// Whether it also comes out while a full-screen app hides the island. Only for the level a volume or
    /// brightness key just changed: whoever pressed the key wants to see it, and nothing else belongs over a video.
    public let showsOverFullScreen: Bool
    /// Whether its card isn't lost when nobody can see it: it lets all other cards go first, comes back after one that
    /// took its place, and waits while the island is hidden or its panel is open. Only for what's said once and needs
    /// an answer; other cards replace each other.
    public let waitsItsTurn: Bool

    /// Creates a popup.
    /// - Parameters:
    ///   - systemImage: SF Symbol name.
    ///   - title: Short text; with a level, it's what VoiceOver reads.
    ///   - duration: Seconds on screen.
    ///   - level: A level from 0 to 1 to draw as a bar, or nil for text.
    ///   - steps: Segments in the bar, or nil for a smooth bar.
    ///   - group: Popups in the same group update in place.
    ///   - isDimmed: Draws the bar dimmed.
    ///   - alert: What kind of news it is, for its sound; nil for an answer.
    ///   - importance: How much it matters; nil goes by the kind of news.
    ///   - card: Its own view, for more than a line of text.
    ///   - showsWhenLocked: Whether it may be shown on the lock screen.
    ///   - showsOverFullScreen: Whether it also comes out while a full-screen app hides the island.
    ///   - waitsItsTurn: Whether its card waits for others instead of getting lost.
    ///   - id: Its identity; pass one to be able to take the popup down early.
    public init(
        systemImage: String, title: String, duration: TimeInterval = 2, level: Double? = nil, steps: Int? = nil,
        group: String? = nil, isDimmed: Bool = false, alert: AlertKind? = nil, importance: PopupImportance? = nil,
        card: IslandPopupCard? = nil, showsWhenLocked: Bool = false, showsOverFullScreen: Bool = false,
        waitsItsTurn: Bool = false, id: UUID = UUID()
    ) {
        // Its identity.
        self.id = id
        // Store the icon.
        self.systemImage = systemImage
        // Store the text.
        self.title = title
        // Store the duration.
        self.duration = duration
        // Keep the level within 0 to 1.
        self.level = level.map { min(max($0, 0), 1) }
        // At least one segment when segmented.
        self.steps = steps.map { max($0, 1) }
        // The group.
        self.group = group
        // Dimmed or not.
        self.isDimmed = isDimmed
        // Store the kind of news.
        self.alert = alert
        // Its kind decides, unless told otherwise; answers are answers.
        self.importance = importance ?? alert?.importance ?? .response
        // Its own view.
        self.card = card
        // Kept to the unlocked Mac unless said otherwise.
        self.showsWhenLocked = showsWhenLocked
        // Kept away from full-screen apps unless said otherwise.
        self.showsOverFullScreen = showsOverFullScreen
        // A line of text is old news by the time others are done, so only cards wait.
        self.waitsItsTurn = waitsItsTurn && card != nil
    }

    /// Two popups are the same when they're the same post; a card's view can't be compared.
    public static func == (lhs: IslandPopup, rhs: IslandPopup) -> Bool {
        // Every popup has its own identity.
        lhs.id == rhs.id
    }
}
