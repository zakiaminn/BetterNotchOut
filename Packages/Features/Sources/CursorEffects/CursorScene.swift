import CoreGraphics
import Foundation
import NotchKit
import Observation
import os

/// One click's expanding ring.
struct Ripple: Identifiable, Equatable, Sendable {
    /// Its identity.
    let id: Int
    /// Where, in global top-left points.
    let center: CGPoint
    /// When it started.
    let start: TimeInterval
    /// A right (or other) click rather than a left one.
    let isSecondary: Bool
}

/// One point of the trail.
struct TrailPoint: Equatable, Sendable {
    /// Where, in global top-left points.
    let point: CGPoint
    /// When the pointer was there.
    let time: TimeInterval
}

/// Everything the overlays draw, as one value so a view reads it at once.
struct CursorSnapshot: Equatable, Sendable {
    /// The pointer, in global top-left points; nil before it moves or while hidden.
    var pointer: CGPoint?
    /// Active ripples.
    var ripples: [Ripple] = []
    /// Recent pointer positions, oldest first.
    var trail: [TrailPoint] = []
    /// Whether the spotlight shows.
    var spotlight = false
    /// The time the drawing is for.
    var now: TimeInterval = 0
}

/// What the overlays show, moved forward one frame at a time.
@MainActor
@Observable
final class CursorScene {
    /// How long a ripple lasts.
    static let rippleLife: TimeInterval = 0.5
    /// How long a trail point lasts.
    static let trailLife: TimeInterval = 0.3
    /// The most trail points kept.
    static let maxTrail = 48

    /// What to draw.
    private(set) var snapshot = CursorSnapshot()
    /// The next ripple's identity.
    @ObservationIgnored private var nextRipple = 0

    /// Whether anything still animates (so frames are still needed).
    var isAnimating: Bool {
        // Ripples, trail or spotlight.
        !snapshot.ripples.isEmpty || !snapshot.trail.isEmpty || snapshot.spotlight
    }

    /// The pointer moved.
    /// - Parameters:
    ///   - point: Where to.
    ///   - time: When.
    ///   - keepsTrail: Whether the trail is on.
    func moved(to point: CGPoint, at time: TimeInterval, keepsTrail: Bool) {
        // The new place.
        snapshot.pointer = point
        // The trail grows.
        guard keepsTrail else { return }
        // Added.
        snapshot.trail.append(TrailPoint(point: point, time: time))
        // Capped.
        if snapshot.trail.count > Self.maxTrail { snapshot.trail.removeFirst(snapshot.trail.count - Self.maxTrail) }
    }

    /// A click.
    /// - Parameters:
    ///   - point: Where.
    ///   - isSecondary: A right or other click.
    ///   - time: When.
    func clicked(at point: CGPoint, isSecondary: Bool, at time: TimeInterval) {
        // A ring.
        snapshot.ripples.append(Ripple(id: nextRipple, center: point, start: time, isSecondary: isSecondary))
        // Next identity.
        nextRipple += 1
    }

    /// Turns the spotlight on or off.
    /// - Parameter on: On or off.
    func setSpotlight(_ on: Bool) {
        // Only on change, so the view isn't redrawn for nothing.
        if snapshot.spotlight != on { snapshot.spotlight = on }
    }

    /// Hides the pointer's effects (while the pointer itself is hidden).
    func forgetPointer() {
        // No halo.
        snapshot.pointer = nil
        // No trail.
        snapshot.trail = []
    }

    /// Moves time on and drops what has finished.
    /// - Parameter time: The frame's time.
    func advance(to time: TimeInterval) {
        // The time.
        snapshot.now = time
        // Ripples still running.
        snapshot.ripples.removeAll { time - $0.start >= Self.rippleLife }
        // Trail points still fresh.
        snapshot.trail.removeAll { time - $0.time >= Self.trailLife }
    }
}

/// Pointer events collected on the tap's thread for the next frame, so the main actor is woken
/// once per burst rather than once per event.
final class PointerInbox: Sendable {
    /// A click waiting for the next frame.
    struct Click: Sendable, Equatable {
        /// Where.
        let location: CGPoint
        /// A right or other click.
        let isSecondary: Bool
    }

    /// What has arrived.
    struct Contents: Sendable, Equatable {
        /// The latest pointer place, if it moved.
        var location: CGPoint?
        /// Clicks since the last frame.
        var clicks: [Click] = []
    }

    /// The shared state.
    private struct State {
        /// What has arrived.
        var contents = Contents()
        /// Whether frames are running (so no wake is needed).
        var isLooping = false
    }

    /// The state, behind a lock.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Records an event on the tap's thread.
    /// - Parameter event: The event.
    /// - Returns: Whether the main actor must be woken to start frames.
    func record(_ event: TapEvent) -> Bool {
        // Under the lock.
        state.withLock { state in
            // Clicks.
            if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
                // Queued (a burst of clicks is capped).
                if state.contents.clicks.count < 16 {
                    // Added.
                    state.contents.clicks.append(
                        Click(location: event.location, isSecondary: event.type != .leftMouseDown))
                }
            }
            // Every pointer event carries the place.
            state.contents.location = event.location
            // Already running: no wake.
            guard !state.isLooping else { return false }
            // Running from now.
            state.isLooping = true
            // Wake once.
            return true
        }
    }

    /// Takes what has arrived.
    func drain() -> Contents {
        // Under the lock.
        state.withLock { state in
            // Taken.
            let contents = state.contents
            // Emptied.
            state.contents = Contents()
            // Given.
            return contents
        }
    }

    /// Stops the frames if nothing new arrived, in one step so no event is missed.
    /// - Returns: Whether the frames may stop.
    func stopIfQuiet() -> Bool {
        // Under the lock.
        state.withLock { state in
            // Something new: keep going.
            guard state.contents == Contents() else { return false }
            // Stopped; the next event wakes the main actor again.
            state.isLooping = false
            // May stop.
            return true
        }
    }

    /// Forgets everything (when the effects turn off).
    func reset() {
        // Under the lock.
        state.withLock { $0 = State() }
    }
}
