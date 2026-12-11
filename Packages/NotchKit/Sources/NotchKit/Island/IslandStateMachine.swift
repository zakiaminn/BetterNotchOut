// Foundation provides UUID and TimeInterval.
import Foundation

/// The island's base state (PRD §8.3): hidden → closed → peek → open.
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
    /// Unique per popup, so a newer popup replaces an older one.
    public let id: UUID
    /// SF Symbol shown on the left wing.
    public let systemImage: String
    /// Short text shown below the notch.
    public let title: String
    /// How long it stays, in seconds.
    public let duration: TimeInterval

    /// Creates a popup.
    /// - Parameters:
    ///   - systemImage: SF Symbol name.
    ///   - title: Short text.
    ///   - duration: Seconds on screen.
    public init(systemImage: String, title: String, duration: TimeInterval = 2) {
        // A fresh identity.
        self.id = UUID()
        // Store the icon.
        self.systemImage = systemImage
        // Store the text.
        self.title = title
        // Store the duration.
        self.duration = duration
    }
}
