// CoreGraphics provides modifier flags.
import CoreGraphics
// NotchKit provides tap events.
import NotchKit
// The lock the tap's thread and the main actor share.
import os

/// Notices the fn (🌐) key being held on its own, on the event tap's thread (INP-10).
final class FnHoldWatcher: Sendable {
    /// What happened to the key.
    enum News: Equatable, Sendable {
        /// It went down, alone.
        case pressed
        /// It came up.
        case released
        /// Another key was pressed while it was down, so it's being used for something else.
        case interrupted
    }

    /// The fn key's code.
    static let keyCode: Int64 = 63

    /// What the watcher knows.
    private struct State {
        /// Whether it's down, alone.
        var isDown = false
        /// What the main actor hasn't heard yet.
        var news: [News] = []
    }

    /// The state, shared by the tap's thread and the main actor.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Takes a key event.
    /// - Parameter event: The event.
    /// - Returns: Whether there's news to collect.
    func record(_ event: TapEvent) -> Bool {
        // Under the lock.
        state.withLock { state in
            // The key itself.
            if event.type == .flagsChanged, event.keyCode == Self.keyCode {
                // Down now.
                let isDown = event.flags.contains(.maskSecondaryFn)
                // With other modifiers it's a shortcut.
                let isAlone = event.flags.isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand])
                // Down, alone.
                if isDown, isAlone, !state.isDown {
                    // Held.
                    state.isDown = true
                    // Told.
                    state.news.append(.pressed)
                    // News.
                    return true
                }
                // Up.
                if !isDown, state.isDown {
                    // Not held.
                    state.isDown = false
                    // Told.
                    state.news.append(.released)
                    // News.
                    return true
                }
                // Nothing new.
                return false
            }
            // Another key or modifier while it's held.
            guard state.isDown, event.type != .keyUp else { return false }
            // Its release no longer matters.
            state.isDown = false
            // Told.
            state.news.append(.interrupted)
            // News.
            return true
        }
    }

    /// What happened since the last time, in order.
    func drain() -> [News] {
        // Under the lock.
        state.withLock { state in
            // Emptied.
            defer { state.news = [] }
            // All of it.
            return state.news
        }
    }

    /// Forgets everything.
    func reset() {
        // As new.
        state.withLock { $0 = State() }
    }
}
