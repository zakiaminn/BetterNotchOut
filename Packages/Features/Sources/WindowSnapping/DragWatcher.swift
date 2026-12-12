// CoreGraphics provides the points.
import CoreGraphics
// NotchKit provides the tap's events and the screens.
import NotchKit
// os provides the lock.
import os

/// What happened to a drag, for the main actor.
enum DragNews: Equatable, Sendable {
    /// The button went down and the pointer has moved far enough to be a drag.
    case began(CGPoint)
    /// The pointer moved near the notch, or anywhere once a window is being snapped.
    case moved(CGPoint)
    /// The button came up.
    case ended(CGPoint)
}

/// Follows drags on the event tap's thread and wakes the main actor only when it matters: once when
/// a drag starts, while the pointer is near a notch, and once when it ends.
final class DragWatcher: Sendable {
    /// How far the pointer travels before a press counts as a drag.
    static let threshold: CGFloat = 8

    /// What the watcher knows.
    private struct State {
        /// Where the button went down; nil while it's up.
        var start: CGPoint?
        /// Whether the drag was reported.
        var began = false
        /// The areas around each notch.
        var hotZones: [CGRect] = []
        /// Whether every move is wanted (a window is over the open tiles).
        var engaged = false
        /// News not yet collected.
        var news: [DragNews] = []
    }

    /// The state, shared by the tap's thread and the main actor.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Sets the areas around each notch.
    /// - Parameter zones: The areas in global top-left points.
    func setHotZones(_ zones: [CGRect]) {
        // Kept.
        state.withLock { $0.hotZones = zones }
    }

    /// Asks for every move, or only those near a notch.
    /// - Parameter engaged: Whether every move is wanted.
    func setEngaged(_ engaged: Bool) {
        // Kept.
        state.withLock { $0.engaged = engaged }
    }

    /// Takes an event from the tap.
    /// - Parameter event: The event.
    /// - Returns: Whether the main actor should collect news (false when it's already on its way).
    func record(_ event: TapEvent) -> Bool {
        // Changed under the lock.
        state.withLock { state in
            // Whether a collection is pending already.
            let waiting = !state.news.isEmpty
            // By kind.
            switch event.type {
            // Pressed.
            case .leftMouseDown:
                // Remember where.
                state.start = event.location
                // Not a drag yet.
                state.began = false
            // Moving.
            case .leftMouseDragged:
                // Only after a press we saw.
                guard let start = state.start else { return false }
                // Not a drag yet.
                if !state.began {
                    // Far enough?
                    guard hypot(event.location.x - start.x, event.location.y - start.y) >= Self.threshold else {
                        // Just a shaky click.
                        return false
                    }
                    // A drag now.
                    state.began = true
                    // Reported.
                    state.news.append(.began(event.location))
                } else {
                    // Far from every notch and not wanted.
                    guard state.engaged || state.hotZones.contains(where: { $0.contains(event.location) }) else {
                        // Nothing to do.
                        return false
                    }
                    // Only the latest move counts.
                    if case .moved = state.news.last { state.news.removeLast() }
                    // Reported.
                    state.news.append(.moved(event.location))
                }
            // Released.
            case .leftMouseUp:
                // Whether a drag was reported.
                let began = state.began
                // Ready for the next one.
                state.start = nil
                // Over.
                state.began = false
                // A click isn't news.
                guard began else { return false }
                // Reported.
                state.news.append(.ended(event.location))
            // Anything else.
            default: return false
            }
            // Wake the main actor unless it's coming already.
            return !waiting && !state.news.isEmpty
        }
    }

    /// Collects the news, oldest first.
    func drain() -> [DragNews] {
        // Taken under the lock.
        state.withLock { state in
            // Emptied afterwards.
            defer { state.news = [] }
            // Everything since last time.
            return state.news
        }
    }

    /// Forgets a drag in progress.
    func reset() {
        // Changed under the lock.
        state.withLock { state in
            // No press.
            state.start = nil
            // No drag.
            state.began = false
            // Not wanted.
            state.engaged = false
            // Nothing to say.
            state.news = []
        }
    }
}

/// Tells a window being dragged from everything else that looks like it: selecting text, dragging a
/// file, resizing. Pure, so it's unit-tested.
enum DragJudge {
    /// How far the window may lag the pointer, in points.
    static let tolerance: CGFloat = 40

    /// Whether a window moved along with the pointer.
    /// - Parameters:
    ///   - first: Its frame when the drag was noticed.
    ///   - now: Its frame now.
    ///   - pointer: How far the pointer went in between.
    static func isMoving(from first: CGRect, to now: CGRect, pointer: CGSize) -> Bool {
        // A different size means it's being resized.
        guard abs(first.width - now.width) <= 2, abs(first.height - now.height) <= 2 else { return false }
        // How far it went.
        let moved = CGSize(width: now.minX - first.minX, height: now.minY - first.minY)
        // It stayed put: text is being selected, or a file dragged.
        guard abs(moved.width) + abs(moved.height) > 3 else { return false }
        // Across it follows exactly; down, the menu bar may have stopped it.
        return abs(moved.width - pointer.width) <= tolerance
    }

    /// The area around a notch where a dragged window opens the tiles: a little wider than the notch
    /// and down to just below the menu bar.
    /// - Parameter area: The screen.
    static func hotZone(for area: ScreenArea) -> CGRect {
        // Nothing to aim at.
        guard !area.notch.isEmpty else { return .null }
        // Wider than the notch, from the very top edge to a little below it.
        return CGRect(
            x: area.notch.minX - 30, y: area.frame.minY - 1, width: area.notch.width + 60,
            height: area.notch.height + 13
        )
    }
}
