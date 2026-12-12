// CoreGraphics provides the points and modifier flags.
import CoreGraphics
// NotchKit provides the tap's events.
import NotchKit
// os provides the lock.
import os

/// What a grabbed window does while the pointer moves.
enum GrabKind: Equatable, Sendable {
    /// It follows the pointer.
    case move
    /// Its nearest corner follows the pointer.
    case resize
}

/// What happened to a grab, for the main actor.
enum GrabNews: Equatable, Sendable {
    /// The modifiers went down alone, or stopped being held (only for moving without a click).
    case held(Bool)
    /// A window was grabbed at a point.
    case began(GrabKind, CGPoint)
    /// The pointer moved.
    case moved(CGPoint)
    /// The window was let go.
    case ended
}

/// When the watcher acts.
struct GrabRules: Equatable, Sendable {
    /// The modifiers, exactly.
    var modifiers: CGEventFlags = [.maskControl, .maskAlternate]
    /// Whether the right button resizes.
    var resizes = true
    /// Whether holding the modifiers is enough to move a window.
    var movesWithoutClick = false
    /// Apps whose windows keep their own modifier-clicks.
    var ignored: Set<pid_t> = []
}

/// Decides on the event tap's thread which clicks and drags belong to a grab, and swallows those so
/// the app underneath never sees them.
final class GrabWatcher: Sendable {
    /// How far the pointer moves with the modifiers held before a window comes along.
    static let threshold: CGFloat = 4
    /// The modifiers that count; Caps Lock and the function key don't.
    static let counted: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]

    /// What the watcher knows.
    private struct State {
        /// When to act.
        var rules = GrabRules()
        /// The grab in progress.
        var grab: GrabKind?
        /// Whether the grab needs no button (it ends with the modifiers).
        var isClickless = false
        /// Whether the modifiers are held alone.
        var isHeld = false
        /// Where the pointer was when the modifiers went down.
        var heldFrom: CGPoint?
        /// News not yet collected.
        var news: [GrabNews] = []
    }

    /// The state, shared by the tap's thread and the main actor.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Changes when the watcher acts.
    /// - Parameter rules: The rules.
    func setRules(_ rules: GrabRules) {
        // Kept.
        state.withLock { $0.rules = rules }
    }

    /// Whether the modifiers held are exactly the ones wanted.
    /// - Parameters:
    ///   - flags: The modifiers held.
    ///   - wanted: The ones wanted.
    static func matches(_ flags: CGEventFlags, _ wanted: CGEventFlags) -> Bool {
        // Nothing wanted means never.
        !wanted.isEmpty && flags.intersection(counted) == wanted
    }

    /// Takes an event from the tap.
    /// - Parameter event: The event.
    /// - Returns: What to do with it, and whether the main actor should collect news.
    func record(_ event: TapEvent) -> (decision: TapDecision, wakes: Bool) {
        // Changed under the lock.
        state.withLock { state in
            // Whether a collection is pending already.
            let waiting = !state.news.isEmpty
            // Decided and reported.
            let decision = Self.decide(event, &state)
            // Wake the main actor unless it's coming already.
            return (decision, !waiting && !state.news.isEmpty)
        }
    }

    /// Decides about one event.
    /// - Parameters:
    ///   - event: The event.
    ///   - state: What the watcher knows.
    private static func decide(_ event: TapEvent, _ state: inout State) -> TapDecision {
        // By kind.
        switch event.type {
        // A button went down.
        case .leftMouseDown, .rightMouseDown:
            // What it would do.
            let kind: GrabKind = event.type == .leftMouseDown ? .move : .resize
            // Ours only with the exact modifiers, when that kind is on, in apps that aren't left alone.
            guard matches(event.flags, state.rules.modifiers), kind == .move || state.rules.resizes,
                !state.rules.ignored.contains(event.targetProcessID)
            else { return .pass }
            // A click takes over from moving without one.
            if state.grab != nil { state.news.append(.ended) }
            // Grabbed.
            state.grab = kind
            // Until the button comes up.
            state.isClickless = false
            // Reported.
            state.news.append(.began(kind, event.location))
            // The app doesn't see it.
            return .swallow
        // The pointer moved with a button down.
        case .leftMouseDragged, .rightMouseDragged:
            // Only the grab's own button.
            guard let grab = state.grab, !state.isClickless, (grab == .move) == (event.type == .leftMouseDragged)
            else { return .pass }
            // Reported.
            report(event.location, &state)
            // The app doesn't see it.
            return .swallow
        // A button came up.
        case .leftMouseUp, .rightMouseUp:
            // Only the grab's own button.
            guard let grab = state.grab, !state.isClickless, (grab == .move) == (event.type == .leftMouseUp)
            else { return .pass }
            // Let go.
            state.grab = nil
            // Reported.
            state.news.append(.ended)
            // The app never saw it go down.
            return .swallow
        // Modifiers changed.
        case .flagsChanged:
            // Whether they're the ones wanted, alone.
            let held = state.rules.movesWithoutClick && matches(event.flags, state.rules.modifiers)
            // Unchanged.
            guard held != state.isHeld else { return .pass }
            // Remembered.
            state.isHeld = held
            // Measured from the next move.
            state.heldFrom = nil
            // A grab without a click ends with them.
            if !held, state.isClickless, state.grab != nil {
                // Let go.
                state.grab = nil
                // Reported.
                state.news.append(.ended)
            }
            // Pointer moves are wanted only meanwhile.
            state.news.append(.held(held))
            // Keys always go through.
            return .pass
        // The pointer moved without a button.
        case .mouseMoved:
            // Only while the modifiers are held.
            guard state.isHeld else { return .pass }
            // Already moving a window.
            if state.grab != nil, state.isClickless {
                // Reported.
                report(event.location, &state)
            } else if let from = state.heldFrom {
                // Far enough to mean it.
                guard hypot(event.location.x - from.x, event.location.y - from.y) >= threshold else { return .pass }
                // Grabbed.
                state.grab = .move
                // Until the modifiers come up.
                state.isClickless = true
                // Reported.
                state.news.append(.began(.move, event.location))
            } else {
                // The first move measures the rest.
                state.heldFrom = event.location
            }
            // The pointer itself keeps moving.
            return .pass
        // Anything else.
        default: return .pass
        }
    }

    /// Reports a move, replacing one that wasn't collected yet.
    /// - Parameters:
    ///   - point: The pointer.
    ///   - state: What the watcher knows.
    private static func report(_ point: CGPoint, _ state: inout State) {
        // Only the latest counts.
        if case .moved = state.news.last { state.news.removeLast() }
        // Reported.
        state.news.append(.moved(point))
    }

    /// Collects the news, oldest first.
    func drain() -> [GrabNews] {
        // Taken under the lock.
        state.withLock { state in
            // Emptied afterwards.
            defer { state.news = [] }
            // Everything since last time.
            return state.news
        }
    }

    /// Forgets a grab in progress.
    func reset() {
        // Changed under the lock.
        state.withLock { state in
            // The rules stay.
            state = State(rules: state.rules)
        }
    }
}

/// Where a grabbed window goes. Pure, so it's unit-tested.
struct GrabGeometry: Equatable, Sendable {
    /// The smallest size a window is asked to take.
    static let smallest = CGSize(width: 120, height: 80)

    /// What it does.
    let kind: GrabKind
    /// Its frame when it was grabbed.
    let start: CGRect
    /// Where the pointer grabbed it.
    let pointer: CGPoint

    /// Whether the left edge follows the pointer while resizing.
    var movesLeftEdge: Bool {
        // Grabbed left of the middle.
        pointer.x < start.midX
    }

    /// Whether the top edge follows the pointer while resizing.
    var movesTopEdge: Bool {
        // Grabbed above the middle.
        pointer.y < start.midY
    }

    /// The frame for a pointer position.
    /// - Parameter point: The pointer.
    func frame(at point: CGPoint) -> CGRect {
        // How far it went.
        let travel = CGSize(width: point.x - pointer.x, height: point.y - pointer.y)
        // Moving keeps the size.
        guard kind == .resize else { return start.offsetBy(dx: travel.width, dy: travel.height) }
        // Wider or narrower, depending on the side.
        let width = max(start.width + (movesLeftEdge ? -travel.width : travel.width), Self.smallest.width)
        // Taller or shorter.
        let height = max(start.height + (movesTopEdge ? -travel.height : travel.height), Self.smallest.height)
        // The opposite corner stays.
        return anchored(CGSize(width: width, height: height))
    }

    /// A frame of some size whose corner opposite the pointer hasn't moved.
    /// - Parameter size: The size.
    func anchored(_ size: CGSize) -> CGRect {
        // Measured from the edges that stay.
        CGRect(
            x: movesLeftEdge ? start.maxX - size.width : start.minX,
            y: movesTopEdge ? start.maxY - size.height : start.minY, width: size.width, height: size.height)
    }
}
