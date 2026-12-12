// CoreGraphics provides modifier flags.
import CoreGraphics
// Foundation provides the clock.
import Foundation
// NotchKit provides tap events.
import NotchKit
// The lock the tap's thread and the main actor share.
import os

/// What the Hyper key does.
struct HyperRules: Equatable, Sendable {
    /// The modifiers other keys get while it's held.
    var flags: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
    /// Whether tapping it alone is Escape.
    var tapIsEscape = true
}

/// Turns the remapped Caps Lock into modifiers on the event tap's thread (INP-08).
///
/// Caps Lock arrives as F18. While it's down, every other key gets the Hyper modifiers; if it
/// comes up again quickly without another key, it was a tap.
final class HyperWatcher: Sendable {
    /// F18's key code.
    static let hyperKeyCode: Int64 = 79
    /// The longest press that still counts as a tap.
    static let tapLength: TimeInterval = 0.4

    /// What the watcher knows.
    private struct State {
        /// What the key does.
        var rules = HyperRules()
        /// When it went down; nil while it's up.
        var since: TimeInterval?
        /// Whether another key was pressed while it was down.
        var wasUsed = false
    }

    /// The state, shared by the tap's thread and the main actor.
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Whether the key is really down, asked of the keyboard itself.
    private let isDown: @Sendable () -> Bool

    /// Creates a watcher.
    /// - Parameter isDown: Whether the key is really down.
    init(
        isDown: @escaping @Sendable () -> Bool = {
            // The hardware's state, not what's left after filtering.
            CGEventSource.keyState(.hidSystemState, key: CGKeyCode(HyperWatcher.hyperKeyCode))
        }
    ) {
        // Kept.
        self.isDown = isDown
    }

    /// Changes what the key does.
    /// - Parameter rules: The rules.
    func setRules(_ rules: HyperRules) {
        // Read by the tap's thread.
        state.withLock { $0.rules = rules }
    }

    /// Forgets a press in progress.
    func reset() {
        // Up.
        state.withLock { state in
            // Not held.
            state.since = nil
            // Not used.
            state.wasUsed = false
        }
    }

    /// Takes a key event from the tap.
    /// - Parameters:
    ///   - event: The event.
    ///   - time: When it came, in seconds since the Mac started.
    /// - Returns: What to do with it, and whether it was a tap of the key alone.
    func record(
        _ event: TapEvent, at time: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> (decision: TapDecision, isTap: Bool) {
        // The key itself is never seen by apps.
        if event.keyCode == Self.hyperKeyCode { return (.swallow, recordHyper(event, at: time)) }
        // Nothing held, as nearly always.
        guard state.withLock({ $0.since != nil }) else { return (.pass, false) }
        // Its release can be missed while a password field has the keyboard; then it isn't held any
        // more, and typing must not turn into shortcuts.
        guard isDown() else {
            // Up after all.
            reset()
            // As typed.
            return (.pass, false)
        }
        // With the modifiers.
        return state.withLock { state in
            // No longer a tap.
            state.wasUsed = true
            // Added to whatever else is held.
            return (.addFlags(state.rules.flags), false)
        }
    }

    /// Notes the key going down or up.
    /// - Parameters:
    ///   - event: The event.
    ///   - time: When it came.
    /// - Returns: Whether it was a tap.
    private func recordHyper(_ event: TapEvent, at time: TimeInterval) -> Bool {
        // Under the lock.
        state.withLock { state in
            // Down.
            if event.type == .keyDown {
                // The first time; repeats come while it's held.
                if state.since == nil {
                    // From now.
                    state.since = time
                    // Not used yet.
                    state.wasUsed = false
                }
                // Not over.
                return false
            }
            // Up, after a press we saw.
            guard event.type == .keyUp, let since = state.since else { return false }
            // Up again.
            state.since = nil
            // Alone and short.
            return state.rules.tapIsEscape && !state.wasUsed && time - since <= Self.tapLength
        }
    }
}
