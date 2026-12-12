// CoreGraphics provides points and flags.
import CoreGraphics
// Foundation provides the clock.
import Foundation
// NotchKit provides tap events.
import NotchKit
// The lock the tap's thread and the main actor share.
import os

/// What the mouse did, for the main actor.
enum SelectionNews: Equatable, Sendable {
    /// A drag or double click ended here, so text may be selected now.
    case selected(CGPoint)
    /// The button went down here while the bar was shown.
    case pressed(CGPoint)
}

/// Tells a drag or double click from a plain click on the tap's thread, so the main actor wakes
/// only when text may have been selected.
final class SelectionWatcher: Sendable {
    /// How far the pointer travels before a press counts as a drag.
    static let threshold: CGFloat = 5
    /// The longest pause between the clicks of a double click.
    static let doubleClick: TimeInterval = 0.5

    /// What the watcher knows.
    private struct State {
        /// Where the button went down; nil while it's up.
        var down: CGPoint?
        /// The last click, and when.
        var lastClick: (point: CGPoint, time: TimeInterval)?
        /// Whether the bar is shown, so every press matters.
        var isShown = false
        /// News not yet collected.
        var news: [SelectionNews] = []
    }

    /// The state, shared by the tap's thread and the main actor.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Says whether the bar is shown.
    /// - Parameter isShown: Whether it is.
    func setShown(_ isShown: Bool) {
        // Read by the tap's thread.
        state.withLock { $0.isShown = isShown }
    }

    /// Takes an event from the tap.
    /// - Parameters:
    ///   - event: The event.
    ///   - time: When it came, in seconds since the Mac started.
    /// - Returns: Whether the main actor should collect news (false when it's already on its way).
    func record(_ event: TapEvent, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        // Under the lock, for the length of a few comparisons.
        state.withLock { state in
            // Already woken.
            let waiting = !state.news.isEmpty
            // By kind.
            switch event.type {
            // The button went down.
            case .leftMouseDown:
                // A drag may start here.
                state.down = event.location
                // Clicking away closes the bar.
                if state.isShown { state.news.append(.pressed(event.location)) }
            // The button came up.
            case .leftMouseUp:
                // From where it went down.
                guard let down = state.down else { return false }
                // Up again.
                state.down = nil
                // With ⌘, ⌥ or ⌃ it's something else: moving a window, adding to a selection of files.
                guard event.flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl]) else { return false }
                // How far it went.
                let distance = hypot(event.location.x - down.x, event.location.y - down.y)
                // Whether it's the second click in one place.
                let isDouble =
                    state.lastClick.map { last in
                        // Soon after, and close by.
                        time - last.time <= Self.doubleClick
                            && hypot(event.location.x - last.point.x, event.location.y - last.point.y)
                                < Self.threshold
                    } ?? false
                // For the next one.
                state.lastClick = (event.location, time)
                // A plain click selects nothing.
                guard distance >= Self.threshold || isDouble else { return false }
                // Only the latest matters.
                state.news.removeAll { if case .selected = $0 { true } else { false } }
                // Maybe.
                state.news.append(.selected(event.location))
            // Nothing else is asked for.
            default: return false
            }
            // Wake the main actor once.
            return !waiting && !state.news.isEmpty
        }
    }

    /// Collects the news, oldest first.
    func drain() -> [SelectionNews] {
        // Taken and emptied together.
        state.withLock { state in
            // Emptied afterwards.
            defer { state.news = [] }
            // As it was.
            return state.news
        }
    }

    /// Forgets everything.
    func reset() {
        // As new.
        state.withLock { $0 = State() }
    }
}

/// Where the bar goes. Pure, so it's unit-tested. Everything in global top-left points.
enum BarPlacement {
    /// The space between the text and the bar.
    static let gap: CGFloat = 8
    /// How far from the selection the mouse may be let go and still have made it.
    static let reach: CGFloat = 60
    /// Wider selections (whole paragraphs) put the bar at the pointer instead of their middle.
    static let wide: CGFloat = 500

    /// Whether letting go at a point can have made a selection: dragging a title bar or a scroll
    /// bar also ends a drag while old text is still selected elsewhere.
    /// - Parameters:
    ///   - point: Where the mouse was let go.
    ///   - selection: Where the text is, if known.
    static func isPlausible(_ point: CGPoint, for selection: CGRect?) -> Bool {
        // Unknown: believe it.
        selection?.insetBy(dx: -reach, dy: -reach).contains(point) ?? true
    }

    /// The bar's frame: over the text, or under it when there's no room, and on the screen.
    /// - Parameters:
    ///   - size: The bar's size.
    ///   - selection: Where the text is, if known.
    ///   - pointer: The pointer, for when it isn't.
    ///   - screen: The usable part of the screen.
    static func frame(for size: CGSize, selection: CGRect?, pointer: CGPoint, in screen: CGRect) -> CGRect {
        // The text, or a small area around the pointer.
        let anchor = selection ?? CGRect(x: pointer.x - 1, y: pointer.y - 12, width: 2, height: 24)
        // Its middle, or the pointer for wide ones.
        let middle = anchor.width > wide ? min(max(pointer.x, anchor.minX), anchor.maxX) : anchor.midX
        // Over it.
        let above = anchor.minY - gap - size.height
        // Under it when there's no room over it.
        let y = above >= screen.minY ? above : min(anchor.maxY + gap, screen.maxY - size.height)
        // Not past the sides.
        let x = min(max(middle - size.width / 2, screen.minX + gap), screen.maxX - size.width - gap)
        // There.
        return CGRect(x: x, y: max(y, screen.minY), width: size.width, height: size.height)
    }
}
