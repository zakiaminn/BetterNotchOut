// Observation provides the @Observable macro.
import Observation
// SwiftUI provides Spring, UnitCurve and VectorArithmetic.
import SwiftUI

/// A value a `FrameAnimator` can move: a vector that can also say how far it is from zero.
public protocol FrameAnimatable: VectorArithmetic, Sendable {
    /// The largest component ignoring sign, in points; unitless components are scaled so that a
    /// change of 1 reads as 100 points. Decides when a movement has landed.
    var largestMagnitude: Double { get }
}

/// How a movement eases toward its target, with speed and Reduce Motion already applied.
public enum MotionCurve: Equatable, Sendable {
    /// A physical spring; its response is already divided by the speed multiplier.
    case spring(SpringSpec)
    /// A symmetric ease in and out lasting this many seconds (Reduce Motion).
    case ease(duration: TimeInterval)
}

/// Something that calls back once per screen refresh while a movement runs.
@MainActor
public protocol FrameSource: AnyObject {
    /// The current time, in seconds, on the same clock as the frame times passed to `start`.
    var now: TimeInterval { get }
    /// Starts calling `tick` once per refresh with the time that refresh's frame will appear.
    /// - Parameter tick: Receives each frame's target time.
    func start(_ tick: @escaping @MainActor (_ frameTime: TimeInterval) -> Void)
    /// Stops the calls until the next `start`.
    func stop()
}

/// Moves a value toward a target, one screen refresh at a time.
///
/// SwiftUI's own animations sample a spring at uneven moments, so the island's steps zig-zag
/// from frame to frame (see `docs/perf/transitions.md`). Here every frame evaluates the curve at the
/// time that frame will reach the screen, so the steps are even. A new target picks up from the
/// current position and velocity, so an interrupted movement carries its momentum. Frames are
/// requested only while something moves: a resting island costs nothing.
@MainActor
@Observable
public final class FrameAnimator<Value: FrameAnimatable> {
    /// The value to draw now.
    public private(set) var current: Value
    /// Where the value is heading.
    @ObservationIgnored public private(set) var target: Value
    /// Supplies frame times; without one every change lands at once (as in tests).
    @ObservationIgnored public var frameSource: (any FrameSource)? {
        // A new source takes over a movement in progress.
        didSet {
            // Silence the old source.
            oldValue?.stop()
            // Nothing is ticking any more.
            isTicking = false
            // Nothing in flight: nothing else to do.
            guard movement != nil else { return }
            // With a new source, keep going on its frames.
            if frameSource != nil {
                // Ask the new source for frames.
                startTicking()
            } else {
                // Without one, land at once.
                finish()
            }
        }
    }
    /// The movement in progress, if any.
    @ObservationIgnored private var movement: Movement<Value>?
    /// Called once the movement in progress lands.
    @ObservationIgnored private var completion: (@MainActor () -> Void)?
    /// Whether the frame source is calling back.
    @ObservationIgnored private var isTicking = false

    /// Creates an animator resting on a value.
    /// - Parameter value: Where it starts.
    public init(_ value: Value) {
        // Draw it there.
        current = value
        // And keep it there.
        target = value
    }

    /// Whether a movement is in progress.
    public var isMoving: Bool {
        // A stored movement means one is running.
        movement != nil
    }

    /// Starts moving toward a new target, carrying over the current velocity.
    /// - Parameters:
    ///   - newTarget: Where to go.
    ///   - curve: How to get there.
    ///   - completion: Called once the value lands; dropped if another `animate` or `jump` replaces this one.
    public func animate(to newTarget: Value, curve: MotionCurve, completion: (@MainActor () -> Void)? = nil) {
        // Without frames there's nothing to animate on: land at once.
        guard let frameSource else {
            // Forget any earlier movement without calling its completion.
            self.completion = nil
            // Move there now.
            jump(to: newTarget)
            // Report the landing.
            completion?()
            // Done.
            return
        }
        // The time the new movement starts.
        let now = frameSource.now
        // Where the value is right now, and how fast it's moving.
        let start = movement.map { $0.value(at: now) } ?? current
        // A movement in flight hands its velocity on; a resting value starts still.
        let velocity = movement.map { $0.velocity(at: now) } ?? .zero
        // Aim for the new target.
        target = newTarget
        // The new movement, even when it starts on its target: the first frame lands it, so the
        // completion always runs on a later frame, never inside this call.
        movement = Movement(from: start, to: newTarget, initialVelocity: velocity, curve: curve, startTime: now)
        // The replaced movement's completion never runs.
        self.completion = completion
        // Ask for frames.
        startTicking()
    }

    /// Moves to a value at once, ending any movement in progress.
    ///
    /// A movement this cuts short counts as landed: its completion runs.
    /// - Parameter value: Where to be.
    public func jump(to value: Value) {
        // Aim there.
        target = value
        // Land the movement in progress there, if any.
        if movement != nil {
            // Same path as a natural landing.
            finish()
        } else if current != value {
            // Only write a real change, so the view doesn't redraw for nothing.
            current = value
        }
    }

    /// Lands the movement in progress on its target at once and runs its completion.
    public func finish() {
        // Nothing to land.
        guard movement != nil else { return }
        // No more frames needed.
        stopTicking()
        // The movement is over.
        movement = nil
        // Only write a real change.
        if current != target {
            // Draw the target.
            current = target
        }
        // Take the completion so it can't run twice.
        let completion = self.completion
        // Forget it.
        self.completion = nil
        // Report the landing.
        completion?()
    }

    /// Advances the movement to a frame's time; the frame source calls this once per refresh.
    /// - Parameter frameTime: When the frame being prepared will appear.
    public func advance(to frameTime: TimeInterval) {
        // Nothing moving.
        guard let movement else { return }
        // Close enough, slow enough, or running far too long: land it.
        if movement.hasLanded(at: frameTime) {
            // Snap to the target and report.
            finish()
            // Done.
            return
        }
        // Where the curve puts the value at that time.
        let value = movement.value(at: frameTime)
        // Only write a real change.
        if value != current {
            // Draw it.
            current = value
        }
    }

    /// Asks the frame source for callbacks, once.
    private func startTicking() {
        // Already ticking, or nothing to tick from.
        guard !isTicking, let frameSource else { return }
        // Remember it's running.
        isTicking = true
        // Each refresh advances the movement.
        frameSource.start { [weak self] frameTime in
            // Step to that frame's time.
            self?.advance(to: frameTime)
        }
    }

    /// Stops the frame source's callbacks.
    private func stopTicking() {
        // Not running.
        guard isTicking else { return }
        // Remember it stopped.
        isTicking = false
        // Silence the source.
        frameSource?.stop()
    }
}

/// How close and how slow a movement must be to count as landed, and how long it may run.
enum Landing {
    /// How close every component must be to its target, in points, to count as landed.
    static let positionTolerance = 0.25
    /// How slow every component must be moving, in points per second, to count as landed.
    static let speedTolerance = 10.0
    /// No movement runs longer than this, in seconds, whatever its curve says.
    static let longestMovement: TimeInterval = 10
}

/// One movement of a value: where from, where to, how, and when it began.
private struct Movement<Value: FrameAnimatable> {
    /// The value when the movement began.
    let from: Value
    /// The target.
    let to: Value
    /// The velocity carried over from an interrupted movement, per second.
    let initialVelocity: Value
    /// The easing.
    let curve: MotionCurve
    /// When it began, on the frame source's clock.
    let startTime: TimeInterval

    /// The value at a moment.
    /// - Parameter time: A time on the frame source's clock.
    func value(at time: TimeInterval) -> Value {
        // Seconds since the start; never before it.
        let elapsed = max(0, time - startTime)
        // The distance to cover.
        let delta = to - from
        // Each curve moves differently.
        switch curve {
        case .spring(let spec):
            // SwiftUI's spring, evaluated exactly rather than sampled.
            return from + Self.spring(spec).value(target: delta, initialVelocity: initialVelocity, time: elapsed)
        case .ease(let duration):
            // How far through the ease, from 0 to 1.
            let progress = Self.progress(elapsed: elapsed, duration: duration)
            // The eased fraction of the distance.
            return from + delta.scaled(by: UnitCurve.easeInOut.value(at: progress))
        }
    }

    /// The value's velocity at a moment, per second.
    /// - Parameter time: A time on the frame source's clock.
    func velocity(at time: TimeInterval) -> Value {
        // Seconds since the start; never before it.
        let elapsed = max(0, time - startTime)
        // The distance to cover.
        let delta = to - from
        // Each curve moves differently.
        switch curve {
        case .spring(let spec):
            // The spring's exact velocity.
            return Self.spring(spec).velocity(target: delta, initialVelocity: initialVelocity, time: elapsed)
        case .ease(let duration):
            // A finished or instant ease is still.
            guard duration > 0, elapsed < duration else { return .zero }
            // The curve's slope, scaled from progress per unit to points per second.
            return delta.scaled(by: UnitCurve.easeInOut.velocity(at: elapsed / duration) / duration)
        }
    }

    /// Whether the value has landed by a moment.
    /// - Parameter time: A time on the frame source's clock.
    func hasLanded(at time: TimeInterval) -> Bool {
        // Seconds since the start.
        let elapsed = time - startTime
        // A safety net against a curve that never settles.
        if elapsed >= Landing.longestMovement { return true }
        // Each curve ends differently.
        switch curve {
        case .spring:
            // Still far from the target.
            if (to - value(at: time)).largestMagnitude > Landing.positionTolerance { return false }
            // Close and nearly still.
            return velocity(at: time).largestMagnitude <= Landing.speedTolerance
        case .ease(let duration):
            // An ease ends exactly on time.
            return elapsed >= duration
        }
    }

    /// SwiftUI's spring for a spec; the same model `.spring(response:dampingFraction:)` uses.
    /// - Parameter spec: Response and damping.
    static func spring(_ spec: SpringSpec) -> Spring {
        // Response and damping map one to one.
        Spring(response: spec.response, dampingRatio: spec.dampingFraction)
    }

    /// How far through an ease a moment is, from 0 to 1.
    /// - Parameters:
    ///   - elapsed: Seconds since the start.
    ///   - duration: The ease's length.
    static func progress(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        // An instant ease is already done.
        guard duration > 0 else { return 1 }
        // Clamp to the ease's span.
        return min(1, max(0, elapsed / duration))
    }
}
